/*
 * t30wake: a GPIO as suspend-to-RAM wake source (thingino-fastboot,
 * experimental). The interrupt is only requested around a suspend, so the
 * line can stay a plain GPIO input (e.g. exported through sysfs) otherwise.
 *
 *   insmod t30wake.ko wake_gpio=77 [falling=1]
 */
#include <linux/module.h>
#include <linux/gpio.h>
#include <linux/interrupt.h>
#include <linux/suspend.h>

static int wake_gpio = -1;
module_param(wake_gpio, int, 0444);
MODULE_PARM_DESC(wake_gpio, "GPIO number of the wake line (-1 = none)");

static bool falling;
module_param(falling, bool, 0444);
MODULE_PARM_DESC(falling, "wake on the falling instead of the rising edge");

static unsigned int wakeups;
module_param(wakeups, uint, 0444);
MODULE_PARM_DESC(wakeups, "wake interrupts seen");

static int wake_irq = -1;
static bool armed;

static irqreturn_t t30wake_isr(int irq, void *dev)
{
	wakeups++;
	return IRQ_HANDLED;
}

static int t30wake_pm(struct notifier_block *nb, unsigned long ev, void *p)
{
	switch (ev) {
	case PM_SUSPEND_PREPARE:
		if (wake_irq < 0 || armed)
			break;
		if (request_irq(wake_irq, t30wake_isr,
				falling ? IRQF_TRIGGER_FALLING : IRQF_TRIGGER_RISING,
				"t30wake", &wake_irq)) {
			pr_err("t30wake: irq %d busy, no wake source\n", wake_irq);
			break;
		}
		enable_irq_wake(wake_irq);
		armed = true;
		break;
	case PM_POST_SUSPEND:
		if (!armed)
			break;
		disable_irq_wake(wake_irq);
		free_irq(wake_irq, &wake_irq);
		armed = false;
		pr_info("t30wake: resumed, %u wake interrupts\n", wakeups);
		break;
	}
	return NOTIFY_DONE;
}

static struct notifier_block t30wake_nb = {
	.notifier_call = t30wake_pm,
};

static int __init t30wake_init(void)
{
	if (wake_gpio >= 0) {
		wake_irq = gpio_to_irq(wake_gpio);
		if (wake_irq < 0) {
			pr_err("t30wake: gpio %d has no irq\n", wake_gpio);
			return wake_irq;
		}
	}
	pr_info("t30wake: wake gpio %d irq %d\n", wake_gpio, wake_irq);
	return register_pm_notifier(&t30wake_nb);
}

static void __exit t30wake_exit(void)
{
	unregister_pm_notifier(&t30wake_nb);
	if (armed) {
		disable_irq_wake(wake_irq);
		free_irq(wake_irq, &wake_irq);
	}
}

module_init(t30wake_init);
module_exit(t30wake_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("GPIO wake source for suspend-to-RAM");
