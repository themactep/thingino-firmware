/* SPDX-License-Identifier: MIT */
/* Copyright (c) 2026 the thingino SigmaStar port contributors */
/*
 * Common includes for sensor drivers and the two macros that turn a driver
 * file into a loadable module: SENSOR_DRV_ENTRY_IMPL_BEGIN_EX declares the
 * module parameters, SENSOR_DRV_ENTRY_IMPL_END_EX the init and exit that
 * register the driver with the media module for each selected sensor pad.
 */
#ifndef DRV_SENSOR_COMMON_H
#define DRV_SENSOR_COMMON_H

#include <linux/kernel.h>
#include <linux/module.h>
#include <linux/moduleparam.h>
#include <linux/string.h>
#include <linux/delay.h>
#include <linux/slab.h>
#include "cam_os_wrapper.h"
#include "drv_ms_cus_sensor.h"
#include "drv_sensor.h"

/* A driver sets SENSOR_DRV_LICENSE before including this header to choose its licence. */
#ifdef SENSOR_DRV_LICENSE
#define SNR_MODULE_LICENSE	SENSOR_DRV_LICENSE
#else
#define SNR_MODULE_LICENSE	"Proprietary"
#endif

#define SNR_MAX_PADS		9
#define SNR_PLANE_LEF		0
#define SNR_PLANE_SEF		1

/* Byte n of the i2c_slave_id parameter is pad n's address override. */
#define SNR_PAD_SLAVE_ID(ids, pad) \
	((8 * (pad) < BITS_PER_LONG) ? (u32)(((ids) >> (8 * (pad))) & 0xff) : 0U)

/*
 * Registers what a pad gets: the linear driver when lin_priv is set, the
 * HDR planes when hdr_priv is set. Returns NULL on success, otherwise the
 * name of the call that failed; the caller then releases the pad.
 */
static inline const char *snr_register_pad(u32 pad, u32 sid, SensorInitHandle lin,
					   void *lin_priv, SensorInitHandle sef,
					   SensorInitHandle lef, void *hdr_priv)
{
	if (lin_priv) {
		if (DrvRegisterSensorDriverEx(pad, lin, lin_priv))
			return "DrvRegisterSensorDriverEx";
		if (DrvRegisterSensorI2CSlaveID(pad, sid))
			return "DrvRegisterSensorI2CSlaveID";
	}
	if (hdr_priv && sef) {
		if (DrvRegisterPlaneDriverEx(pad, SNR_PLANE_SEF, sef, hdr_priv))
			return "DrvRegisterPlaneDriverEx (SEF)";
		if (DrvRegisterPlaneI2CSlaveID(pad, SNR_PLANE_SEF, sid))
			return "DrvRegisterPlaneI2CSlaveID (SEF)";
	}
	if (hdr_priv && lef) {
		if (DrvRegisterPlaneDriverEx(pad, SNR_PLANE_LEF, lef, hdr_priv))
			return "DrvRegisterPlaneDriverEx (LEF)";
		if (DrvRegisterPlaneI2CSlaveID(pad, SNR_PLANE_LEF, sid))
			return "DrvRegisterPlaneI2CSlaveID (LEF)";
	}
	return NULL;
}

/* Logs what a kept pad was bound to. */
static inline void snr_log_bound(const char *name, u32 pad, bool lin, bool sef, bool lef)
{
	if (lin)
		pr_info("%s: linear mode bound to pad %u\n", name, pad);
	if (sef)
		pr_info("%s: HDR SEF bound to pad %u\n", name, pad);
	if (lef)
		pr_info("%s: HDR LEF bound to pad %u\n", name, pad);
}

#define SENSOR_DRV_ENTRY_IMPL_BEGIN_EX(name)						\
	static int chmap;								\
	module_param(chmap, int, 0660);							\
	MODULE_PARM_DESC(chmap, "Sensor pads to bind, bit n for pad n");		\
	static int lane_num = 2;							\
	module_param(lane_num, int, 0660);						\
	MODULE_PARM_DESC(lane_num, "MIPI lanes in linear mode");			\
	static int hdr_lane_num = 4;							\
	module_param(hdr_lane_num, int, 0660);						\
	MODULE_PARM_DESC(hdr_lane_num, "MIPI lanes in HDR mode");			\
	static unsigned long i2c_slave_id;						\
	module_param(i2c_slave_id, ulong, 0660);					\
	MODULE_PARM_DESC(i2c_slave_id, "I2C address per pad, byte n for pad n (0: default)")

#define SENSOR_DRV_ENTRY_IMPL_END_EX(name, init_linear, init_sef, init_lef, priv_type)	\
	static void *name##_linear_priv[SNR_MAX_PADS];					\
	static void *name##_hdr_priv[SNR_MAX_PADS];					\
											\
	static int __init name##_sensor_mod_init(void)					\
	{										\
		SensorInitHandle lin = (init_linear);					\
		SensorInitHandle sef = (init_sef);					\
		SensorInitHandle lef = (init_lef);					\
		void *lobj, *hobj;							\
		const char *failed;							\
		u32 pad, sid;								\
											\
		if (DrvSensorHandleVer(SNR_HANDLE_VER_MAJOR, SNR_HANDLE_VER_MINOR) == -1) \
			return -1;							\
		if (DrvSensorIFVer(SNR_IF_API_VER_MAJOR, SNR_IF_API_VER_MINOR) == -1)	\
			return -1;							\
		if (DrvSensorI2CVer(SNR_I2C_VER_MAJOR, SNR_I2C_VER_MINOR) == -1)	\
			return -1;							\
											\
		for (pad = 0; pad < SNR_MAX_PADS; pad++) {				\
			if (!(chmap & (1 << pad)))					\
				continue;						\
			sid = SNR_PAD_SLAVE_ID(i2c_slave_id, pad);			\
			lobj = NULL;							\
			hobj = NULL;							\
			if (lin) {							\
				lobj = kzalloc(sizeof(priv_type), GFP_KERNEL);		\
				if (!lobj) {						\
					pr_err("%s: no memory for pad %u\n", #name, pad); \
					continue;					\
				}							\
			}								\
			if (sef || lef) {						\
				hobj = kzalloc(sizeof(priv_type), GFP_KERNEL);		\
				if (!hobj) {						\
					pr_err("%s: no memory for HDR on pad %u\n", #name, pad); \
					if (!lobj)					\
						continue;				\
				}							\
			}								\
			failed = snr_register_pad(pad, sid, lin, lobj, sef, lef, hobj);	\
			if (failed) {							\
				pr_err("%s: %s failed on pad %u\n", #name, failed, pad); \
				DrvSensorRelease(pad);					\
				kfree(lobj);						\
				kfree(hobj);						\
				continue;						\
			}								\
			name##_linear_priv[pad] = lobj;					\
			name##_hdr_priv[pad] = hobj;					\
			snr_log_bound(#name, pad, lobj != NULL, hobj && sef, hobj && lef); \
		}									\
		return 0;								\
	}										\
											\
	static void __exit name##_sensor_mod_exit(void)				\
	{										\
		u32 pad;								\
											\
		for (pad = 0; pad < SNR_MAX_PADS; pad++) {				\
			if (!(chmap & (1 << pad)))					\
				continue;						\
			if (!name##_linear_priv[pad] && !name##_hdr_priv[pad])		\
				continue;						\
			DrvSensorRelease(pad);						\
			kfree(name##_linear_priv[pad]);					\
			name##_linear_priv[pad] = NULL;					\
			kfree(name##_hdr_priv[pad]);					\
			name##_hdr_priv[pad] = NULL;					\
		}									\
	}										\
											\
	module_init(name##_sensor_mod_init);						\
	module_exit(name##_sensor_mod_exit);						\
	MODULE_DESCRIPTION("Infinity6C sensor driver for " #name);			\
	MODULE_LICENSE(SNR_MODULE_LICENSE)

#endif /* DRV_SENSOR_COMMON_H */
