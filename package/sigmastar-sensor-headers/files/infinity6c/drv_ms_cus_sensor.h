/* SPDX-License-Identifier: MIT */
/* Copyright (c) 2026 the thingino SigmaStar port contributors */
/*
 * The sensor handle shared between the Infinity6C media module and a sensor
 * driver, and every type it holds. The module reads and writes the handle
 * at fixed offsets, so the layout is checked at compile time at the end of
 * this file.
 */
#ifndef DRV_MS_CUS_SENSOR_H
#define DRV_MS_CUS_SENSOR_H

#include <linux/types.h>
#include <linux/stddef.h>
#include "sensor_i2c_api.h"
#include "sensor_spi_api.h"

#ifndef SUCCESS
#define SUCCESS	0
#endif
#ifndef FAIL
#define FAIL	(-1)
#endif

/* Interface versions this header describes, checked by the module at load. */
#define SNR_HANDLE_VER_MAJOR	2
#define SNR_HANDLE_VER_MINOR	2
#define SNR_IF_API_VER_MAJOR	2
#define SNR_IF_API_VER_MINOR	1
#define SNR_I2C_VER_MAJOR	1
#define SNR_I2C_VER_MINOR	1

/* Enumerations; only the values drivers use are declared. */

typedef enum snr_pol {
	CUS_CLK_POL_POS = 0,
	CUS_CLK_POL_NEG = 1,
} snr_pol;

typedef enum snr_isp_type {
	ISP_EXT = 1,
} snr_isp_type;

typedef enum snr_bayer {
	CUS_BAYER_RG = 0,
	CUS_BAYER_GR = 1,
	CUS_BAYER_BG = 2,
	CUS_BAYER_GB = 3,
} snr_bayer;

typedef enum snr_rgbir {
	CUS_RGBIR_NONE = 0,
} snr_rgbir;

typedef enum snr_bus {
	CUS_SENIF_BUS_MIPI = 1,
} snr_bus;

typedef enum snr_data_prec {
	CUS_DATAPRECISION_10 = 1,
	CUS_DATAPRECISION_12 = 3,
} snr_data_prec;

typedef enum snr_data_mode {
	CUS_SEN_10TO12_9098 = 4,
	CUS_SEN_10TO12_9000 = 5,
} snr_data_mode;

/* M: mirrored, F: flipped. */
typedef enum {
	CUS_ORIT_M0F0 = 0,
	CUS_ORIT_M1F0 = 1,
	CUS_ORIT_M0F1 = 2,
	CUS_ORIT_M1F1 = 3,
} CUS_CAMSENSOR_ORIT;

typedef enum snr_pad_grp {
	CUS_SENSOR_PAD_GROUP_A = 0,
} snr_pad_grp;

typedef enum {
	CUS_CMU_CLK_27MHZ = 0,
	CUS_CMU_CLK_21P6MHZ = 1,
	CUS_CMU_CLK_12MHZ = 2,
	CUS_CMU_CLK_5P4MHZ = 3,
	CUS_CMU_CLK_36MHZ = 4,
	CUS_CMU_CLK_54MHZ = 5,
	CUS_CMU_CLK_43P2MHZ = 6,
	CUS_CMU_CLK_61P7MHZ = 7,
	CUS_CMU_CLK_72MHZ = 8,
	CUS_CMU_CLK_48MHZ = 9,
	CUS_CMU_CLK_24MHZ = 10,
	CUS_CMU_CLK_37P125MHZ = 11,
} CUS_MCLK_FREQ;

typedef enum snr_csi_clk {
	CUS_CSI_CLK_DISABLE = -1,
	CUS_CSI_CLK_216M = 4,
	CUS_CSI_CLK_288M = 5,
} snr_csi_clk;

typedef enum snr_csi_hs_mode {
	PACKET_HEADER_EDGE1 = 0,
	PACKET_FOOTER_EDGE = 3,
} snr_csi_hs_mode;

typedef enum snr_hdr_mode {
	CUS_HDR_MODE_NONE = 0,
	CUS_HDR_MODE_SONY_DOL = 1,
	CUS_HDR_MODE_DCG = 2,
} snr_hdr_mode;

typedef enum {
	CUS_FRAME_INACTIVE = 0,
	CUS_FRAME_ACTIVE = 1,
} CUS_CAMSENSOR_AE_STATUS_NOTIFY;

typedef enum snr_input_fmt {
	CUS_SEN_INPUT_FORMAT_RGB = 1,
} snr_input_fmt;

typedef enum snr_channel_mode {
	CUS_SENSOR_CHANNEL_MODE_REALTIME_NORMAL = 0,
	CUS_SENSOR_CHANNEL_MODE_RAW_STORE_HDR = 3,
} snr_channel_mode;

typedef enum snr_int_task {
	CUS_INT_TASK_AE = 1,
	CUS_INT_TASK_AWB = 2,
	CUS_INT_TASK_AF = 4,
	CUS_INT_TASK_VDOS = 16,
} snr_int_task;

/* Structures. */

typedef struct snr_res cus_camsensor_res;
struct snr_res {
	u32 width;
	u32 height;
	u32 max_fps;
	u32 min_fps;
	u32 crop_start_x;
	u32 crop_start_y;
	u32 nOutputWidth;
	u32 nOutputHeight;
	char strResDesc[32];
	u32 rsv_64;
	u32 rsv_68;
};

#define SNR_MAX_RES	31

typedef struct snr_res_list {
	u32 num_res;
	u32 ulcur_res;
	cus_camsensor_res res[SNR_MAX_RES];
} snr_res_list;

typedef struct snr_mipi_attr {
	u32 mipi_lane_num;
	u32 mipi_data_format;
	u32 mipi_yuv_order;
	u32 mipi_hsync_mode;
	u32 rsv_16;
	snr_hdr_mode mipi_hdr_mode;
	u32 mipi_hdr_virtual_channel_num;
} snr_mipi_attr;

/* Only the MIPI view is used; the raw bytes fix the union's size. */
typedef union snr_if_attr {
	snr_mipi_attr attr_mipi;
	u8 raw[76];
} snr_if_attr;

typedef struct {
	u32 length;
	u32 version;
} CUS_CAMSENSOR_CAP;

typedef struct {
	unsigned int gain;
	unsigned int offset;
} CUS_GAIN_GAP_ARRAY;

/* Shutter limits in nanoseconds. */
typedef struct {
	u32 length;
	u32 max;
	u32 min;
	u32 step;
} CUS_SHUTTER_INFO;

typedef struct {
	u8 RunLength;
	u8 Orders[16];
	u8 rsv_17;
} CUS_INT_TASK_ORDER;

/* The interface call table the module fills; drivers call through it. */
typedef struct snr_if_api {
	snr_if_version version;
	void *priv;
	int (*PowerOff)(u32 idx, snr_pol pol);
	int (*Reset)(u32 idx, snr_pol pol);
	int (*MCLK)(u32 idx, u8 on, CUS_MCLK_FREQ freq);
	int (*SetIOPad)(u32 idx, snr_bus bus, u32 lanes);
	int (*SetCSI_Clk)(u32 idx, snr_csi_clk clk);
	int (*SetCSI_Lane)(u32 idx, u16 lanes, u8 enable);
	int (*SetCSI_LongPacketType)(u32 idx, u16 ctl0, u16 ctl1, u16 ctl2);
	int (*SetCSI_HsMode)(snr_csi_hs_mode mode);
	int (*rsv_40)(u32 idx, u8 arg0, u8 arg1);
	int (*SetCSI_hdr_mode)(u32 idx, snr_hdr_mode mode, u8 enable);
	int (*rsv_48)(u32 idx, u8 arg0);
	int (*rsv_52)(u32 idx, u8 arg0, u8 arg1);
	int (*SetSkipFrame)(u32 idx, u32 arg0, u32 arg1);
	void *rsv_60[14];
} ISensorIfAPI;

/* The sensor handle. */

typedef struct __ms_cus_sensor ms_cus_sensor;

/* A driver's handle-init entry, given to the registration calls. */
typedef int (*SensorInitHandle)(ms_cus_sensor *handle);

struct __ms_cus_sensor {
	snr_if_version version;
	char model_id[32];
	void *rsv_36;
	void *private_data;
	snr_i2c_cfg i2c_cfg;
	snr_i2c_bus *i2c_bus;
	snr_spi_cfg spi_cfg;
	snr_spi_bus *spi_bus;
	ISensorIfAPI *sensor_if_api;

	int ae_gain_delay;
	int ae_shutter_delay;
	int ae_gain_ctrl_num;
	int ae_shutter_ctrl_num;

	snr_pol reset_POLARITY;
	snr_pol pwdn_POLARITY;
	snr_pol VSYNC_POLARITY;
	snr_pol HSYNC_POLARITY;
	snr_pol PCLK_POLARITY;

	snr_isp_type isp_type;
	snr_bayer bayer_id;
	snr_rgbir RGBIR_id;
	snr_bus sif_bus;
	snr_data_prec data_prec;
	snr_data_mode data_mode;
	CUS_CAMSENSOR_ORIT orient;
	snr_pad_grp snr_pad_group;

	snr_res_list video_res_supported;
	snr_if_attr interface_attr;
	u8 rsv_2468[36];

	u32 mclk;		/* a CUS_MCLK_FREQ value */
	u32 sat_mingain;
	u32 rsv_2512;
	u32 rsv_2516;
	u8 rsv_2520;
	u8 rsv_2521[3];

	int (*pCus_sensor_poweron)(struct __ms_cus_sensor *, u32);
	int (*pCus_sensor_poweroff)(struct __ms_cus_sensor *, u32);
	int (*pCus_sensor_init)(struct __ms_cus_sensor *);
	int (*rsv_cb_2536)(struct __ms_cus_sensor *, u32);
	int (*pCus_sensor_release)(struct __ms_cus_sensor *);
	int (*pCus_sensor_SetPatternMode)(struct __ms_cus_sensor *, u32);
	int (*pCus_sensor_GetSensorID)(struct __ms_cus_sensor *, u32 *);
	int (*pCus_sensor_GetVideoRes)(struct __ms_cus_sensor *, u32, cus_camsensor_res **);
	int (*pCus_sensor_GetCurVideoRes)(struct __ms_cus_sensor *, u32 *, cus_camsensor_res **);
	int (*pCus_sensor_SetVideoRes)(struct __ms_cus_sensor *, u32);
	int (*pCus_sensor_GetOrien)(struct __ms_cus_sensor *, CUS_CAMSENSOR_ORIT *);
	int (*pCus_sensor_SetOrien)(struct __ms_cus_sensor *, CUS_CAMSENSOR_ORIT);
	int (*pCus_sensor_GetSensorCap)(struct __ms_cus_sensor *, CUS_CAMSENSOR_CAP *);
	int (*pCus_sensor_AEStatusNotify)(struct __ms_cus_sensor *, CUS_CAMSENSOR_AE_STATUS_NOTIFY);
	int (*pCus_sensor_GetAEUSecs)(struct __ms_cus_sensor *, u32 *);
	int (*pCus_sensor_SetAEUSecs)(struct __ms_cus_sensor *, u32);
	int (*pCus_sensor_GetAEGain)(struct __ms_cus_sensor *, u32 *);
	int (*pCus_sensor_SetAEGain)(struct __ms_cus_sensor *, u32);
	int (*pCus_sensor_GetAEMinMaxUSecs)(struct __ms_cus_sensor *, u32 *, u32 *);
	int (*pCus_sensor_GetAEMinMaxGain)(struct __ms_cus_sensor *, u32 *, u32 *);
	int (*pCus_sensor_GetFPS)(struct __ms_cus_sensor *);
	int (*pCus_sensor_SetFPS)(struct __ms_cus_sensor *, u32);
	int (*pCus_sensor_SetAEGain_cal)(struct __ms_cus_sensor *, u32);
	int (*pCus_sensor_setCaliData_gain_linearity)(struct __ms_cus_sensor *,
						      CUS_GAIN_GAP_ARRAY *, u32);
	int (*pCus_sensor_GetShutterInfo)(struct __ms_cus_sensor *, CUS_SHUTTER_INFO *);
	int (*pCus_sensor_GetVideoResNum)(struct __ms_cus_sensor *, u32 *);
	int (*pCus_sensor_CustDefineFunction)(struct __ms_cus_sensor *, u32, void *);

	/* Callbacks no driver sets; the ones at 2644 and 2648 return u32. */
	void *rsv_cb_2632[7];
};

/*
 * Layout checks. The module was built for a 32-bit ARM target; the offsets
 * that depend on pointer size are checked only there.
 */
#define SNR_CHECK_SIZE(type, size) \
	_Static_assert(sizeof(type) == (size), "size of " #type)
#define SNR_CHECK_OFF(type, field, off) \
	_Static_assert(offsetof(type, field) == (off), "offset of " #type "." #field)

SNR_CHECK_SIZE(snr_if_version, 4);
SNR_CHECK_OFF(snr_if_version, minor, 2);
SNR_CHECK_SIZE(I2C_ARRAY, 4);
SNR_CHECK_OFF(I2C_ARRAY, data, 2);
SNR_CHECK_SIZE(snr_i2c_rw, 8);
SNR_CHECK_OFF(snr_i2c_rw, reg, 4);
SNR_CHECK_OFF(snr_i2c_rw, data, 6);
SNR_CHECK_SIZE(snr_i2c_cfg, 16);
SNR_CHECK_OFF(snr_i2c_cfg, fmt, 4);
SNR_CHECK_OFF(snr_i2c_cfg, speed, 8);
SNR_CHECK_OFF(snr_i2c_cfg, address, 12);
SNR_CHECK_OFF(snr_i2c_cfg, reserved, 14);
SNR_CHECK_SIZE(snr_spi_cfg, 12);
SNR_CHECK_OFF(snr_spi_cfg, rsv_4, 4);
SNR_CHECK_OFF(snr_spi_cfg, rsv_5, 5);
SNR_CHECK_OFF(snr_spi_cfg, rsv_6, 6);
SNR_CHECK_OFF(snr_spi_cfg, rsv_10, 10);

SNR_CHECK_SIZE(snr_pol, 4);
SNR_CHECK_SIZE(snr_isp_type, 4);
SNR_CHECK_SIZE(snr_bayer, 4);
SNR_CHECK_SIZE(snr_rgbir, 4);
SNR_CHECK_SIZE(snr_bus, 4);
SNR_CHECK_SIZE(snr_data_prec, 4);
SNR_CHECK_SIZE(snr_data_mode, 4);
SNR_CHECK_SIZE(CUS_CAMSENSOR_ORIT, 4);
SNR_CHECK_SIZE(snr_pad_grp, 4);
SNR_CHECK_SIZE(CUS_MCLK_FREQ, 4);
SNR_CHECK_SIZE(snr_csi_clk, 4);
SNR_CHECK_SIZE(snr_csi_hs_mode, 4);
SNR_CHECK_SIZE(snr_hdr_mode, 4);
SNR_CHECK_SIZE(CUS_CAMSENSOR_AE_STATUS_NOTIFY, 4);
SNR_CHECK_SIZE(snr_input_fmt, 4);
SNR_CHECK_SIZE(snr_channel_mode, 4);
SNR_CHECK_SIZE(snr_int_task, 4);

SNR_CHECK_SIZE(cus_camsensor_res, 72);
SNR_CHECK_OFF(cus_camsensor_res, nOutputHeight, 28);
SNR_CHECK_OFF(cus_camsensor_res, strResDesc, 32);
SNR_CHECK_OFF(cus_camsensor_res, rsv_64, 64);
SNR_CHECK_OFF(cus_camsensor_res, rsv_68, 68);
SNR_CHECK_SIZE(snr_res_list, 2240);
SNR_CHECK_OFF(snr_res_list, res, 8);
SNR_CHECK_SIZE(snr_mipi_attr, 28);
SNR_CHECK_OFF(snr_mipi_attr, mipi_hsync_mode, 12);
SNR_CHECK_OFF(snr_mipi_attr, mipi_hdr_mode, 20);
SNR_CHECK_OFF(snr_mipi_attr, mipi_hdr_virtual_channel_num, 24);
SNR_CHECK_SIZE(snr_if_attr, 76);
SNR_CHECK_SIZE(CUS_CAMSENSOR_CAP, 8);
SNR_CHECK_SIZE(CUS_GAIN_GAP_ARRAY, 8);
SNR_CHECK_SIZE(CUS_SHUTTER_INFO, 16);
SNR_CHECK_OFF(CUS_SHUTTER_INFO, step, 12);
SNR_CHECK_SIZE(CUS_INT_TASK_ORDER, 18);
SNR_CHECK_OFF(CUS_INT_TASK_ORDER, Orders, 1);
SNR_CHECK_OFF(CUS_INT_TASK_ORDER, rsv_17, 17);

#if defined(__SIZEOF_POINTER__) && __SIZEOF_POINTER__ == 4
SNR_CHECK_SIZE(snr_i2c_burst, 8);
SNR_CHECK_OFF(snr_i2c_burst, data, 4);
SNR_CHECK_SIZE(snr_i2c_bus, 48);
SNR_CHECK_OFF(snr_i2c_bus, rsv_8, 8);
SNR_CHECK_OFF(snr_i2c_bus, open, 12);
SNR_CHECK_OFF(snr_i2c_bus, close, 16);
SNR_CHECK_OFF(snr_i2c_bus, i2c_tx, 20);
SNR_CHECK_OFF(snr_i2c_bus, i2c_rx, 24);
SNR_CHECK_OFF(snr_i2c_bus, i2c_array_tx, 28);
SNR_CHECK_OFF(snr_i2c_bus, burst_tx, 32);
SNR_CHECK_OFF(snr_i2c_bus, burst_rx, 36);
SNR_CHECK_OFF(snr_i2c_bus, i2c_array_rx, 40);
SNR_CHECK_OFF(snr_i2c_bus, rw_array, 44);
SNR_CHECK_SIZE(snr_spi_bus, 28);
SNR_CHECK_OFF(snr_spi_bus, ops, 12);

SNR_CHECK_SIZE(ISensorIfAPI, 116);
SNR_CHECK_OFF(ISensorIfAPI, priv, 4);
SNR_CHECK_OFF(ISensorIfAPI, PowerOff, 8);
SNR_CHECK_OFF(ISensorIfAPI, Reset, 12);
SNR_CHECK_OFF(ISensorIfAPI, MCLK, 16);
SNR_CHECK_OFF(ISensorIfAPI, SetIOPad, 20);
SNR_CHECK_OFF(ISensorIfAPI, SetCSI_Clk, 24);
SNR_CHECK_OFF(ISensorIfAPI, SetCSI_Lane, 28);
SNR_CHECK_OFF(ISensorIfAPI, SetCSI_LongPacketType, 32);
SNR_CHECK_OFF(ISensorIfAPI, SetCSI_HsMode, 36);
SNR_CHECK_OFF(ISensorIfAPI, rsv_40, 40);
SNR_CHECK_OFF(ISensorIfAPI, SetCSI_hdr_mode, 44);
SNR_CHECK_OFF(ISensorIfAPI, rsv_48, 48);
SNR_CHECK_OFF(ISensorIfAPI, rsv_52, 52);
SNR_CHECK_OFF(ISensorIfAPI, SetSkipFrame, 56);
SNR_CHECK_OFF(ISensorIfAPI, rsv_60, 60);

SNR_CHECK_SIZE(ms_cus_sensor, 2660);
SNR_CHECK_OFF(ms_cus_sensor, model_id, 4);
SNR_CHECK_OFF(ms_cus_sensor, rsv_36, 36);
SNR_CHECK_OFF(ms_cus_sensor, private_data, 40);
SNR_CHECK_OFF(ms_cus_sensor, i2c_cfg, 44);
SNR_CHECK_OFF(ms_cus_sensor, i2c_bus, 60);
SNR_CHECK_OFF(ms_cus_sensor, spi_cfg, 64);
SNR_CHECK_OFF(ms_cus_sensor, spi_bus, 76);
SNR_CHECK_OFF(ms_cus_sensor, sensor_if_api, 80);
SNR_CHECK_OFF(ms_cus_sensor, ae_gain_delay, 84);
SNR_CHECK_OFF(ms_cus_sensor, ae_shutter_delay, 88);
SNR_CHECK_OFF(ms_cus_sensor, ae_gain_ctrl_num, 92);
SNR_CHECK_OFF(ms_cus_sensor, ae_shutter_ctrl_num, 96);
SNR_CHECK_OFF(ms_cus_sensor, reset_POLARITY, 100);
SNR_CHECK_OFF(ms_cus_sensor, pwdn_POLARITY, 104);
SNR_CHECK_OFF(ms_cus_sensor, VSYNC_POLARITY, 108);
SNR_CHECK_OFF(ms_cus_sensor, HSYNC_POLARITY, 112);
SNR_CHECK_OFF(ms_cus_sensor, PCLK_POLARITY, 116);
SNR_CHECK_OFF(ms_cus_sensor, isp_type, 120);
SNR_CHECK_OFF(ms_cus_sensor, bayer_id, 124);
SNR_CHECK_OFF(ms_cus_sensor, RGBIR_id, 128);
SNR_CHECK_OFF(ms_cus_sensor, sif_bus, 132);
SNR_CHECK_OFF(ms_cus_sensor, data_prec, 136);
SNR_CHECK_OFF(ms_cus_sensor, data_mode, 140);
SNR_CHECK_OFF(ms_cus_sensor, orient, 144);
SNR_CHECK_OFF(ms_cus_sensor, snr_pad_group, 148);
SNR_CHECK_OFF(ms_cus_sensor, video_res_supported, 152);
SNR_CHECK_OFF(ms_cus_sensor, interface_attr, 2392);
SNR_CHECK_OFF(ms_cus_sensor, rsv_2468, 2468);
SNR_CHECK_OFF(ms_cus_sensor, mclk, 2504);
SNR_CHECK_OFF(ms_cus_sensor, sat_mingain, 2508);
SNR_CHECK_OFF(ms_cus_sensor, rsv_2512, 2512);
SNR_CHECK_OFF(ms_cus_sensor, rsv_2516, 2516);
SNR_CHECK_OFF(ms_cus_sensor, rsv_2520, 2520);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_poweron, 2524);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_poweroff, 2528);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_init, 2532);
SNR_CHECK_OFF(ms_cus_sensor, rsv_cb_2536, 2536);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_release, 2540);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_SetPatternMode, 2544);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_GetSensorID, 2548);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_GetVideoRes, 2552);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_GetCurVideoRes, 2556);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_SetVideoRes, 2560);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_GetOrien, 2564);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_SetOrien, 2568);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_GetSensorCap, 2572);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_AEStatusNotify, 2576);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_GetAEUSecs, 2580);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_SetAEUSecs, 2584);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_GetAEGain, 2588);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_SetAEGain, 2592);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_GetAEMinMaxUSecs, 2596);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_GetAEMinMaxGain, 2600);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_GetFPS, 2604);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_SetFPS, 2608);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_SetAEGain_cal, 2612);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_setCaliData_gain_linearity, 2616);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_GetShutterInfo, 2620);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_GetVideoResNum, 2624);
SNR_CHECK_OFF(ms_cus_sensor, pCus_sensor_CustDefineFunction, 2628);
SNR_CHECK_OFF(ms_cus_sensor, rsv_cb_2632, 2632);
#endif

#endif /* DRV_MS_CUS_SENSOR_H */
