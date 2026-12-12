/* SPDX-License-Identifier: MIT */
/* Copyright (c) 2026 the thingino SigmaStar port contributors */
/*
 * I2C side of the Infinity6C sensor-driver interface: the bus configuration
 * a driver fills in its handle, the register-array types, and the call table
 * the media module provides for talking to the sensor.
 */
#ifndef SENSOR_I2C_API_H
#define SENSOR_I2C_API_H

#include <linux/types.h>

/* Interface version as (major, minor); every call table starts with one. */
typedef struct snr_if_version {
	u16 major;
	u16 minor;
} snr_if_version;

/* One register write or read: 16-bit address, value in the low bits. */
typedef struct {
	u16 reg;
	u16 data;
} I2C_ARRAY;

/* A burst transfer starting at reg; the buffer belongs to the caller. */
typedef struct snr_i2c_burst {
	u16 reg;
	u16 rsv_2;
	void *data;
} snr_i2c_burst;

/* A mixed transfer entry; op selects read or write. */
typedef struct snr_i2c_rw {
	u32 op;
	u16 reg;
	u16 data;
} snr_i2c_rw;

/* Register and data widths on the wire. */
typedef enum snr_i2c_fmt {
	I2C_FMT_A16D8 = 1,	/* 16-bit register address, 8-bit data */
} snr_i2c_fmt;

typedef enum snr_i2c_mode {
	I2C_NORMAL_MODE = 1,
} snr_i2c_mode;

typedef struct snr_i2c_cfg {
	snr_i2c_mode mode;
	snr_i2c_fmt fmt;
	u32 speed;		/* bus clock in Hz */
	u16 address;		/* 7-bit slave address << 1 */
	u16 reserved;
} snr_i2c_cfg;

/* Filled by the media module; every call returns 0 on success. */
typedef struct snr_i2c_bus snr_i2c_bus;
struct snr_i2c_bus {
	snr_if_version version;
	void *priv;
	u32 rsv_8;
	int (*open)(snr_i2c_bus *bus, snr_i2c_cfg *cfg);
	int (*close)(snr_i2c_bus *bus);
	int (*i2c_tx)(snr_i2c_bus *bus, snr_i2c_cfg *cfg, u16 reg, u16 data);
	int (*i2c_rx)(snr_i2c_bus *bus, snr_i2c_cfg *cfg, u16 reg, volatile u16 *data);
	int (*i2c_array_tx)(snr_i2c_bus *bus, snr_i2c_cfg *cfg, I2C_ARRAY *regs, u32 count);
	int (*burst_tx)(snr_i2c_bus *bus, snr_i2c_cfg *cfg, snr_i2c_burst *xfer, u32 count);
	int (*burst_rx)(snr_i2c_bus *bus, snr_i2c_cfg *cfg, snr_i2c_burst *xfer, u32 count);
	int (*i2c_array_rx)(snr_i2c_bus *bus, snr_i2c_cfg *cfg, I2C_ARRAY *regs, u32 count);
	int (*rw_array)(snr_i2c_bus *bus, snr_i2c_cfg *cfg, snr_i2c_rw *xfer, u32 count);
};

#endif /* SENSOR_I2C_API_H */
