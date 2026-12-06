/* SPDX-License-Identifier: MIT */
/*
 * drv_ms_cus_sensor.h - Infinity6C kernel sensor-driver interface (clean-room).
 *
 * Our own declaration of the ms_cus_sensor handle a sensor driver fills and the
 * Infinity6C MI module reads: its config fields, the resolution list, the
 * interface-attribute union, and the callback table the module invokes.
 *
 * Reconstructed from the measured module ABI (the 1230 drop's mi.ko, validated
 * offset-for-offset against the module binary) and from our own drivers' usage.
 * Type names, field names, enum values, struct layouts and the callback order
 * are the interface contract required for binary interoperation with the
 * module. No text is copied or paraphrased from any SigmaStar SDK header.
 *
 * Copyright (c) 2026 the thingino SigmaStar port contributors.
 */
#ifndef DRV_MS_CUS_SENSOR_H
#define DRV_MS_CUS_SENSOR_H

#include <sensor_i2c_api.h>
#include <sensor_spi_api.h>

#define FAIL (-1)
#define SUCCESS 0

/* handle/interface ABI versions the module checks at driver init */
#define CUS_CAMSENSOR_HANDLE_MAJ_VER 0x0002
#define CUS_CAMSENSOR_HANDLE_MIN_VER 0x0002
#define CUS_CAMSENSORIF_MAJ_VER 0x0002
#define CUS_CAMSENSORIF_MIN_VER 0x0001
#define CUS_CAMSENSOR_I2C_MAJ_VER 0x0001
#define CUS_CAMSENSOR_I2C_MIN_VER 0x0001

#define SENSOR_DRIVER_MODE_NOT_SUUPORT (0xFFFF)

struct __ms_cus_sensor;

/* one supported resolution/timing mode; 72 bytes, packed, aligned(4) */
typedef struct _cus_camsensor_res {
	u32 width;
	u32 height;
	u32 max_fps;
	u32 min_fps;
	u32 crop_start_x;
	u32 crop_start_y;
	u32 nOutputWidth;
	u32 nOutputHeight;
	char strResDesc[32];
	u32 nMinFrameLengthLine;
	u32 nRowTime;
} __attribute__((packed, aligned(4))) cus_camsensor_res;

/* the sensor's resolution table (max 31 modes) */
typedef struct _cus_camsensor_res_list {
	u32 num_res;
	u32 ulcur_res;
	cus_camsensor_res res[31];
} __attribute__((packed, aligned(4))) cus_camsensor_res_list;

typedef enum { ISP_SOC, ISP_EXT } CUS_CAMSENSOR_ISPTYPE;

typedef enum {
	CUS_BAYER_RG = 0, CUS_BAYER_GR, CUS_BAYER_BG, CUS_BAYER_GB
} CUS_SEN_BAYER;

typedef enum {
	CUS_RGBIR_NONE = 0, CUS_RGBIR_R0 = 1, CUS_RGBIR_G0 = 2, CUS_RGBIR_B0 = 3,
	CUS_RGBIR_G1 = 4, CUS_RGBIR_G2 = 5, CUS_RGBIR_I0 = 6, CUS_RGBIR_G3 = 7,
	CUS_RGBIR_I1 = 8
} CUS_SEN_RGBIR;

typedef enum {
	CUS_ORIT_M0F0, CUS_ORIT_M1F0, CUS_ORIT_M0F1, CUS_ORIT_M1F1
} CUS_CAMSENSOR_ORIT;

typedef enum {
	CUS_SNR_ANADEC_STATUS_NO_READY = 0, CUS_SNR_ANADEC_STATUS_DISCNT,
	CUS_SNR_ANADEC_STATUS_CONNECT, CUS_SNR_ANADEC_STATUS_NUM
} CUS_SNR_Anadec_Status_e;

typedef enum {
	CUS_SNR_ANADEC_TRANSFERMODE_CVBS = 0, CUS_SNR_ANADEC_TRANSFERMODE_CVI,
	CUS_SNR_ANADEC_TRANSFERMODE_TVI, CUS_SNR_ANADEC_TRANSFERMODE_AHD,
	CUS_SNR_ANADEC_TRANSFERMODE_NUM
} CUS_SNR_Anadec_TransferMode_e;

typedef enum {
	CUS_SNR_ANADEC_FORMAT_NTSC = 0, CUS_SNR_ANADEC_FORMAT_PAL,
	CUS_SNR_ANADEC_FORMAT_NUM
} CUS_SNR_Anadec_Format_e;

typedef enum {
	CUS_SNR_ANADEC_SRC_NO_READY, CUS_SNR_ANADEC_SRC_DISCNT, CUS_SNR_ANADEC_SRC_PAL,
	CUS_SNR_ANADEC_SRC_NTSC, CUS_SNR_ANADEC_SRC_HD_25P, CUS_SNR_ANADEC_SRC_HD_30P,
	CUS_SNR_ANADEC_SRC_HD_50P, CUS_SNR_ANADEC_SRC_HD_60P, CUS_SNR_ANADEC_SRC_FHD_25P,
	CUS_SNR_ANADEC_SRC_FHD_30P
} CUS_SNR_ANADEC_SRC_TYPE;

typedef struct CUS_SNR_Anadec_SrcAttr_s {
	CUS_SNR_Anadec_Status_e eStatus;
	CUS_SNR_Anadec_TransferMode_e eTransferMode;
	CUS_SNR_Anadec_Format_e eFormat;
	u32 width;
	u32 height;
	u32 u32Fps;
} CUS_SNR_Anadec_SrcAttr_t;

typedef enum {
	CUS_FRAME_INACTIVE = 0, CUS_FRAME_ACTIVE = 1
} CUS_CAMSENSOR_AE_STATUS_NOTIFY;

typedef enum {
	CUS_SEN_8TO12_7074, CUS_SEN_8TO12_7000, CUS_SEN_8TO12_114118, CUS_SEN_8TO12_11400,
	CUS_SEN_10TO12_9098, CUS_SEN_10TO12_9000, CUS_SEN_10TO12_1121110, CUS_SEN_10TO12_11200
} CUS_SEN_FMT_CONV_MODE;

typedef enum {
	CUS_DATAPRECISION_8 = 0, CUS_DATAPRECISION_10 = 1, CUS_DATAPRECISION_16 = 2,
	CUS_DATAPRECISION_12 = 3, CUS_DATAPRECISION_14 = 4
} CUS_DATAPRECISION;

typedef enum {
	CUS_SENIF_BUS_PARL = 0, CUS_SENIF_BUS_MIPI = 1, CUS_SENIF_BUS_BT601 = 2,
	CUS_SENIF_BUS_BT656 = 3, CUS_SENIF_BUS_BT1120 = 4, CUS_SENIF_BUS_LVDS = 5,
	CUS_SENIF_BUS_MAX
} CUS_SENIF_BUS;

typedef enum {
	CUS_SEN_INPUT_FORMAT_YUV422, CUS_SEN_INPUT_FORMAT_RGB
} CUS_SEN_INPUT_FORMAT;

typedef enum { CUS_CLK_POL_POS = 0, CUS_CLK_POL_NEG } CUS_CLK_POL;

typedef enum {
	CUS_SENSOR_YUV_ORDER_CY = 0, CUS_SENSOR_YUV_ORDER_YC = 1
} CUS_SENSOR_YUV_ORDER;

typedef enum {
	CUS_CMU_CLK_27MHZ, CUS_CMU_CLK_21P6MHZ, CUS_CMU_CLK_12MHZ, CUS_CMU_CLK_5P4MHZ,
	CUS_CMU_CLK_36MHZ, CUS_CMU_CLK_54MHZ, CUS_CMU_CLK_43P2MHZ, CUS_CMU_CLK_61P7MHZ,
	CUS_CMU_CLK_72MHZ, CUS_CMU_CLK_48MHZ, CUS_CMU_CLK_24MHZ, CUS_CMU_CLK_37P125MHZ,
	CUS_CMU_CLK_LPLL_DIV1, CUS_CMU_CLK_LPLL_DIV2, CUS_CMU_CLK_LPLL_DIV4, CUS_CMU_CLK_LPLL_DIV8
} CUS_MCLK_FREQ;

typedef enum {
	CUS_SENSOR_PAD_GROUP_A = 0, CUS_SENSOR_PAD_GROUP_B = 1,
	CUS_SENSOR_PAD_GROUP_C = 2, CUS_SENSOR_PAD_GROUP_D = 3
} CUS_SENSOR_PAD_GROUP;

typedef enum { CUS_SENSOR_MASTER_MODE = 0, CUS_SENSOR_SLAVE_MODE = 1 } CUS_SENSOR_MODE;

typedef enum {
	CUS_SENSOR_CHANNEL_MODE_REALTIME_NORMAL = 0, CUS_SENSOR_CHANNEL_MODE_REALTIME_HDR = 1,
	CUS_SENSOR_CHANNEL_MODE_RAW_STORE = 2, CUS_SENSOR_CHANNEL_MODE_RAW_STORE_HDR = 3
} CUS_SENSOR_CHANNEL_MODE;

typedef struct { unsigned int gain; unsigned int offset; } CUS_GAIN_GAP_ARRAY;
typedef struct { u32 length; u32 version; } CUS_CAMSENSOR_CAP;

typedef enum {
	CUS_INT_TASK_AE = (1 << 0), CUS_INT_TASK_AWB = (1 << 1), CUS_INT_TASK_AF = (1 << 2),
	CUS_INT_TASK_VS = (1 << 3), CUS_INT_TASK_VDOS = (1 << 4)
} CUS_INT_TASK_TYPE;

#define MAX_RUN_ORDER 16
typedef struct { u8 RunLength; u8 Orders[MAX_RUN_ORDER]; u8 CurTaskType; } CUS_INT_TASK_ORDER;

typedef struct { u32 length; u32 max; u32 min; u32 step; } CUS_SHUTTER_INFO;

typedef enum {
	CUS_CSI_CLK_DISABLE = -1, CUS_CSI_CLK_108M = 0, CUS_CSI_CLK_86M = 1, CUS_CSI_CLK_144M = 2,
	CUS_CSI_CLK_172M = 3, CUS_CSI_CLK_216M = 4, CUS_CSI_CLK_288M = 5, CUS_CSI_CLK_40M = 6,
	CUS_CSI_CLK_24M = 7, CUS_CSI_CLK_12M = 8, CUS_CSI_CLK_123M = 9, CUS_CSI_CLK_320M = 10,
	CUS_CSI_CLK_384M = 11, CUS_CSI_CLK_432M = 12
} CUS_CSI_CLK;

typedef enum {
	PACKET_HEADER_EDGE1 = 0, PACKET_HEADER_EDGE2 = 1, PACKET_HEADER_EDGE3 = 2, PACKET_FOOTER_EDGE = 3
} CUS_CSI_VC_HS_MODE;

typedef enum {
	CUS_HDR_MODE_NONE = 0, CUS_HDR_MODE_SONY_DOL = 1, CUS_HDR_MODE_DCG = 2,
	CUS_HDR_MODE_EMBEDDED_RAW8 = 3, CUS_HDR_MODE_EMBEDDED_RAW10 = 4, CUS_HDR_MODE_EMBEDDED_RAW12 = 5,
	CUS_HDR_MODE_EMBEDDED_RAW14 = 6, CUS_HDR_MODE_EMBEDDED_RAW16 = 7, CUS_HDR_MODE_LI = 8,
	CUS_HDR_MODE_MULTI_VC = 9
} CUS_HDR_MODE;

typedef enum {
	CUS_VIF_BT656_EAV_DETECT = 0, CUS_VIF_BT656_SAV_DETECT = 1
} CUS_VIF_BT656_CHANNEL_SELECT;

typedef enum {
	CUS_VIF_BT656_VSYNC_DELAY_1LINE = 0, CUS_VIF_BT656_VSYNC_DELAY_2LINE = 1,
	CUS_VIF_BT656_VSYNC_DELAY_0LINE = 2, CUS_VIF_BT656_VSYNC_DELAY_AUTO = 3
} CUS_VIF_BT656_VSYNC_DELAY;

typedef enum {
	CUS_BT656_CLK_EDGE_SINGLE_UP, CUS_BT656_CLK_EDGE_SINGLE_DOWN,
	CUS_BT656_CLK_EDGE_DOUBLE, CUS_BT656_CLK_EDGE_MAX
} CUS_BT656_ClkEdge_e;

/* LVDS sync-code descriptors used inside the interface-attribute union */
typedef struct {
	u8 uVc; u16 uValidSav; u16 uValidEav; u16 uInvalidSav; u16 uInvalidEav; u16 uMask;
} CUS_LVDS_MODE0_SYNC_CODE_PARAM_t;
typedef struct {
	u8 uVc; u16 uSol; u16 uEol; u16 uSof; u16 uEof; u16 uMask;
} CUS_LVDS_MODE1_SYNC_CODE_PARAM_t;

/* slave-mode timing attributes */
typedef struct { u32 uLoSt; u32 uLoEnd; u32 uPeriod; u32 uParam; } CUS_SSM_TIMING_CFG;
typedef struct {
	CUS_MCLK_FREQ eSrcSck;
	CUS_CLK_POL ePolHsync;
	CUS_CLK_POL ePolVsync;
	u32 uHsyncStartT; u32 uHsyncEndT; u32 uHsyncPeriod;
	u32 uVsyncStartT; u32 uVsyncPeriod; u32 uXTrigPeriod;
} CUS_SLAVE_MODE_ATTR_t;

/* IR-LED strobe event/delay descriptors (ISensorIfAPI params) */
typedef enum {
	CUS_IRLED_EVT_FRM_LINE_CNT = 0, CUS_IRLED_EVT_FRMST, CUS_IRLED_EVT_FRMEND, CUS_IRLED_EVT_MAX
} CUS_IRLED_EVT_TYPE;
typedef struct {
	u8 bOutputInvert;
	CUS_IRLED_EVT_TYPE StartEvtType;
	CUS_IRLED_EVT_TYPE EndEvtType;
	u16 nStartLine; u16 nEndLine; u8 nStartFrm; u8 nEndFrm;
} CUS_IRLED_EVT_CFG;
typedef struct { u32 nStartDelay; u32 nEndDelay; } CUS_IRLED_DELAY_CFG;

/* control ids for the LVDS and slave-mode ISensorIfAPI entry points */
typedef enum {
	CUS_LVDS_CTRL_ID_INIT, CUS_LVDS_CTRL_ID_DEINIT, CUS_LVDS_CTRL_ID_SET_CLK,
	CUS_LVDS_CTRL_ID_SET_NUM_VC, CUS_LVDS_CTRL_ID_SET_LANE, CUS_LVDS_CTRL_ID_SET_BPP,
	CUS_LVDS_CTRL_ID_SET_SYNC_CODE, CUS_LVDS_CTRL_ID_SET_L0_2LANE_SEL,
	CUS_LVDS_CTRL_ID_SET_L1_2LANE_SEL, CUS_LVDS_CTRL_ID_SET_2LANE_PN_SWAP,
	CUS_LVDS_CTRL_ID_SET_L0_4LANE_SEL, CUS_LVDS_CTRL_ID_SET_L1_4LANE_SEL,
	CUS_LVDS_CTRL_ID_SET_4LANE_PN_SWAP, CUS_LVDS_CTRL_ID_SET_L0_8LANE_SEL,
	CUS_LVDS_CTRL_ID_SET_L1_8LANE_SEL, CUS_LVDS_CTRL_ID_SET_8LANE_PN_SWAP,
	CUS_LVDS_CTRL_ID_SET_L0_16LANE_SEL, CUS_LVDS_CTRL_ID_SET_L1_16LANE_SEL,
	CUS_LVDS_CTRL_ID_SET_16LANE_PN_SWAP, CUS_LVDS_CTRL_ID_MAX
} CUS_LVDS_CTRL_ID_e;
typedef enum {
	CUS_SLAVE_MODE_CTRL_ID_INIT, CUS_SLAVE_MODE_CTRL_ID_DEINIT,
	CUS_SLAVE_MODE_CTRL_ID_ENABLE_XVS, CUS_SLAVE_MODE_CTRL_ID_ENABLE_XHS
} CUS_SLAVE_MODE_CTRL_ID_e;

/*
 * ISP sensor-interface call table; a driver reaches it through
 * handle->sensor_if_api and calls its members (PowerOff, Reset, MCLK, SetIOPad,
 * the SetCSI entries, and so on). Member order is the ABI. The module-side
 * struct carries more entries behind build-time gates; only the entries present
 * in this drop are declared.
 */
typedef struct __ISensorIfAPI {
	version_info version;
	void *pdata;
	int (*PowerOff)(u32 idx, CUS_CLK_POL pol);
	int (*Reset)(u32 idx, CUS_CLK_POL pol);
	int (*MCLK)(u32 idx, u8 bONOFF, CUS_MCLK_FREQ mclk);
	int (*SetIOPad)(u32 idx, CUS_SENIF_BUS ulSnrType, u32 ulSnrPadCfg);
	int (*SetCSI_Clk)(u32 idx, CUS_CSI_CLK clk);
	int (*SetCSI_Lane)(u32 idx, u16 num_lan, u8 bon_off);
	int (*SetCSI_LongPacketType)(u32 idx, u16 ctl_cfg0_15, u16 ctl_cfg16_31, u16 ctl_cfg32_47);
	int (*SetCSI_VC0HSmode)(CUS_CSI_VC_HS_MODE mode);
	int (*SetCSI_clk_data_skip)(u32 idx, u8 rx_clk_skip_ns, u8 rx_data_skip_ns);
	int (*SetCSI_hdr_mode)(u32 idx, CUS_HDR_MODE hdr_mode, u8 bon_off);
	int (*SetCSI_yuv_order_swap)(u32 idx, u8 swap);
	int (*SetCSI_User_def)(u32 idx, u8 user_def, u8 Packet_bit);
	int (*SetSkipFrame)(u32 idx, u32 fps, u32 cnt);
	int (*IrLed_SetTriggerType)(u32 idx, CUS_IRLED_EVT_CFG *EventCfg);
	int (*IrLed_SetIRLedDelay)(u32 idx, CUS_IRLED_DELAY_CFG *DelayConfig);
	int (*SetLVDS_Clk)(u32 idx, CUS_CSI_CLK clk);
	int (*SetLVDS_Lane)(u32 idx, u16 num_lan, u8 bon_off);
	int (*SetLVDS_NumVC)(u32 idx, u8 num_vc);
	int (*SetLVDS_SyncCode)(u32 idx, u8 vc, u16 sav_valid, u16 eav_valid, u16 sav_invalid, u16 eav_invalid, u16 mask);
	int (*SetLVDS_BitPerPixel)(u32 idx, u8 bpp);
	int (*SetLVDS_Init)(u32 idx, u16 num_lane);
	int (*SetLVDS_Deinit)(u32 idx);
	s32 (*SetSSM_Init)(u32 idx, u32 uSrcClk, CUS_SSM_TIMING_CFG *pXvs, CUS_SSM_TIMING_CFG *pXhs);
	s32 (*SetSSM_Deinit)(u32 idx);
	s32 (*SetSSM_EnableXvs)(u32 idx, u8 bEn);
	s32 (*LvdsCtrl)(u32 idx, CUS_LVDS_CTRL_ID_e eCtl, void *pParam);
	s32 (*SlaveModeCtrl)(u32 idx, CUS_SLAVE_MODE_CTRL_ID_e eCtl, void *pParam);
} ISensorIfAPI;

/* bus-specific interface attributes; 76 bytes, largest member is attr_lvds */
typedef union {
	struct { u32 parallel_reserved; } attr_parallel;
	struct {
		u32 mipi_lane_num;
		u32 mipi_data_format;
		u32 mipi_yuv_order;
		u32 mipi_hsync_mode;
		u32 mipi_sampling_delay;
		CUS_HDR_MODE mipi_hdr_mode;
		u32 mipi_hdr_virtual_channel_num;
	} attr_mipi;
	struct {
		u32 bt656_total_ch;
		u32 bt656_cur_ch;
		u32 bt656_ch_det_en;
		CUS_VIF_BT656_CHANNEL_SELECT bt656_ch_det_sel;
		u32 bt656_bit_swap;
		u32 bt656_8bit_mode;
		CUS_VIF_BT656_VSYNC_DELAY bt656_vsync_delay;
		u32 bt656_hsync_inv;
		u32 bt656_vsync_inv;
		u32 bt656_clamp_en;
		CUS_BT656_ClkEdge_e bt656_clkedge;
	} attr_bt656;
	struct {
		u32 lvds_lane_num;
		u32 lvds_data_format;
		u32 lvds_yuv_order;
		u32 lvds_hsync_mode;
		u32 lvds_sampling_delay;
		CUS_HDR_MODE lvds_hdr_mode;
		u32 lvds_hdr_virtual_channel_num;
		union {
			CUS_LVDS_MODE0_SYNC_CODE_PARAM_t sync_code_mode0[4];
			CUS_LVDS_MODE1_SYNC_CODE_PARAM_t sync_code_mode1[4];
		};
	} attr_lvds;
} InterfaceAttr_u;

/*
 * The sensor handle. A driver's entry fills the config fields and the callback
 * table; the module reads them by fixed offset (total 0xa64 = 2660 bytes).
 */
typedef struct __ms_cus_sensor {
	version_info version;
	char model_id[32];
	void *sen_handle;
	void *private_data;
	app_i2c_cfg i2c_cfg;
	i2c_handle_t *i2c_bus;
	app_spi_cfg spi_cfg;
	spi_handle_t *spi_bus;
	ISensorIfAPI *sensor_if_api;
	int ae_gain_delay;
	int ae_shutter_delay;
	int ae_gain_ctrl_num;
	int ae_shutter_ctrl_num;
	CUS_CLK_POL reset_POLARITY;
	CUS_CLK_POL pwdn_POLARITY;
	CUS_CLK_POL VSYNC_POLARITY;
	CUS_CLK_POL HSYNC_POLARITY;
	CUS_CLK_POL PCLK_POLARITY;
	CUS_CAMSENSOR_ISPTYPE isp_type;
	CUS_SEN_BAYER bayer_id;
	CUS_SEN_RGBIR RGBIR_id;
	CUS_SENIF_BUS sif_bus;
	CUS_DATAPRECISION data_prec;
	CUS_SEN_FMT_CONV_MODE data_mode;
	CUS_CAMSENSOR_ORIT orient;
	CUS_SENSOR_PAD_GROUP snr_pad_group;
	cus_camsensor_res_list video_res_supported;
	InterfaceAttr_u interface_attr;
	CUS_SLAVE_MODE_ATTR_t slave_mode_attr;
	u32 mclk;
	u32 sat_mingain;
	u32 nPixelSize;
	u32 CurTotalVertLine;
	u8 bChangeVTS;
	int (*pCus_sensor_poweron)(struct __ms_cus_sensor *handle, u32 idx);
	int (*pCus_sensor_poweroff)(struct __ms_cus_sensor *handle, u32 idx);
	int (*pCus_sensor_init)(struct __ms_cus_sensor *handle);
	int (*pCus_sensor_post_init)(struct __ms_cus_sensor *handle, u32 idx);
	int (*pCus_sensor_release)(struct __ms_cus_sensor *handle);
	int (*pCus_sensor_SetPatternMode)(struct __ms_cus_sensor *handle, u32 mode);
	int (*pCus_sensor_GetSensorID)(struct __ms_cus_sensor *handle, u32 *id);
	int (*pCus_sensor_GetVideoRes)(struct __ms_cus_sensor *handle, u32 res_idx, cus_camsensor_res **res);
	int (*pCus_sensor_GetCurVideoRes)(struct __ms_cus_sensor *handle, u32 *cur_idx, cus_camsensor_res **res);
	int (*pCus_sensor_SetVideoRes)(struct __ms_cus_sensor *handle, u32 res_id);
	int (*pCus_sensor_GetOrien)(struct __ms_cus_sensor *handle, CUS_CAMSENSOR_ORIT *ori);
	int (*pCus_sensor_SetOrien)(struct __ms_cus_sensor *handle, CUS_CAMSENSOR_ORIT ori);
	int (*pCus_sensor_GetSensorCap)(struct __ms_cus_sensor *handle, CUS_CAMSENSOR_CAP *cap);
	int (*pCus_sensor_AEStatusNotify)(struct __ms_cus_sensor *handle, CUS_CAMSENSOR_AE_STATUS_NOTIFY status);
	int (*pCus_sensor_GetAEUSecs)(struct __ms_cus_sensor *handle, u32 *us);
	int (*pCus_sensor_SetAEUSecs)(struct __ms_cus_sensor *handle, u32 us);
	int (*pCus_sensor_GetAEGain)(struct __ms_cus_sensor *handle, u32 *gain);
	int (*pCus_sensor_SetAEGain)(struct __ms_cus_sensor *handle, u32 gain);
	int (*pCus_sensor_GetAEMinMaxUSecs)(struct __ms_cus_sensor *handle, u32 *min, u32 *max);
	int (*pCus_sensor_GetAEMinMaxGain)(struct __ms_cus_sensor *handle, u32 *min, u32 *max);
	int (*pCus_sensor_GetFPS)(struct __ms_cus_sensor *handle);
	int (*pCus_sensor_SetFPS)(struct __ms_cus_sensor *handle, u32 fps);
	int (*pCus_sensor_SetAEGain_cal)(struct __ms_cus_sensor *handle, u32);
	int (*pCus_sensor_setCaliData_gain_linearity)(struct __ms_cus_sensor *handle, CUS_GAIN_GAP_ARRAY *pArray, u32 num);
	int (*pCus_sensor_GetShutterInfo)(struct __ms_cus_sensor *handle, CUS_SHUTTER_INFO *info);
	int (*pCus_sensor_GetVideoResNum)(struct __ms_cus_sensor *handle, u32 *ulres_num);
	int (*pCus_sensor_CustDefineFunction)(struct __ms_cus_sensor *handle, u32 cmd_id, void *param);
	int (*pCus_sensor_GetSrcType)(struct __ms_cus_sensor *handle, u32 plane_id, CUS_SNR_ANADEC_SRC_TYPE *psrc_type);
	int (*pCus_sensor_GetSrcAttr)(struct __ms_cus_sensor *handle, u32 plane_id, CUS_SNR_Anadec_SrcAttr_t *psrc_type);
	int (*pCus_sensor_SetSrcAttr)(struct __ms_cus_sensor *handle, u32 plane_id, CUS_SNR_Anadec_SrcAttr_t *psrc_type);
	u32 (*pCus_sensor_TryAEGain)(struct __ms_cus_sensor *handle, u32 gain);
	u32 (*pCus_sensor_TryAEShutter)(struct __ms_cus_sensor *handle, u32 us);
	int (*pCus_sensor_SwitchgSensorId)(struct __ms_cus_sensor *handle, u32 sensorId);
	int (*pCus_sensor_GetCurSwtichSensorId)(struct __ms_cus_sensor *handle, u32 *pu32sensorId);
} ms_cus_sensor;

typedef int (*SensorInitHandle)(ms_cus_sensor *handle);

#endif
