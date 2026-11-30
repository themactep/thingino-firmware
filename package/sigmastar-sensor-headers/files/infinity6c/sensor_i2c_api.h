/* SPDX-License-Identifier: MIT */
/*
 * sensor_i2c_api.h - Infinity6C sensor I2C interface (clean-room).
 *
 * Our own declaration of the kernel sensor-framework I2C interface the
 * Infinity6C MI module (mi.ko / mi_sensor.ko) exports to a sensor driver:
 * the app_i2c_cfg setting struct, the register-array data types, and the
 * i2c_handle_t call table a driver reaches through handle->i2c_bus->...().
 *
 * Reconstructed from the module ABI (the 1230 drop's mi.ko, validated
 * struct by struct) and from our own sensor drivers' usage. No text is
 * copied or paraphrased from any SigmaStar SDK header. The type names,
 * field names, enum values and call-table member order are the interface
 * contract required for binary interoperation with the module.
 *
 * Copyright (c) 2026 the thingino SigmaStar port contributors.
 */
#ifndef ISP_I2C_API_H
#define ISP_I2C_API_H

/* i2c call return codes */
#define SENSOR_I2C_SUCCESS (0)
#define SENSOR_I2C_FAIL (-1)
#define SENSOR_I2C_NOT_SUPPORT (-2)

/* 4-byte interface version word shared by the i2c and spi handles */
typedef struct _version_info {
	u16 major;
	u16 minor;
} __attribute__((packed, aligned(1))) version_info;

/* opaque module-side i2c handle */
struct __i2c_handle_t;

/* one register/value pair for batch register access */
typedef struct _I2C_ARRAY {
	u16 reg;
	u16 data;
} I2C_ARRAY;

/* one register plus a caller buffer, for burst access */
typedef struct _I2C_ARRAY_BURST {
	u16 reg;
	void *data;
} I2C_ARRAY_BURST;

/* access direction for the composite batch call */
typedef enum {
	I2C_RW_R,
	I2C_RW_W,
} I2C_RW;

/* one entry of a composite (mixed read/write) batch */
typedef struct _I2C_CPX_ARRAY {
	I2C_RW rw;
	u16 reg;
	u16 data;
} __attribute__((packed, aligned(1))) I2C_CPX_ARRAY;

/* register/data address-width format; values are the module's wire order */
typedef enum {
	I2C_FMT_A8D8,
	I2C_FMT_A16D8,
	I2C_FMT_A8D16,
	I2C_FMT_A16D16,
	I2C_FMT_END,
} ISP_I2C_FMT;

/* bus mode; sensor drivers use I2C_NORMAL_MODE */
typedef enum {
	I2C_LEGACY_MODE,
	I2C_NORMAL_MODE,
} ISP_I2C_MODE;

/*
 * Per-sensor i2c configuration. Laid out to the module ABI: 16 bytes,
 * packed, with address at +0x0c. This struct is embedded in the sensor
 * handle (ms_cus_sensor.i2c_cfg), so its size and field offsets are fixed.
 */
typedef struct _app_i2c_cfg {
	ISP_I2C_MODE mode;   /* +0x00 */
	ISP_I2C_FMT fmt;     /* +0x04 */
	u32 speed;           /* +0x08  Hz */
	u16 address;         /* +0x0c  7-bit slave address in bits[7:1] */
	u16 reserved;        /* +0x0e */
} __attribute__((packed, aligned(1))) app_i2c_cfg;

/*
 * The i2c call table the module fills and hands the driver via
 * ms_cus_sensor.i2c_bus. Member order is the ABI: a driver calls the
 * slots by position (e.g. i2c_array_tx), so the order is fixed.
 */
typedef struct _i2c_handle_t {
	version_info version;
	void *pdata;
	u32 nSensorID;

	int (*i2c_open)(struct _i2c_handle_t *handle, app_i2c_cfg *cfg);
	int (*i2c_close)(struct _i2c_handle_t *handle);
	int (*i2c_tx)(struct _i2c_handle_t *handle, app_i2c_cfg *cfg, u16 reg, u16 data);
	int (*i2c_rx)(struct _i2c_handle_t *handle, app_i2c_cfg *cfg, u16 reg, volatile u16 *data);
	int (*i2c_array_tx)(struct _i2c_handle_t *handle, app_i2c_cfg *cfg, I2C_ARRAY *pdata, u32 len);
	int (*i2c_burst_tx)(struct _i2c_handle_t *handle, app_i2c_cfg *cfg, I2C_ARRAY_BURST *pdata, u32 len);
	int (*i2c_burst_rx)(struct _i2c_handle_t *handle, app_i2c_cfg *cfg, I2C_ARRAY_BURST *pdata, u32 len);
	int (*i2c_array_rx)(struct _i2c_handle_t *handle, app_i2c_cfg *cfg, I2C_ARRAY *pdata, u32 len);
	int (*i2c_array_rw)(struct _i2c_handle_t *handle, app_i2c_cfg *cfg, I2C_CPX_ARRAY *pdata, u32 len);
} i2c_handle_t;

#endif
