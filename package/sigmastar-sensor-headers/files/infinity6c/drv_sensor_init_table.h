/* SPDX-License-Identifier: MIT */
/*
 * drv_sensor_init_table.h - register-table helper macros (clean-room).
 *
 * Convenience macros for writing a sensor's I2C init table as {reg, val} pairs
 * (an I2C_ARRAY from sensor_i2c_api.h). A 0xFFFF register encodes a delay.
 * Our own macros; no text copied from any SigmaStar SDK header.
 *
 * Copyright (c) 2026 the thingino SigmaStar port contributors.
 */
#ifndef DRV_SENSOR_INIT_TABLE_H
#define DRV_SENSOR_INIT_TABLE_H

#define SENSOR_INIT_DRV_MODE

#define I2C_1A1B_W(reg, val) \
	{                    \
		(reg), (val) \
	}
#define CMDQ_DELAY_MS(ms)  \
	{                  \
		(0xFFFF), (ms) \
	}
#define I2CM_1A1D_W(slave_addr, reg, val) \
	{                                 \
		(reg), (val)              \
	}
#define I2CM_1A1D_W_BURST2(slave_addr, reg, d0, d1) \
	{ (reg), (d0) },                            \
	{                                           \
		(reg) + 1, (d1)                     \
	}
#define I2CM_1A1D_W_BURST3(slave_addr, reg, d0, d1, d2) \
	{ (reg), (d0) },                                \
		{ (reg) + 1, (d1) },                    \
	{                                               \
		(reg) + 2, (d2)                         \
	}
#define I2CM_1A1D_W_BURST4(slave_addr, reg, d0, d1, d2, d3) \
	{ (reg), (d0) },                                    \
		{ (reg) + 1, (d1) },                        \
		{ (reg) + 2, (d2) },                        \
	{                                                   \
		(reg) + 3, (d3)                             \
	}

#endif
