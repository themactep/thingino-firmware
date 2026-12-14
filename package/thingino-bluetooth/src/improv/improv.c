/*
 * Improv Wi-Fi RPC framing: command, data length, data, LSB sum checksum.
 */

#include "improv.h"

#include <string.h>

enum improv_parse_result improv_parse(const uint8_t *buf, size_t len,
				      struct improv_frame *out)
{
	uint8_t sum = 0;
	size_t i;

	if (len < 3)
		return IMPROV_PARSE_MALFORMED;

	if (buf[1] != len - 3)
		return IMPROV_PARSE_MALFORMED;

	for (i = 0; i < len - 1; i++)
		sum += buf[i];

	if (sum != buf[len - 1])
		return IMPROV_PARSE_BAD_CHECKSUM;

	out->command = buf[0];
	out->data_len = buf[1];
	out->data = buf + 2;

	return IMPROV_PARSE_OK;
}

size_t improv_build_response(uint8_t command, const char *const *strings,
			     size_t count, uint8_t *out, size_t out_len)
{
	size_t pos = 2;
	size_t i;
	uint8_t sum = 0;

	for (i = 0; i < count; i++) {
		size_t len = strlen(strings[i]);

		if (len > 0xff || pos + 1 + len + 1 > out_len)
			return 0;

		out[pos++] = len;
		memcpy(out + pos, strings[i], len);
		pos += len;
	}

	if (pos - 2 > 0xff)
		return 0;

	out[0] = command;
	out[1] = pos - 2;

	for (i = 0; i < pos; i++)
		sum += out[i];

	out[pos++] = sum;

	return pos;
}
