/* SPDX-License-Identifier: MIT */
/* Copyright (c) 2026 the thingino SigmaStar port contributors */
/*
 * SPI side of the Infinity6C sensor-driver interface. No driver here uses
 * SPI; the types exist so the sensor handle keeps its layout.
 */
#ifndef SENSOR_SPI_API_H
#define SENSOR_SPI_API_H

#include <linux/types.h>
#include "sensor_i2c_api.h"	/* snr_if_version */

/* Packed: the module expects the u32 at offset 6 and 12 bytes in all. */
typedef struct __attribute__((packed)) snr_spi_cfg {
	u32 fmt;
	u8 rsv_4;
	u8 rsv_5;
	u32 rsv_6;
	u16 rsv_10;
} snr_spi_cfg;

typedef struct snr_spi_bus {
	snr_if_version version;
	void *priv;
	u32 rsv_8;
	void *ops[4];
} snr_spi_bus;

#endif /* SENSOR_SPI_API_H */
