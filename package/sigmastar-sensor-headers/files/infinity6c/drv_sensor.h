/* SPDX-License-Identifier: MIT */
/*
 * drv_sensor.h - Infinity6C sensor-driver helpers and module entry points
 * (clean-room).
 *
 * Our own declaration of the logging/sleep helper macros a sensor driver uses
 * and the prototypes of the registration entry points the module exports.
 * Reconstructed from the module's exported symbols and our drivers' usage; no
 * text is copied from any SigmaStar SDK header.
 *
 * Copyright (c) 2026 the thingino SigmaStar port contributors.
 */
#ifndef DRV_SENSOR_H
#define DRV_SENSOR_H

#include <cam_os_wrapper.h>
#include <drv_ms_cus_sensor.h>

#define SENSOR_DMSG(args...) \
	do {                 \
	} while (0)
#define SENSOR_EMSG(args...) CamOsPrintf(args)
#define SENSOR_IMSG(args...) CamOsPrintf(args)

extern s32 WriteRegisterPair(int slaveAddr, short reg, unsigned short value, ISP_I2C_FMT fmt);
extern u64 intlog10(u32 value);
extern u64 intlog2(u32 value);
extern s32 DrvRegisterSensorDriver(u32 nCamID, SensorInitHandle pfnSensorInitHandle);
extern s32 DrvRegisterPlaneDriver(u32 nCamID, u32 nPlaneID, SensorInitHandle pfnSensorInitHandle);
extern s32 DrvRegisterSensorDriverEx(u32 nSNRPadID, SensorInitHandle pfnSensorInitHandle, void *pPrivateData);
extern s32 DrvRegisterPlaneDriverEx(u32 nSNRPadID, u32 nPlaneID, SensorInitHandle pfnSensorInitHandle, void *pPrivateData);
extern s32 DrvSensorRelease(u32 nSNRPadID);
extern s32 DrvSensorEarlyInitSync(u32 nSNRPadID);
extern s32 DrvRegisterSensorI2CSlaveID(u32 nCamID, u32 Slaveid);
extern s32 DrvRegisterPlaneI2CSlaveID(u32 nCamID, u32 nPlaneID, u32 Slaveid);
extern s32 DrvSensorHandleVer(u32 version_major, u32 version_minor);
extern s32 DrvSensorIFVer(u32 version_major, u32 version_minor);
extern s32 DrvSensorI2CVer(u32 version_major, u32 version_minor);

#define DrvUnregisterSensorDriverEx(nSNRPadID) DrvSensorRelease((nSNRPadID))

#define SENSOR_USLEEP(us) CamOsUsSleep(us)
#define SENSOR_MSLEEP(ms) CamOsMsSleep(ms)
#define SENSOR_UDELAY(us) CamOsUsDelay(us)
#define SENSOR_MDELAY(ms) CamOsMsDelay(ms)

#endif
