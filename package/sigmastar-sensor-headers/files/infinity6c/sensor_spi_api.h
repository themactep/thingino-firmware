/* SPDX-License-Identifier: MIT */
/*
 * sensor_spi_api.h - Infinity6C sensor SPI interface (clean-room).
 *
 * Our own declaration of the kernel sensor-framework SPI interface the
 * Infinity6C MI module exports: the app_spi_cfg setting struct (embedded in
 * the sensor handle as ms_cus_sensor.spi_cfg) and the spi_handle_t call
 * table reached through ms_cus_sensor.spi_bus.
 *
 * Reconstructed from the module ABI (the 1230 drop's mi.ko) and our own
 * drivers' usage. No text is copied or paraphrased from any SigmaStar SDK
 * header. Include after sensor_i2c_api.h: version_info is defined there.
 *
 * Copyright (c) 2026 the thingino SigmaStar port contributors.
 */
#ifndef ISP_SPI_API_H
#define ISP_SPI_API_H

/* spi call return codes */
#define SENSOR_SPI_SUCCESS (0)
#define SENSOR_SPI_FAIL (-1)
#define SENSOR_SPI_NOT_SUPPORT (-2)

/* version_info comes from sensor_i2c_api.h (included first) */

/* opaque module-side spi handle */
struct __spi_handle_t;

/* one register/value pair for batch register access */
typedef struct _SPI_ARRAY {
	u16 reg;
	u16 data;
} SPI_ARRAY;

/* register/data address-width format; values are the module's wire order */
typedef enum {
	SPI_FMT_A8D8,
	SPI_FMT_A16D8,
	SPI_FMT_A8D16,
	SPI_FMT_A16D16,
	SPI_FMT_END,
} ISP_SPI_FMT;

/* transfer mode */
typedef enum {
	SPI_SINPLEX,
	SPI_HALF_DUPLEX,
	SPI_DUPLEX,
} ISP_SPI_MODE;

/*
 * Per-sensor spi configuration. ABI layout: 12 bytes, packed (the u8 pair
 * sits between two 4-byte fields with no padding), Speed at +0x08. Embedded
 * in the sensor handle, so size and offsets are fixed.
 */
typedef struct _app_spi_cfg {
	ISP_SPI_FMT fmt;       /* +0x00 */
	u8 u8bis_per_word;     /* +0x04 */
	u8 u8Mode;             /* +0x05 */
	u32 Speed;             /* +0x06  Hz, 46.875K..72M */
	u16 RESERVED;          /* +0x0a */
} __attribute__((packed, aligned(1))) app_spi_cfg;

/*
 * The spi call table the module fills and hands the driver via
 * ms_cus_sensor.spi_bus. Member order is the ABI.
 */
typedef struct _spi_handle_t {
	version_info version;
	void *pdata;
	u32 nSensorID;

	int (*spi_open)(struct _spi_handle_t *handle, app_spi_cfg *cfg);
	int (*spi_close)(struct _spi_handle_t *handle);
	int (*spi_tx)(struct _spi_handle_t *handle, app_spi_cfg *cfg, u16 reg, u16 data);
	int (*spi_rx)(struct _spi_handle_t *handle, app_spi_cfg *cfg, u16 reg, volatile u16 *data);
} spi_handle_t;

/* spi mode flag bits */
#define SPI_CPHA 0x01
#define SPI_CPOL 0x02

#define SPI_MODE_0 (0 | 0)
#define SPI_MODE_1 (0 | SPI_CPHA)
#define SPI_MODE_2 (SPI_CPOL | 0)
#define SPI_MODE_3 (SPI_CPOL | SPI_CPHA)

#define SPI_CS_HIGH 0x04
#define SPI_LSB_FIRST 0x08
#define SPI_3WIRE 0x10
#define SPI_LOOP 0x20
#define SPI_NO_CS 0x40
#define SPI_READY 0x80
#define SPI_TX_DUAL 0x100
#define SPI_TX_QUAD 0x200
#define SPI_RX_DUAL 0x400
#define SPI_RX_QUAD 0x800

#endif
