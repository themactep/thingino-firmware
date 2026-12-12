/* SPDX-License-Identifier: MIT */
/* Copyright (c) 2026 the thingino SigmaStar port contributors */
/*
 * Logging and delay helpers for sensor drivers, and the functions the
 * Infinity6C media module exports to them.
 */
#ifndef DRV_SENSOR_H
#define DRV_SENSOR_H

#include <linux/types.h>
#include "cam_os_wrapper.h"
#include "drv_ms_cus_sensor.h"

/* Debug output is compiled out; a driver may supply its own definition. */
#ifndef SENSOR_DMSG
#define SENSOR_DMSG(...)	do { } while (0)
#endif

/* Errors and delays go through the kernel's SigmaStar wrapper. */
#define SENSOR_EMSG(...)	CamOsPrintf(__VA_ARGS__)
#define SENSOR_USLEEP(us)	CamOsUsSleep(us)
#define SENSOR_MSLEEP(ms)	CamOsMsSleep(ms)
#define SENSOR_UDELAY(us)	CamOsUsDelay(us)

/* Exported by the media module. */
s32 DrvRegisterSensorDriverEx(u32 pad, SensorInitHandle init, void *priv);
s32 DrvRegisterPlaneDriverEx(u32 pad, u32 plane, SensorInitHandle init, void *priv);
s32 DrvRegisterSensorI2CSlaveID(u32 pad, u32 slave_id);
s32 DrvRegisterPlaneI2CSlaveID(u32 pad, u32 plane, u32 slave_id);
s32 DrvSensorHandleVer(u32 major, u32 minor);
s32 DrvSensorIFVer(u32 major, u32 minor);
s32 DrvSensorI2CVer(u32 major, u32 minor);
s32 DrvSensorRelease(u32 pad);
u64 intlog10(u32 value);

#endif /* DRV_SENSOR_H */
