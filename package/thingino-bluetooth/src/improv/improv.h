#ifndef IMPROV_H
#define IMPROV_H

#include <stddef.h>
#include <stdint.h>

#define IMPROV_SERVICE_UUID "00467768-6228-2272-4663-277478268000"

#define IMPROV_CAP_IDENTIFY 0x01
#define IMPROV_CAP_DEVICE_INFO 0x02

enum improv_state {
	IMPROV_STATE_STOPPED = 0x00,
	IMPROV_STATE_AWAITING_AUTHORIZATION = 0x01,
	IMPROV_STATE_AUTHORIZED = 0x02,
	IMPROV_STATE_PROVISIONING = 0x03,
	IMPROV_STATE_PROVISIONED = 0x04,
};

enum improv_error {
	IMPROV_ERROR_NONE = 0x00,
	IMPROV_ERROR_INVALID_RPC = 0x01,
	IMPROV_ERROR_UNKNOWN_RPC = 0x02,
	IMPROV_ERROR_UNABLE_TO_CONNECT = 0x03,
	IMPROV_ERROR_NOT_AUTHORIZED = 0x04,
	IMPROV_ERROR_UNKNOWN = 0xff,
};

enum improv_command {
	IMPROV_CMD_UNKNOWN = 0x00,
	IMPROV_CMD_WIFI_SETTINGS = 0x01,
	IMPROV_CMD_IDENTIFY = 0x02,
	IMPROV_CMD_GET_DEVICE_INFO = 0x03,
	IMPROV_CMD_GET_WIFI_NETWORKS = 0x04,
};

/* Thingino extensions. */
enum improv_thingino_command {
	IMPROV_CMD_SET_HOSTNAME = 0x10,
	IMPROV_CMD_SET_ROOT_PASSWORD = 0x11,
	IMPROV_CMD_SET_TIMEZONE = 0x12,
};

enum improv_parse_result {
	IMPROV_PARSE_OK = 0,
	IMPROV_PARSE_BAD_CHECKSUM,
	IMPROV_PARSE_MALFORMED,
};

struct improv_frame {
	uint8_t command;
	uint8_t data_len;
	const uint8_t *data;
};

enum improv_parse_result improv_parse(const uint8_t *buf, size_t len,
				      struct improv_frame *out);

size_t improv_build_response(uint8_t command, const char *const *strings,
			     size_t count, uint8_t *out, size_t out_len);

#endif
