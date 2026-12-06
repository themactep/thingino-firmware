// SPDX-License-Identifier: MIT
// MS32006/MS32007 I2C PTZ motor + IR-cut controller (bus 2, addr 0x10).

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/ioctl.h>
#include <linux/i2c.h>
#include <linux/i2c-dev.h>

#define MS_DEF_BUS 2
#define MS_DEF_ADDR 0x10

#define REG_CTRL 0x00
#define REG_IRCUT 0x09
#define REG_ENABLE 0x0f
#define IRCUT_MASK 0xf3
#define IRCUT_A 0x04
#define IRCUT_B 0x08

static int i2c_fd = -1;
static int i2c_addr = MS_DEF_ADDR;

static int env_int(const char *name, int def)
{
	const char *s = getenv(name);
	char *end = NULL;
	long v;

	if (!s || !*s)
		return def;
	v = strtol(s, &end, 0);
	if (end == s || *end != '\0')
		return def;
	return (int)v;
}

static int open_bus(void)
{
	char path[32];
	int bus = env_int("MS3200X_BUS", MS_DEF_BUS);

	i2c_addr = env_int("MS3200X_ADDR", MS_DEF_ADDR);
	snprintf(path, sizeof(path), "/dev/i2c-%d", bus);
	i2c_fd = open(path, O_RDWR);
	if (i2c_fd < 0) {
		fprintf(stderr, "ms3200x: open %s: %s\n", path, strerror(errno));
		return -1;
	}
	return 0;
}

static int reg_read(unsigned char reg, unsigned char *val)
{
	struct i2c_msg msg[2] = {
		{ .addr = i2c_addr, .flags = 0, .len = 1, .buf = &reg },
		{ .addr = i2c_addr, .flags = I2C_M_RD, .len = 1, .buf = val },
	};
	struct i2c_rdwr_ioctl_data data = { .msgs = msg, .nmsgs = 2 };

	if (ioctl(i2c_fd, I2C_RDWR, &data) < 0) {
		fprintf(stderr, "ms3200x: read reg 0x%02x: %s\n",
			reg, strerror(errno));
		return -1;
	}
	return 0;
}

static int reg_write(unsigned char reg, unsigned char val)
{
	unsigned char buf[2] = { reg, val };
	struct i2c_msg msg = {
		.addr = i2c_addr, .flags = 0, .len = 2, .buf = buf,
	};
	struct i2c_rdwr_ioctl_data data = { .msgs = &msg, .nmsgs = 1 };

	if (ioctl(i2c_fd, I2C_RDWR, &data) < 0) {
		fprintf(stderr, "ms3200x: write reg 0x%02x: %s\n",
			reg, strerror(errno));
		return -1;
	}
	return 0;
}

static int ir_output_enable(void)
{
	unsigned char v;

	if (reg_read(REG_CTRL, &v))
		return -1;
	if (reg_write(REG_CTRL, v | 0x01))
		return -1;
	return reg_write(REG_ENABLE, 0x01);
}

static int ir_pulse(int bit)
{
	unsigned char v;
	int pulse_ms = env_int("MS3200X_PULSE_MS", 400);

	if (env_int("MS3200X_IRCUT_INVERT", 0)) {
		if (bit == IRCUT_A)
			bit = IRCUT_B;
		else
			bit = IRCUT_A;
	}

	if (ir_output_enable())
		return -1;
	if (reg_read(REG_IRCUT, &v))
		return -1;
	if (reg_write(REG_IRCUT, (v & IRCUT_MASK) | bit))
		return -1;

	usleep(pulse_ms * 1000);

	if (reg_read(REG_IRCUT, &v))
		return -1;
	return reg_write(REG_IRCUT, v & IRCUT_MASK);
}

static int cmd_ircut(const char *arg)
{
	unsigned char v;

	if (!strcmp(arg, "day") || !strcmp(arg, "on") || !strcmp(arg, "1")) {
		if (ir_pulse(IRCUT_A))
			return 1;
		printf("ms3200x: IR-cut filter set (day)\n");
		return 0;
	}
	if (!strcmp(arg, "night") || !strcmp(arg, "off") || !strcmp(arg, "0")) {
		if (ir_pulse(IRCUT_B))
			return 1;
		printf("ms3200x: IR-cut filter removed (night)\n");
		return 0;
	}
	if (!strcmp(arg, "status")) {
		if (reg_read(REG_IRCUT, &v))
			return 1;
		if (v & IRCUT_A)
			printf("day\n");
		else if (v & IRCUT_B)
			printf("night\n");
		else
			printf("idle\n");
		return 0;
	}
	fprintf(stderr, "Usage: ms3200x ircut day|night|status\n");
	return 2;
}

static int cmd_dump(void)
{
	int i;

	for (i = 0; i <= 0x0f; i++) {
		unsigned char v = 0;

		if (reg_read((unsigned char)i, &v))
			return 1;
		printf("reg 0x%02x: 0x%02x\n", i, v);
	}
	return 0;
}

static int parse_reg(const char *s)
{
	char *end = NULL;
	long v = strtol(s, &end, 0);

	if (end == s || *end != '\0' || v < 0 || v > 0xff) {
		fprintf(stderr, "ms3200x: bad register '%s'\n", s);
		return -1;
	}
	return (int)v;
}

int main(int argc, char **argv)
{
	const char *cmd;
	int ret = 0;

	if (argc < 2) {
		fprintf(stderr,
			"Usage: ms3200x ircut day|night|status\n"
			"       ms3200x dump\n"
			"       ms3200x read REG\n"
			"       ms3200x write REG VAL\n");
		return 2;
	}

	if (open_bus())
		return 1;

	cmd = argv[1];
	if (!strcmp(cmd, "ircut") && argc >= 3) {
		ret = cmd_ircut(argv[2]);
	} else if (!strcmp(cmd, "dump")) {
		ret = cmd_dump();
	} else if (!strcmp(cmd, "read") && argc >= 3) {
		int reg = parse_reg(argv[2]);
		unsigned char v = 0;

		ret = (reg < 0 || reg_read((unsigned char)reg, &v)) ? 1 : 0;
		if (!ret)
			printf("0x%02x\n", v);
	} else if (!strcmp(cmd, "write") && argc >= 4) {
		int reg = parse_reg(argv[2]);
		int val = parse_reg(argv[3]);

		ret = (reg < 0 || val < 0 ||
		       reg_write((unsigned char)reg, (unsigned char)val)) ? 1 : 0;
	} else {
		fprintf(stderr, "ms3200x: bad command\n");
		ret = 2;
	}

	close(i2c_fd);
	return ret;
}
