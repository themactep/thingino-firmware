/* SPDX-License-Identifier: MIT */
/*
 * drv_sensor_common.h - sensor-driver module entry macros (clean-room).
 *
 * Our own definition of the SENSOR_DRV_ENTRY_IMPL_* macros a sensor driver
 * uses to declare its module parameters and its init/exit entry points, which
 * register the driver's entry with the Infinity6C MI module. Reproduces the
 * Linux-kernel code path only (the path our drivers build). Written from the
 * module's exported registration API and our drivers' usage; no text is copied
 * from any SigmaStar SDK header.
 *
 * Copyright (c) 2026 the thingino SigmaStar port contributors.
 */
#ifndef DRV_SENSOR_COMMON_H
#define DRV_SENSOR_COMMON_H

#if defined(__KERNEL__)
#define CAM_OS_LINUX_KERNEL
#endif

#include <cam_os_wrapper.h>
#include <drv_ms_cus_sensor.h>
#include <drv_sensor.h>
#include <stdbool.h>

#if defined(CAM_OS_LINUX_KERNEL)

#include <linux/delay.h>
#include <linux/init.h>
#include <linux/kernel.h>
#include <linux/module.h>
#include <linux/string.h>

/* module parameters a driver declares at its entry */
#define SENSOR_DRV_ENTRY_IMPL_BEGIN(Name)                                \
	int chmap = 0;                                                    \
	module_param(chmap, int, S_IRUSR | S_IWUSR | S_IRGRP | S_IWGRP);  \
	MODULE_PARM_DESC(chmap, "VIF channel mapping");                   \
	char *mclk = "use default parameter";                            \
	module_param(mclk, charp, S_IRUSR | S_IWUSR | S_IRGRP | S_IWGRP); \
	MODULE_PARM_DESC(mclk, "Assign MCLK");

int lane_num = 2;
module_param(lane_num, int, S_IRUSR | S_IWUSR | S_IRGRP | S_IWGRP);
MODULE_PARM_DESC(lane_num, "sensor output lane number");
int hdr_lane_num = 4;
module_param(hdr_lane_num, int, S_IRUSR | S_IWUSR | S_IRGRP | S_IWGRP);
MODULE_PARM_DESC(hdr_lane_num, "sensor output lane number");
ulong i2c_slave_id = 0;
module_param(i2c_slave_id, ulong, S_IRUSR | S_IWUSR | S_IRGRP | S_IWGRP);
MODULE_PARM_DESC(i2c_slave_id, "sensor i2c slave id");

/* plain (non-private-data) init/exit entry */
#define SENSOR_DRV_ENTRY_IMPL_END(Name, LinearEntry, HdrSefEntry, HdrLefEntry)                      \
	static int __init Name##_init_driver(void)                                                 \
	{                                                                                          \
		int nCamID = 0;                                                                    \
		void *p0 = LinearEntry;                                                            \
		void *p1 = HdrSefEntry;                                                            \
		void *p2 = HdrLefEntry;                                                            \
		if (DrvSensorHandleVer(CUS_CAMSENSOR_HANDLE_MAJ_VER, CUS_CAMSENSOR_HANDLE_MIN_VER) == FAIL) \
			return FAIL;                                                               \
		if (DrvSensorIFVer(CUS_CAMSENSORIF_MAJ_VER, CUS_CAMSENSORIF_MIN_VER) == FAIL)      \
			return FAIL;                                                               \
		if (DrvSensorI2CVer(CUS_CAMSENSOR_I2C_MAJ_VER, CUS_CAMSENSOR_I2C_MIN_VER) == FAIL) \
			return FAIL;                                                               \
		for (nCamID = 0; nCamID < MAX_CAMID_LEN; ++nCamID) {                               \
			if ((chmap >> nCamID) & 0x1) {                                             \
				if (p0) {                                                          \
					DrvRegisterSensorDriver(nCamID, LinearEntry);              \
					DrvRegisterSensorI2CSlaveID(nCamID, (i2c_slave_id >> (nCamID * 8)) & 0xFF); \
					pr_info("Connect %s linear to sensor pad %d\n", __FUNCTION__, nCamID); \
				}                                                                  \
				if (p1) {                                                          \
					DrvRegisterPlaneDriver(nCamID, 1, HdrSefEntry);            \
					DrvRegisterPlaneI2CSlaveID(nCamID, 1, (i2c_slave_id >> (nCamID * 8)) & 0xFF); \
					pr_info("Connect %s SEF to vif sensor pad %d\n", __FUNCTION__, nCamID); \
				}                                                                  \
				if (p2) {                                                          \
					DrvRegisterPlaneDriver(nCamID, 0, HdrLefEntry);            \
					DrvRegisterPlaneI2CSlaveID(nCamID, 0, (i2c_slave_id >> (nCamID * 8)) & 0xFF); \
					pr_info("Connect %s LEF to sensor pad %d\n", __FUNCTION__, nCamID); \
				}                                                                  \
			}                                                                          \
		}                                                                                  \
		return 0;                                                                          \
	}                                                                                          \
	static void __exit Name##_exit_driver(void)                                                \
	{                                                                                          \
		pr_info("sensordrv exit");                                                         \
	}                                                                                          \
	subsys_initcall(Name##_init_driver);                                                       \
	module_exit(Name##_exit_driver);                                                           \
	MODULE_DESCRIPTION("Sensor_" #Name);                                                       \
	MODULE_AUTHOR("SigmaStar");                                                                 \
	MODULE_LICENSE("Proprietary");

#define SENSOR_DRV_PARAM_MCLK() (mclk)
#define SENSOR_USLEEP_(us) CamOsUsSleep(us)
#define SENSOR_MSLEEP_(ms) CamOsMsSleep(ms)

/* extension entry: allocates a per-pad private-data block */
#define SENSOR_DRV_ENTRY_IMPL_BEGIN_EX(Name) SENSOR_DRV_ENTRY_IMPL_BEGIN(Name)

#define MAX_CAMID_LEN 9
#define SENSOR_DRV_ENTRY_IMPL_END_EX(Name, LinearEntry, HdrSefEntry, HdrLefEntry, PrivateDataType)                        \
	static PrivateDataType *g_pData[2][MAX_CAMID_LEN] = { { 0, 0, 0, 0, 0, 0, 0, 0, 0 }, { 0, 0, 0, 0, 0, 0, 0, 0, 0 } }; \
	static int __init Name##_init_driver(void)                                                                         \
	{                                                                                                                  \
		int nCamID = 0;                                                                                            \
		void *p0 = LinearEntry;                                                                                    \
		void *p1 = HdrSefEntry;                                                                                    \
		void *p2 = HdrLefEntry;                                                                                    \
		if (DrvSensorHandleVer(CUS_CAMSENSOR_HANDLE_MAJ_VER, CUS_CAMSENSOR_HANDLE_MIN_VER) == FAIL)                \
			return FAIL;                                                                                       \
		if (DrvSensorIFVer(CUS_CAMSENSORIF_MAJ_VER, CUS_CAMSENSORIF_MIN_VER) == FAIL)                             \
			return FAIL;                                                                                       \
		if (DrvSensorI2CVer(CUS_CAMSENSOR_I2C_MAJ_VER, CUS_CAMSENSOR_I2C_MIN_VER) == FAIL)                        \
			return FAIL;                                                                                       \
		for (nCamID = 0; nCamID < MAX_CAMID_LEN; ++nCamID) {                                                       \
			if ((chmap >> nCamID) & 0x1) {                                                                     \
				if (p0) {                                                                                  \
					void *pData = CamOsMemAlloc(sizeof(PrivateDataType));                              \
					memset(pData, 0, sizeof(PrivateDataType));                                         \
					DrvRegisterSensorDriverEx(nCamID, LinearEntry, pData);                             \
					DrvRegisterSensorI2CSlaveID(nCamID, (i2c_slave_id >> (nCamID * 8)) & 0xFF);         \
					pr_info("Connect %s linear to sensor pad %d\n", __FUNCTION__, nCamID);             \
					g_pData[0][nCamID] = pData;                                                        \
				}                                                                                          \
				if (p1 || p2) {                                                                            \
					void *pData = CamOsMemAlloc(sizeof(PrivateDataType));                              \
					memset(pData, 0, sizeof(PrivateDataType));                                         \
					if (p1) {                                                                          \
						DrvRegisterPlaneDriverEx(nCamID, 1, HdrSefEntry, pData);                   \
						DrvRegisterPlaneI2CSlaveID(nCamID, 1, (i2c_slave_id >> (nCamID * 8)) & 0xFF); \
						pr_info("Connect %s SEF to vif sensor pad %d\n", __FUNCTION__, nCamID);     \
					}                                                                                  \
					if (p2) {                                                                          \
						DrvRegisterPlaneDriverEx(nCamID, 0, HdrLefEntry, pData);                   \
						DrvRegisterPlaneI2CSlaveID(nCamID, 0, (i2c_slave_id >> (nCamID * 8)) & 0xFF); \
						pr_info("Connect %s LEF to sensor pad %d\n", __FUNCTION__, nCamID);         \
					}                                                                                  \
					g_pData[1][nCamID] = pData;                                                        \
				}                                                                                          \
			}                                                                                                  \
		}                                                                                                          \
		return 0;                                                                                                  \
	}                                                                                                                  \
	static void __exit Name##_exit_driver(void)                                                                        \
	{                                                                                                                  \
		int nCamID = 0;                                                                                            \
		for (nCamID = 0; nCamID < MAX_CAMID_LEN; ++nCamID) {                                                       \
			if ((chmap >> nCamID) & 0x1) {                                                                     \
				if (g_pData[0][nCamID] || g_pData[1][nCamID]) {                                            \
					DrvUnregisterSensorDriverEx(nCamID);                                               \
					if (g_pData[0][nCamID]) {                                                          \
						CamOsMemRelease((void *)g_pData[0][nCamID]);                               \
						g_pData[0][nCamID] = 0;                                                    \
					}                                                                                  \
					if (g_pData[1][nCamID]) {                                                          \
						CamOsMemRelease((void *)g_pData[1][nCamID]);                               \
						g_pData[1][nCamID] = 0;                                                    \
					}                                                                                  \
				}                                                                                          \
			}                                                                                                  \
		}                                                                                                          \
	}                                                                                                                  \
	subsys_initcall(Name##_init_driver);                                                                               \
	module_exit(Name##_exit_driver);                                                                                   \
	MODULE_DESCRIPTION("Sensor_" #Name);                                                                               \
	MODULE_AUTHOR("SigmaStar");                                                                                         \
	MODULE_LICENSE("Proprietary");

#endif /* CAM_OS_LINUX_KERNEL */

#endif
