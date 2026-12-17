#include <linux/module.h>
#include <linux/mm.h>
#include <linux/platform_device.h>
#include <linux/slab.h>
#include <linux/clk.h>
#include <linux/interrupt.h>
#include <linux/delay.h>
#include <linux/io.h>
#include <linux/of.h>
#include <linux/ktime.h>
#include <linux/uaccess.h>

#include "soc_vpu.h"
#include "t20_vpu_cpm.h"
#include "helix.h"

void __iomem *t20_cpm_base;

#define CPM_SRBC                T20_CPM_SRBC
#define CPM_OPCR                T20_CPM_OPCR
#define OPCR_IDLE               T20_OPCR_IDLE

static inline u32 cpm_inl(u32 off) { return t20_cpm_inl(off); }
static inline void cpm_outl(u32 val, u32 off) { t20_cpm_outl(val, off); }
static inline void cpm_set_bit(u32 bit, u32 off) { t20_cpm_set_bit(bit, off); }
static inline void cpm_clear_bit(u32 bit, u32 off) { t20_cpm_clear_bit(bit, off); }

//#define DUMP_HELIX_REG

static int timeoffset = 50;
static int data_threshold = 500;
struct jz_vpu_helix {
	struct vpu          vpu;
	char                name[16];
	int                 irq;
	void __iomem        *iomem;
	void __iomem        *iomem_ivdc;
	struct clk          *clk;
	struct clk          *clk_gate;
	struct clk          *ahb1_gate;
	enum jz_vpu_status  vpu_status;
	struct completion   done;
	spinlock_t          slock;
	struct mutex        mutex;
	pid_t               owner_pid;
	unsigned int        status;
	unsigned int        bslen;
	void*               cpm_pwc;
	unsigned int        cmpx;
};

static long vpu_reset(struct device *dev)
{
	struct jz_vpu_helix *vpu = dev_get_drvdata(dev);
	int timeout = 0x7fff;
	unsigned int srbc = cpm_inl(CPM_SRBC);

	cpm_set_bit(CPM_HELIX_STP(vpu->vpu.idx), CPM_SRBC);
	while (!(cpm_inl(CPM_SRBC) & (1 << CPM_HELIX_ACK(vpu->vpu.idx))) && --timeout) udelay(20);

	if (timeout == 0) {
		dev_warn(vpu->vpu.dev, "[%d:%d] wait stop ack timeout\n",
			 current->tgid, current->pid);
		cpm_outl(srbc, CPM_SRBC);
		return -1;
	} else {
		cpm_outl(srbc | (1 << CPM_HELIX_SR(vpu->vpu.idx)), CPM_SRBC);
		cpm_outl(srbc, CPM_SRBC);
	}

	return 0;
}

static long vpu_open(struct device *dev)
{
	struct jz_vpu_helix *vpu = dev_get_drvdata(dev);
	unsigned long slock_flag = 0;

	spin_lock_irqsave(&vpu->slock, slock_flag);
	if (cpm_inl(CPM_OPCR) & OPCR_IDLE)
		return -EBUSY;

	__asm__ __volatile__ (
			"mfc0  $2, $16,  7   \n\t"
			"ori   $2, $2, 0x340 \n\t"
			"andi  $2, $2, 0x3ff \n\t"
			"mtc0  $2, $16,  7  \n\t"
			"nop                  \n\t");

	vpu_reset(dev);
	enable_irq(vpu->irq);
	vpu->vpu_status = VPU_STATUS_OPEN;
	spin_unlock_irqrestore(&vpu->slock, slock_flag);
	while(try_wait_for_completion(&vpu->done));

	dev_dbg(dev, "[%d:%d] open\n", current->tgid, current->pid);

	return 0;
}

static long vpu_release(struct device *dev)
{
	struct jz_vpu_helix *vpu = dev_get_drvdata(dev);
	unsigned long slock_flag = 0;

	spin_lock_irqsave(&vpu->slock, slock_flag);
	disable_irq_nosync(vpu->irq);

	__asm__ __volatile__ (
			"mfc0  $2, $16,  7   \n\t"
			"andi  $2, $2, 0xbf \n\t"
			"mtc0  $2, $16,  7  \n\t"
			"nop                  \n\t");

	cpm_clear_bit(CPM_HELIX_SR(vpu->vpu.idx),CPM_SRBC);

	/* Clear completion use_count here to avoid a unhandled irq after vpu off */
	vpu->done.done = 0;
	vpu->vpu_status = VPU_STATUS_CLOSE;
	spin_unlock_irqrestore(&vpu->slock, slock_flag);

	dev_dbg(dev, "[%d:%d] close\n", current->tgid, current->pid);

	return 0;
}

#ifdef DUMP_HELIX_REG
void dump_helix_state(struct jz_vpu_helix *vpu, unsigned int base, unsigned int len)
{
	unsigned int i;
	for(i = 0; i <= len; i++) {
		printk("addr:0x%x, state:0x%x\n", base + (i << 2), vpu_readl(vpu, base + (i << 2)));
	}
}

void helix_show_internal_state(struct jz_vpu_helix *vpu)
{
	unsigned int cfgc_base = 0;
	unsigned int vdma_base = 0x10000;
	unsigned int efe_base = 0x40000;
	unsigned int vmau_base = 0x80000;
	unsigned int sde_base = 0x90000;

	printk("----------------helix_show_internal_state start------------\n");
	//CFGC
	printk("-----------CFGC_REG----------\n");
	dump_helix_state(vpu, cfgc_base, 32);

	//VDMA
	printk("-----------VDMA_REG-----------\n");
	dump_helix_state(vpu, vdma_base, 3);

	//EFE
	printk("-----------EFE_REG------------\n");
	dump_helix_state(vpu, efe_base, 15);

	//VMAU
	printk("-----------VMAU_REG------------\n");
	dump_helix_state(vpu, vmau_base, 31);

	//SDE
	printk("-----------SDE_REG-------------\n");
	dump_helix_state(vpu, sde_base, 7);
	printk("----------------helix_show_internal_state end------------\n");
}
#endif

static long vpu_start(struct device *dev, const struct channel_node * const cnode)
{
	unsigned int isp_y_ddr_line_cnt = 0;
	unsigned int v0_ddr_y_grp_line = 0;
	unsigned int valid_data_line = 0;
	unsigned int overflow_cnt = 0;
	struct jz_vpu_helix *vpu = dev_get_drvdata(dev);


#ifdef DUMP_HELIX_REG
	dev_info(vpu->vpu.dev, "------%s(%d)helix_show_internal_state start------\n", __func__, __LINE__);
	helix_show_internal_state(vpu);
	dev_info(vpu->vpu.dev, "------%s(%d)helix_show_internal_state end------\n", __func__, __LINE__);
#endif

	unsigned long slock_flag = 0;
	spin_lock_irqsave(&vpu->slock, slock_flag);
	vpu_writel(vpu, REG_SCH_GLBC, SCH_GLBC_HIAXI | SCH_INTE_RESERR | SCH_INTE_ACFGERR
			| SCH_INTE_BSERR | SCH_INTE_ENDF
#ifdef CONFIG_SOC_T23
			| SCH_INTE_BSF
#endif
			);

#ifdef CONFIG_SOC_T23
	if (cnode->frame_type == FRAME_TYPE_IVDC && vpu->iomem_ivdc) {
		overflow_cnt = readl(vpu->iomem_ivdc+0x2c);
		if (overflow_cnt > 0) {
			if (overflow_cnt > cnode->overflow_cnt) {
				spin_unlock_irqrestore(&vpu->slock, slock_flag);
				printk("overflow_cnt = %d, cnode_overflow_cnt = %d\n",overflow_cnt,cnode->overflow_cnt);
				goto enc_cancel;
			}
		}

		uint64_t time = ktime_to_ms(ktime_get_raw());
		if (cnode->time > 0) {
			if ((time - cnode->time) > timeoffset) {
				spin_unlock_irqrestore(&vpu->slock, slock_flag);
				printk("time = %lld, timeoffset = %d\n",time - cnode->time, timeoffset);
				goto enc_cancel;
			}
		}

		isp_y_ddr_line_cnt = readl(vpu->iomem_ivdc+0x208);
		v0_ddr_y_grp_line = readl(vpu->iomem_ivdc+0x3a8);
		if (((isp_y_ddr_line_cnt >> 16) & (1 << 15)) == (v0_ddr_y_grp_line & (1 << 15))) {
			valid_data_line = ((isp_y_ddr_line_cnt >> 16)&0x7fff) - (v0_ddr_y_grp_line & 0x7fff);
		} else {
			valid_data_line = ((isp_y_ddr_line_cnt >> 16)&0x7fff) + cnode->ivdc_mem_line - (v0_ddr_y_grp_line & 0x7fff);
		}
		if (valid_data_line > data_threshold) {
			spin_unlock_irqrestore(&vpu->slock, slock_flag);
			printk("valid_data_line = %d,data_threshold = %d\n",valid_data_line, data_threshold);
			goto enc_cancel;
		}

		writel(1, vpu->iomem_ivdc+0x78);
		writel(1, vpu->iomem_ivdc+0x70);
	}
#endif /* CONFIG_SOC_T23 */

#if defined(CONFIG_SOC_T21) || defined(CONFIG_SOC_T23)
	vpu_writel(vpu, REG_VDMA_TASKRG_T21, VDMA_ACFG_DHA(cnode->dma_addr)
			| VDMA_ACFG_RUN);
#else
	vpu_writel(vpu, REG_VDMA_TASKRG, VDMA_ACFG_DHA(cnode->dma_addr)
			| VDMA_ACFG_RUN);
#endif

	spin_unlock_irqrestore(&vpu->slock, slock_flag);
	dev_dbg(vpu->vpu.dev, "[%d:%d] start vpu\n", current->tgid, current->pid);

	return 0;
#ifdef CONFIG_SOC_T23
enc_cancel:
	return 0x2;
#endif
}

static long vpu_wait_complete(struct device *dev, struct channel_node * const cnode)
{
	long ret = 0, bsreadcnt = 3;
	struct jz_vpu_helix *vpu = dev_get_drvdata(dev);

hard_vpu_wait_restart:
	ret = wait_for_completion_interruptible_timeout(&vpu->done, msecs_to_jiffies(cnode->mdelay));
	if ((ret > 0) && (cnode->codecdir == HWJPEGDEC)) {
		vpu->bslen = vpu_readl(vpu, REG_JPGC_MCUS);
		vpu->cmpx = 0;
	}
	while ((bsreadcnt-- > 0) && (ret > 0) && (vpu->bslen == 0)) {
		if (cnode->codecdir == HWJPEGDEC) {
			vpu->bslen = vpu_readl(vpu, REG_JPGC_MCUS);
			vpu->cmpx = 0;
		} else if (cnode->codecdir == HWJPEGENC) {
			vpu->bslen = vpu_readl(vpu, REG_JPGC_STAT) & 0xffffff;
			vpu->cmpx = 0;
		} else if (cnode->codecdir == HWH264ENC) {
			vpu->bslen = vpu_readl(vpu, REG_SDE_CFG9);
			vpu->cmpx = vpu_readl(vpu, REG_EFE_SSAD);
		}
		if (vpu->bslen == 0) {
			msleep(2);
			continue;
		}
	}
	if ((ret > 0) && vpu->bslen) {
		ret = 0;
		dev_dbg(vpu->vpu.dev, "[%d:%d] wait complete finish\n", current->tgid, current->pid);
	} else if (ret == -ERESTARTSYS) {
		dev_dbg(vpu->vpu.dev, "[%d:%d]:fun:%s,line:%d vpu is interrupt\n", current->tgid, current->pid, __func__, __LINE__);
		goto hard_vpu_wait_restart;
	} else {
		dev_warn(dev, "[%d:%d] wait_for_completion timeout\n", current->tgid, current->pid);
		dev_warn(dev, "vpu_stat = %x\n", vpu_readl(vpu,REG_SCH_STAT));
		dev_warn(dev, "vdma_task = %x\n", vpu_readl(vpu,REG_VDMA_TASKST));
		dev_warn(dev, "ret = %ld\n", ret);
#ifdef DUMP_HELIX_REG
		dev_info(vpu->vpu.dev, "------%s(%d)helix_show_internal_state start------\n", __func__, __LINE__);
		helix_show_internal_state(vpu);
		dev_info(vpu->vpu.dev, "------%s(%d)helix_show_internal_state end------\n", __func__, __LINE__);
#endif
		if (vpu_reset(dev) < 0) {
			dev_warn(dev, "vpu reset failed\n");
		}
		ret = -1;
	}
	cnode->output_len = vpu->bslen;
	cnode->status = vpu->status;
	cnode->cmpx = vpu->cmpx;
#ifdef CONFIG_SOC_T23
	cnode->max_bs_act = 0;
	if (cnode->codecdir == HWJPEGENC) {
		if ((vpu_readl(vpu, REG_JPGC_MAX_BS)) & (1 << 31)) {
				cnode->max_bs_act = vpu_readl(vpu, REG_JPGC_ACT_BS);
		}
	}
#endif

	//dev_info(dev, "[file:%s,fun:%s,line:%d] ret = %ld, status = %x, bslen = %d, cnode->cmpx=%d\n", __FILE__, __func__, __LINE__, ret, cnode->status, cnode->output_len, cnode->cmpx);

	return ret;
}

static long vpu_set_bsfull_paddr(struct device *dev, struct channel_node *cnode)
{
	unsigned int paddr;
	struct jz_vpu_helix *vpu = dev_get_drvdata(dev);

	paddr = vpu_readl(vpu, REG_EMC_BS_ADDR);
	vpu_writel(vpu, REG_EMC_BS_ADDR, paddr);
	vpu_writel(vpu, REG_EMC_BS_STAT, 1);
	vpu_writel(vpu, REG_SCH_GLBC, SCH_GLBC_HIAXI | SCH_INTE_RESERR | SCH_INTE_ACFGERR | SCH_INTE_BSERR | SCH_INTE_ENDF | SCH_INTE_BSF);

	return 0;
}

static int bs_cnt = 0;
static long vpu_wait_bs_complete(struct device *dev, struct channel_node *cnode)
{
	int ret = 0, bsreadcnt = 3, bslen_bs = 0;
	unsigned int vpu_stat;
	unsigned int bs_paddr;
	struct jz_vpu_helix *vpu = dev_get_drvdata(dev);

hard_vpu_wait_bs_restart:
	ret = wait_for_completion_interruptible_timeout(&vpu->done, msecs_to_jiffies(cnode->mdelay));
	vpu_stat = vpu->status;
	bs_paddr = vpu_readl(vpu, REG_EMC_BS_ADDR);

	if (vpu_stat & SCH_STAT_ENDFLAG) {
		bs_cnt = 0;
		if ((ret > 0) && (cnode->codecdir == HWJPEGDEC)) {
			vpu->bslen = vpu_readl(vpu, REG_JPGC_MCUS);
			vpu->cmpx = 0;
		}
		while ((bsreadcnt-- > 0) && (ret > 0) && (vpu->bslen == 0)) {
			if (cnode->codecdir == HWJPEGDEC) {
				vpu->bslen = vpu_readl(vpu, REG_JPGC_MCUS);
				vpu->cmpx = 0;
			} else if (cnode->codecdir == HWJPEGENC) {
				vpu->bslen = vpu_readl(vpu, REG_JPGC_STAT) & 0xffffff;
				vpu->cmpx = 0;
			} else if (cnode->codecdir == HWH264ENC) {
				vpu->bslen = vpu_readl(vpu, REG_SDE_CFG9);
				vpu->cmpx = vpu_readl(vpu, REG_EFE_SSAD);
			}
			if (vpu->bslen == 0) {
				msleep(2);
				continue;
			}
		}
		if ((ret > 0) && vpu->bslen) {
			ret = 0;
			dev_dbg(vpu->vpu.dev, "[%d:%d] wait complete finish\n", current->tgid, current->pid);
		} else if (ret == -ERESTARTSYS) {
			dev_dbg(vpu->vpu.dev, "[%d:%d]:fun:%s,line:%d vpu is interrupt\n", current->tgid, current->pid, __func__, __LINE__);
		} else {
			dev_warn(dev, "[%d:%d] wait_for_completion timeout\n", current->tgid, current->pid);
			dev_warn(dev, "vpu_stat = %x\n", vpu_readl(vpu,REG_SCH_STAT));
			dev_warn(dev, "vdma_task = %x\n", vpu_readl(vpu,REG_VDMA_TASKST));
			dev_warn(dev, "ret = %d\n", ret);
#ifdef DUMP_HELIX_REG
			dev_info(vpu->vpu.dev, "------%s(%d)helix_show_internal_state start------\n", __func__, __LINE__);
			helix_show_internal_state(vpu);
			dev_info(vpu->vpu.dev, "------%s(%d)helix_show_internal_state end------\n", __func__, __LINE__);
#endif
			if (vpu_reset(dev) < 0) {
				dev_warn(dev, "vpu reset failed\n");
			}
			goto hard_vpu_wait_bs_restart;
		}
		cnode->output_len = vpu->bslen;
		cnode->status = vpu->status;
		cnode->cmpx = vpu->cmpx;
		ret = 0x3;
	} else if (vpu_stat & SCH_STAT_BSFULL) {

		if (vpu_stat & (1 << 9)) {
			vpu->bslen = vpu_readl(vpu, REG_SDE_CFG9);
			bslen_bs = vpu_readl(vpu, REG_EMC_BS_SIZE);

			if ((vpu->bslen - (bslen_bs*1024*bs_cnt)) <= (bslen_bs*1024)) {
				cnode->output_len = vpu->bslen;
				ret = 0x3;
				bs_cnt = 0;
				return ret;
			}
		}

		bs_cnt++;
		vpu->bslen = vpu_readl(vpu, REG_EMC_BS_SIZE);
		if ((ret > 0) && (cnode->codecdir == HWJPEGDEC)) {
			vpu->bslen = vpu_readl(vpu, REG_EMC_BS_SIZE);
			vpu->cmpx = 0;
		}
		while ((bsreadcnt-- > 0) && (ret > 0) && (vpu->bslen == 0)) {
			if (cnode->codecdir == HWJPEGDEC) {
				vpu->bslen = vpu_readl(vpu, REG_EMC_BS_SIZE);
				vpu->cmpx = 0;
			} else if (cnode->codecdir == HWJPEGENC) {
				vpu->bslen = vpu_readl(vpu, REG_EMC_BS_SIZE) & 0xffffff;
				vpu->cmpx = 0;
			} else if (cnode->codecdir == HWH264ENC) {
				vpu->bslen = vpu_readl(vpu, REG_EMC_BS_SIZE);
				vpu->cmpx = vpu_readl(vpu, REG_EFE_SSAD);
			}
			if (vpu->bslen == 0) {
				msleep(2);
				continue;
			}
		}
		if ((ret > 0) && vpu->bslen) {
			ret = 0;
			dev_dbg(vpu->vpu.dev, "[%d:%d] wait bs_complete finish\n", current->tgid, current->pid);
		} else if (ret == -ERESTARTSYS) {
			dev_dbg(vpu->vpu.dev, "[%d:%d]:fun:%s,line:%d vpu is interrupt\n", current->tgid, current->pid, __func__, __LINE__);
		} else {
			dev_warn(dev, "[%d:%d] wait_for_bs_completion timeout\n", current->tgid, current->pid);
#ifdef DUMP_HELIX_REG
			dev_info(vpu->vpu.dev, "------%s(%d)helix_show_internal_state start------\n", __func__, __LINE__);
			helix_show_internal_state(vpu);
			dev_info(vpu->vpu.dev, "------%s(%d)helix_show_internal_state end------\n", __func__, __LINE__);
#endif
			if (vpu_reset(dev) < 0) {
				dev_warn(dev, "vpu reset failed\n");
			}
			goto hard_vpu_wait_bs_restart;
		}
		cnode->output_len = vpu->bslen;
		cnode->status = vpu->status;
		cnode->cmpx = vpu->cmpx;
		ret = 0x4;
	}

	return ret;
}

static long vpu_suspend(struct device *dev)
{
	return 0;
}

static long vpu_resume(struct device *dev)
{
	return 0;
}

static struct vpu_ops vpu_ops = {
	.owner		= THIS_MODULE,
	.open		= vpu_open,
	.release	= vpu_release,
	.start_vpu	= vpu_start,
	.wait_complete	= vpu_wait_complete,
	.wait_bs_complete = vpu_wait_bs_complete,
	.set_bsfull_paddr = vpu_set_bsfull_paddr,
	.reset		= vpu_reset,
	.suspend	= vpu_suspend,
	.resume		= vpu_resume,
};

static irqreturn_t vpu_interrupt(int irq, void *dev)
{
	struct jz_vpu_helix *vpu = dev;
	unsigned int vpu_stat;
	unsigned long vflag = 0;

	vpu_stat = vpu_readl(vpu,REG_SCH_STAT);

	spin_lock_irqsave(&vpu->slock, vflag);
	CLEAR_VPU_BIT(vpu, REG_SCH_GLBC, SCH_INTE_MASK);
	if(vpu_stat) {
		if(vpu_stat & SCH_STAT_ENDFLAG) {
			if(vpu_stat & SCH_STAT_JPGEND) {
				dev_dbg(vpu->vpu.dev, "JPG successfully done!\n");
				vpu->bslen = vpu_readl(vpu, REG_JPGC_STAT) & 0xffffff;
				vpu->cmpx = 0;
				CLEAR_VPU_BIT(vpu,REG_JPGC_STAT,JPGC_STAT_ENDF);
			} else {
				dev_dbg(vpu->vpu.dev, "SCH successfully done!\n");
				vpu->bslen = vpu_readl(vpu, REG_SDE_CFG9);
				vpu->cmpx = vpu_readl(vpu, REG_EFE_SSAD);
				CLEAR_VPU_BIT(vpu,REG_SDE_STAT,SDE_STAT_BSEND);
				CLEAR_VPU_BIT(vpu,REG_DBLK_GSTA,DBLK_STAT_DOEND);
			}
			if (vpu_stat & SCH_STAT_BSFULL) {
				vpu_writel(vpu, REG_EMC_BS_STAT, 0x2);
				vpu_writel(vpu, REG_SCH_GLBC, SCH_GLBC_HIAXI | SCH_INTE_RESERR | SCH_INTE_ACFGERR | SCH_INTE_BSERR | SCH_INTE_ENDF | SCH_INTE_BSF);
			}

			vpu->status = vpu_stat;
			complete(&vpu->done);
		} else if (vpu_stat & SCH_STAT_BSFULL) {

			vpu_writel(vpu, REG_EMC_BS_STAT, 0x2);
			vpu->status = vpu_stat;
			complete(&vpu->done);

		} else {
			check_vpu_status(SCH_STAT_ORESERR, "out fo resolution error!\n");
			check_vpu_status(SCH_STAT_BSERR, "BS error!\n");
			check_vpu_status(SCH_STAT_ACFGERR, "ACFG error!\n");
			vpu->bslen = 0;
			vpu->status = vpu_stat;
			vpu->cmpx = 0;
		}
	}

	spin_unlock_irqrestore(&vpu->slock, vflag);

	return IRQ_HANDLED;
}

static int vpu_probe(struct platform_device *pdev)
{
	struct jz_vpu_helix *vpu;
	struct resource *regs;
	int ret, id;

	vpu = devm_kzalloc(&pdev->dev, sizeof(*vpu), GFP_KERNEL);
	if (!vpu)
		return -ENOMEM;

	id = pdev->id < 0 ? 0 : pdev->id;
	vpu->vpu.vpu_id = VPU_HELIX_ID | (1 << id);
	vpu->vpu.idx = id;
	snprintf(vpu->name, sizeof(vpu->name), "vpu%d", id);

	vpu->irq = platform_get_irq(pdev, 0);
	if (vpu->irq < 0)
		return vpu->irq;

	regs = platform_get_resource(pdev, IORESOURCE_MEM, 0);
	if (!regs)
		return -ENXIO;

	vpu->iomem = devm_ioremap(&pdev->dev, regs->start, resource_size(regs));
	if (!vpu->iomem)
		return -ENXIO;

	if (!t20_cpm_base) {
		t20_cpm_base = devm_ioremap(&pdev->dev, T20_CPM_IOBASE, 0x1000);
		if (!t20_cpm_base)
			return -ENXIO;
	}

	vpu->iomem_ivdc = devm_ioremap(&pdev->dev, IVDC_BASE_ADDR, 0x1000);
	if (!vpu->iomem_ivdc)
		return -ENXIO;

	vpu->clk = devm_clk_get(&pdev->dev, "vpu");
	if (IS_ERR(vpu->clk)) {
		dev_err(&pdev->dev, "vpu clock not found\n");
		return PTR_ERR(vpu->clk);
	}
	clk_set_rate(vpu->clk, 450000000);
	ret = clk_prepare_enable(vpu->clk);
	if (ret)
		return ret;

	vpu->clk_gate = devm_clk_get_optional(&pdev->dev, "ivdc");
	if (IS_ERR(vpu->clk_gate))
		return PTR_ERR(vpu->clk_gate);
	if (vpu->clk_gate)
		clk_prepare_enable(vpu->clk_gate);

	spin_lock_init(&vpu->slock);
	mutex_init(&vpu->mutex);
	init_completion(&vpu->done);

	ret = request_irq(vpu->irq, vpu_interrupt, 0, vpu->name, vpu);
	if (ret < 0) {
		dev_err(&pdev->dev, "request_irq failed\n");
		return ret;
	}
	disable_irq_nosync(vpu->irq);

	vpu->vpu_status = VPU_STATUS_CLOSE;
	vpu->vpu.dev = &pdev->dev;
	vpu->vpu.ops = &vpu_ops;

	ret = vpu_register(&vpu->vpu.vlist);
	if (ret < 0) {
		dev_err(&pdev->dev, "vpu_register failed\n");
		free_irq(vpu->irq, vpu);
		return ret;
	}
	platform_set_drvdata(pdev, vpu);
	dev_info(&pdev->dev, "helix hw ready id=%d clock=%lu\n", id,
		 clk_get_rate(vpu->clk));
	return 0;
}

static void vpu_remove(struct platform_device *pdev)
{
	struct jz_vpu_helix *vpu = platform_get_drvdata(pdev);

	vpu_unregister(&vpu->vpu.vlist);
	free_irq(vpu->irq, vpu);
}

static const struct of_device_id jz_vpu_of_match[] = {
	{ .compatible = "ingenic,t20-vpu" },
	{ }
};
MODULE_DEVICE_TABLE(of, jz_vpu_of_match);

static struct platform_driver jz_vpu_driver = {
	.probe		= vpu_probe,
	.remove		= vpu_remove,
	.driver		= {
		.name		= "helix",
		.of_match_table	= jz_vpu_of_match,
	},
};

int __init jz_vpu_driver_register(void)
{
	return platform_driver_register(&jz_vpu_driver);
}

void jz_vpu_driver_unregister(void)
{
	platform_driver_unregister(&jz_vpu_driver);
}
