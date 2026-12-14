/*
 * Thingino BLE provisioning: Improv Wi-Fi GATT server on the NimBLE C API.
 */

#define _GNU_SOURCE

#include <ctype.h>
#include <errno.h>
#include <pthread.h>
#include <semaphore.h>
#include <signal.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/types.h>
#include <sys/wait.h>

#include "nimble/nimble_port.h"
#include "host/ble_hs.h"
#include "host/ble_hs_adv.h"
#include "host/ble_hs_mbuf.h"
#include "host/ble_gap.h"
#include "host/ble_gatt.h"
#include "host/ble_uuid.h"
#include "host/util/util.h"
#include "os/os_mbuf.h"

#include "improv/improv.h"

/* Provided by thingino-nimble (atbm-wifi port), no public header. */
void nimble_port_atbmos_init(void (*host_task_fn)(void *));
int hif_ioctl_init(void);

#define DEVICE_NAME_MAX 80
#define HOSTNAME_MAX 64
#define RPC_FRAME_MAX 260
#define ADV_INTERVAL_MS 100

enum chr_id {
	CHR_STATE,
	CHR_ERROR,
	CHR_RPC_COMMAND,
	CHR_RPC_RESULT,
	CHR_CAPABILITIES,
};

static sem_t g_stop_sem;
static sem_t g_sync_sem;
static bool g_synced;

static volatile bool g_stopping;
static uint8_t g_state = IMPROV_STATE_AUTHORIZED;
static uint8_t g_error = IMPROV_ERROR_NONE;

static uint16_t g_conn_handle = BLE_HS_CONN_HANDLE_NONE;
static uint8_t g_own_addr_type;

static uint16_t g_state_val_handle;
static uint16_t g_error_val_handle;
static uint16_t g_rpc_result_val_handle;

static uint8_t g_rpc_result[RPC_FRAME_MAX];
static size_t g_rpc_result_len;

static char g_hostname[HOSTNAME_MAX] = "thingino";
static char g_ble_name[DEVICE_NAME_MAX] = "thingino-setup";
static char g_hardware_version[32] = "unknown";

static struct ble_npl_event g_adv_ev;

static ble_uuid128_t g_svc_uuid = BLE_UUID128_INIT(
	0x00, 0x80, 0x26, 0x78, 0x74, 0x27, 0x63, 0x46,
	0x72, 0x22, 0x28, 0x62, 0x68, 0x77, 0x46, 0x00);
static ble_uuid128_t g_state_uuid = BLE_UUID128_INIT(
	0x01, 0x80, 0x26, 0x78, 0x74, 0x27, 0x63, 0x46,
	0x72, 0x22, 0x28, 0x62, 0x68, 0x77, 0x46, 0x00);
static ble_uuid128_t g_error_uuid = BLE_UUID128_INIT(
	0x02, 0x80, 0x26, 0x78, 0x74, 0x27, 0x63, 0x46,
	0x72, 0x22, 0x28, 0x62, 0x68, 0x77, 0x46, 0x00);
static ble_uuid128_t g_rpc_command_uuid = BLE_UUID128_INIT(
	0x03, 0x80, 0x26, 0x78, 0x74, 0x27, 0x63, 0x46,
	0x72, 0x22, 0x28, 0x62, 0x68, 0x77, 0x46, 0x00);
static ble_uuid128_t g_rpc_result_uuid = BLE_UUID128_INIT(
	0x04, 0x80, 0x26, 0x78, 0x74, 0x27, 0x63, 0x46,
	0x72, 0x22, 0x28, 0x62, 0x68, 0x77, 0x46, 0x00);
static ble_uuid128_t g_capabilities_uuid = BLE_UUID128_INIT(
	0x05, 0x80, 0x26, 0x78, 0x74, 0x27, 0x63, 0x46,
	0x72, 0x22, 0x28, 0x62, 0x68, 0x77, 0x46, 0x00);

static uint8_t g_svc_data[] = {
	0x77, 0x46,			/* 16-bit service data UUID 0x4677, LE */
	IMPROV_STATE_AUTHORIZED,
	IMPROV_CAP_IDENTIFY | IMPROV_CAP_DEVICE_INFO,
	0, 0, 0, 0,			/* reserved */
};

static void logmsg(const char *fmt, ...)
{
	va_list ap;

	va_start(ap, fmt);
	vprintf(fmt, ap);
	va_end(ap);
	fflush(stdout);
}

static int run_command(char *const argv[])
{
	int status;
	pid_t pid;

	pid = fork();
	if (pid < 0)
		return -1;

	if (pid == 0) {
		execvp(argv[0], argv);
		_exit(127);
	}

	while (waitpid(pid, &status, 0) < 0) {
		if (errno != EINTR)
			return -1;
	}

	return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

static int read_env(const char *name, char *out, size_t out_len)
{
	char cmd[64];
	char line[256];
	char *value;
	FILE *fp;
	size_t len;

	snprintf(cmd, sizeof(cmd), "fw_printenv %s 2>/dev/null", name);
	fp = popen(cmd, "r");
	if (fp == NULL)
		return -1;

	value = NULL;
	if (fgets(line, sizeof(line), fp) != NULL) {
		line[strcspn(line, "\n")] = '\0';
		if (strncmp(line, "## ", 3) != 0) {
			value = strchr(line, '=');
			value = value != NULL ? value + 1 : line;
		}
	}
	pclose(fp);

	if (value == NULL || value[0] == '\0')
		return -1;

	len = strlen(value);
	if (len >= out_len)
		len = out_len - 1;
	memcpy(out, value, len);
	out[len] = '\0';

	return 0;
}

static void detect_hardware(void)
{
	FILE *fp;
	char line[256];
	size_t i;

	fp = fopen("/etc/os-release", "r");
	if (fp == NULL)
		return;

	while (fgets(line, sizeof(line), fp) != NULL) {
		if (strncmp(line, "SOC=", 4) != 0)
			continue;

		line[strcspn(line, "\r\n")] = '\0';
		strncpy(g_hardware_version, line + 4,
			sizeof(g_hardware_version) - 1);
		g_hardware_version[sizeof(g_hardware_version) - 1] = '\0';
		for (i = 0; g_hardware_version[i] != '\0'; i++)
			g_hardware_version[i] =
				toupper((unsigned char)g_hardware_version[i]);
		break;
	}
	fclose(fp);

	logmsg("[MAIN] Hardware: %s\n", g_hardware_version);
}

static void detect_hostname(void)
{
	char name[HOSTNAME_MAX] = "";

	if (read_env("hostname", name, sizeof(name)) == 0 ||
	    gethostname(name, sizeof(name)) == 0) {
		name[sizeof(name) - 1] = '\0';
		if (name[0] != '\0')
			snprintf(g_hostname, sizeof(g_hostname), "%s", name);
	}

	snprintf(g_ble_name, sizeof(g_ble_name), "%s-setup", g_hostname);
	logmsg("[MAIN] Hostname: %s, BLE name: %s\n", g_hostname, g_ble_name);
}

static bool is_provisioned(void)
{
	char ssid[256];

	return read_env("wlan_ssid", ssid, sizeof(ssid)) == 0;
}

static void notify(uint16_t value_handle, const void *data, uint16_t len)
{
	struct os_mbuf *om;
	int rc;

	if (g_conn_handle == BLE_HS_CONN_HANDLE_NONE || value_handle == 0)
		return;

	om = ble_hs_mbuf_from_flat(data, len);
	if (om == NULL) {
		logmsg("[BLE] Out of mbufs for notification\n");
		return;
	}

	rc = ble_gattc_notify_custom(g_conn_handle, value_handle, om);
	if (rc != 0)
		logmsg("[BLE] Notification failed: %d\n", rc);
}

static void adv_restart_async(void);

static int gap_event_cb(struct ble_gap_event *event, void *arg)
{
	(void)arg;

	switch (event->type) {
	case BLE_GAP_EVENT_CONNECT:
		if (event->connect.status == 0) {
			g_conn_handle = event->connect.conn_handle;
			logmsg("[BLE] Client connected, handle=%u\n",
			       (unsigned)g_conn_handle);
			adv_restart_async();
		} else {
			logmsg("[BLE] Connection failed: %d\n",
			       event->connect.status);
			adv_restart_async();
		}
		break;

	case BLE_GAP_EVENT_DISCONNECT:
		logmsg("[BLE] Client disconnected, reason=0x%02x\n",
		       event->disconnect.reason);
		g_conn_handle = BLE_HS_CONN_HANDLE_NONE;
		adv_restart_async();
		break;

	case BLE_GAP_EVENT_ADV_COMPLETE:
		adv_restart_async();
		break;

	case BLE_GAP_EVENT_SUBSCRIBE:
		logmsg("[BLE] Subscribe, handle=%u notify=%u\n",
		       (unsigned)event->subscribe.attr_handle,
		       (unsigned)event->subscribe.cur_notify);
		break;

	default:
		break;
	}

	return 0;
}

static void adv_event_cb(struct ble_npl_event *ev);

static void adv_restart_async(void)
{
	if (g_stopping)
		return;
	ble_npl_eventq_put(nimble_port_get_dflt_eventq(), &g_adv_ev);
}

static void adv_start(void)
{
	struct ble_hs_adv_fields fields;
	struct ble_hs_adv_fields rsp;
	struct ble_gap_adv_params params;
	size_t name_len;
	int rc;

	memset(&fields, 0, sizeof(fields));
	fields.flags = BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP;
	fields.uuids128 = &g_svc_uuid;
	fields.num_uuids128 = 1;
	fields.uuids128_is_complete = 1;
	fields.svc_data_uuid16 = g_svc_data;
	fields.svc_data_uuid16_len = sizeof(g_svc_data);

	rc = ble_gap_adv_set_fields(&fields);
	if (rc != 0) {
		logmsg("[BLE] Failed to set advertising data: %d\n", rc);
		return;
	}

	name_len = strlen(g_ble_name);
	if (name_len > 29) {
		name_len = 29;
	}

	memset(&rsp, 0, sizeof(rsp));
	rsp.name = (uint8_t *)g_ble_name;
	rsp.name_len = name_len;
	rsp.name_is_complete = name_len == strlen(g_ble_name);

	rc = ble_gap_adv_rsp_set_fields(&rsp);
	if (rc != 0)
		logmsg("[BLE] Failed to set scan response: %d\n", rc);

	if (ble_gap_adv_active())
		return;

	memset(&params, 0, sizeof(params));
	params.conn_mode = BLE_GAP_CONN_MODE_UND;
	params.disc_mode = BLE_GAP_DISC_MODE_GEN;
	params.itvl_min = (ADV_INTERVAL_MS * 1000) / 625;
	params.itvl_max = params.itvl_min;

	rc = ble_gap_adv_start(g_own_addr_type, NULL, BLE_HS_FOREVER, &params,
			       gap_event_cb, NULL);
	if (rc != 0)
		logmsg("[BLE] Failed to start advertising: %d\n", rc);
	else
		logmsg("[BLE] Advertising as '%s'\n", g_ble_name);
}

static void adv_event_cb(struct ble_npl_event *ev)
{
	(void)ev;
	if (!g_stopping)
		adv_start();
}

static void set_state(uint8_t state)
{
	if (g_state == state)
		return;

	g_state = state;
	g_svc_data[2] = state;
	logmsg("[IMPROV] State: 0x%02x\n", state);

	notify(g_state_val_handle, &g_state, 1);
	adv_restart_async();
}

static void set_error(uint8_t error)
{
	if (g_error == error)
		return;

	g_error = error;
	logmsg("[IMPROV] Error: 0x%02x\n", error);
	notify(g_error_val_handle, &g_error, 1);
}

static void send_rpc_result(uint8_t command, const char *const *strings,
			    size_t count)
{
	g_rpc_result_len = improv_build_response(command, strings, count,
						 g_rpc_result,
						 sizeof(g_rpc_result));
	if (g_rpc_result_len == 0) {
		logmsg("[IMPROV] Failed to build response for 0x%02x\n", command);
		return;
	}

	logmsg("[IMPROV] Result for 0x%02x: %zu bytes\n", command,
	       g_rpc_result_len);
	notify(g_rpc_result_val_handle, g_rpc_result, g_rpc_result_len);
}

static void *reboot_thread(void *arg)
{
	int i;

	(void)arg;
	for (i = 10; i > 0; i--) {
		logmsg("[WIFI] Rebooting in %d seconds...\n", i);
		sleep(1);
	}

	logmsg("[WIFI] Rebooting now\n");
	sync();
	run_command((char *const[]){ "reboot", NULL });

	return NULL;
}

static void *chime_thread(void *arg)
{
	(void)arg;
	run_command((char *const[]){
		"play", "/usr/share/sounds/chime_1.opus", NULL
	});
	return NULL;
}

static void spawn_thread(void *(*fn)(void *))
{
	pthread_t tid;

	if (pthread_create(&tid, NULL, fn, NULL) == 0)
		pthread_detach(tid);
}

static void provision_wifi(const char *ssid, const char *password)
{
	char url[HOSTNAME_MAX + 16];
	const char *strings[1];
	int rc;

	logmsg("[WIFI] Provisioning SSID '%s'\n", ssid);
	set_state(IMPROV_STATE_PROVISIONING);

	rc = run_command((char *const[]){
		"/usr/sbin/wlan", "configure", (char *)ssid,
		(char *)(password != NULL ? password : ""), NULL
	});
	if (rc != 0) {
		logmsg("[WIFI] wlan configure failed: %d\n", rc);
		set_error(IMPROV_ERROR_UNABLE_TO_CONNECT);
		set_state(IMPROV_STATE_AUTHORIZED);
		return;
	}

	run_command((char *const[]){ "fw_setenv", "wlan_ssid", (char *)ssid,
				      NULL });
	run_command((char *const[]){ "fw_setenv", "wlan_pass",
				      (char *)(password != NULL ? password : ""),
				      NULL });

	snprintf(url, sizeof(url), "http://%s.local", g_hostname);
	strings[0] = url;
	send_rpc_result(IMPROV_CMD_WIFI_SETTINGS, strings, 1);

	set_error(IMPROV_ERROR_NONE);
	set_state(IMPROV_STATE_PROVISIONED);

	spawn_thread(reboot_thread);
}

static bool parse_wifi_settings(const struct improv_frame *frame, char *ssid,
				size_t ssid_len, char *password,
				size_t password_len)
{
	uint8_t ssid_size;
	uint8_t pass_size;

	if (frame->data_len < 2)
		return false;

	ssid_size = frame->data[0];
	if (1 + ssid_size + 1 > frame->data_len || ssid_size >= ssid_len)
		return false;

	pass_size = frame->data[1 + ssid_size];
	if (2 + ssid_size + pass_size > frame->data_len ||
	    pass_size >= password_len)
		return false;

	memcpy(ssid, frame->data + 1, ssid_size);
	ssid[ssid_size] = '\0';
	memcpy(password, frame->data + 2 + ssid_size, pass_size);
	password[pass_size] = '\0';

	return true;
}

static bool frame_string(const struct improv_frame *frame, char *out,
			 size_t out_len)
{
	uint8_t len;

	if (frame->data_len < 1)
		return false;

	len = frame->data[0];
	if (1 + len > frame->data_len || len >= out_len)
		return false;

	memcpy(out, frame->data + 1, len);
	out[len] = '\0';

	return true;
}

static bool valid_hostname(const char *name)
{
	size_t i;
	size_t len = strlen(name);

	if (len == 0 || len > 253)
		return false;

	for (i = 0; i < len; i++) {
		char c = name[i];

		if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
		    (c >= '0' && c <= '9') || c == '-' || c == '.')
			continue;
		return false;
	}

	return true;
}

static void handle_set_hostname(const char *hostname)
{
	const char *result = "OK";
	FILE *fp;

	if (!valid_hostname(hostname)) {
		set_error(IMPROV_ERROR_INVALID_RPC);
		send_rpc_result(IMPROV_CMD_SET_HOSTNAME,
				(const char *const[]){ "ERROR" }, 1);
		return;
	}

	fp = fopen("/etc/hostname", "w");
	if (fp == NULL) {
		result = "ERROR";
	} else {
		fprintf(fp, "%s\n", hostname);
		fclose(fp);
	}

	if (run_command((char *const[]){ "fw_setenv", "hostname",
					 (char *)hostname, NULL }) != 0)
		result = "ERROR";

	run_command((char *const[]){ "hostname", (char *)hostname, NULL });

	/* Keep the advertised name in step without restarting the service. */
	snprintf(g_hostname, sizeof(g_hostname), "%s", hostname);
	snprintf(g_ble_name, sizeof(g_ble_name), "%s-setup", g_hostname);
	adv_restart_async();

	send_rpc_result(IMPROV_CMD_SET_HOSTNAME,
			(const char *const[]){ result }, 1);
}

static void handle_set_root_password(const char *password)
{
	const char *result = "ERROR";
	FILE *fp;
	int rc;

	if (password[0] == '\0' || strchr(password, '\n') != NULL ||
	    strchr(password, '\r') != NULL) {
		set_error(IMPROV_ERROR_INVALID_RPC);
		send_rpc_result(IMPROV_CMD_SET_ROOT_PASSWORD,
				(const char *const[]){ "ERROR" }, 1);
		return;
	}

	fp = popen("chpasswd -c sha512", "w");
	if (fp != NULL) {
		fprintf(fp, "root:%s\n", password);
		rc = pclose(fp);
		if (rc == 0)
			result = "OK";
	}

	send_rpc_result(IMPROV_CMD_SET_ROOT_PASSWORD,
			(const char *const[]){ result }, 1);
}

static void handle_set_timezone(const char *timezone)
{
	const char *result = "ERROR";
	FILE *fp;

	if (timezone[0] == '\0') {
		set_error(IMPROV_ERROR_INVALID_RPC);
		send_rpc_result(IMPROV_CMD_SET_TIMEZONE,
				(const char *const[]){ "ERROR" }, 1);
		return;
	}

	fp = fopen("/etc/timezone", "w");
	if (fp != NULL) {
		fprintf(fp, "%s\n", timezone);
		fclose(fp);
		result = "OK";
	}

	send_rpc_result(IMPROV_CMD_SET_TIMEZONE,
			(const char *const[]){ result }, 1);
}

static void handle_rpc(const uint8_t *data, size_t len)
{
	struct improv_frame frame;
	char first[64];
	char second[128];

	switch (improv_parse(data, len, &frame)) {
	case IMPROV_PARSE_BAD_CHECKSUM:
		logmsg("[IMPROV] Bad checksum\n");
		set_error(IMPROV_ERROR_INVALID_RPC);
		return;
	case IMPROV_PARSE_MALFORMED:
		logmsg("[IMPROV] Malformed RPC frame\n");
		set_error(IMPROV_ERROR_INVALID_RPC);
		return;
	case IMPROV_PARSE_OK:
		break;
	}

	logmsg("[IMPROV] Command 0x%02x (%u bytes)\n", frame.command,
	       frame.data_len);

	switch (frame.command) {
	case IMPROV_CMD_WIFI_SETTINGS:
		if (!parse_wifi_settings(&frame, first, sizeof(first), second,
					 sizeof(second))) {
			set_error(IMPROV_ERROR_INVALID_RPC);
			return;
		}
		if (g_state != IMPROV_STATE_AUTHORIZED) {
			set_error(IMPROV_ERROR_NOT_AUTHORIZED);
			return;
		}
		provision_wifi(first, second);
		return;

	case IMPROV_CMD_IDENTIFY:
		spawn_thread(chime_thread);
		send_rpc_result(IMPROV_CMD_IDENTIFY, NULL, 0);
		return;

	case IMPROV_CMD_GET_DEVICE_INFO:
		send_rpc_result(IMPROV_CMD_GET_DEVICE_INFO,
				(const char *const[]){ "Thingino", "1.0.0",
						       g_hardware_version,
						       g_hostname },
				4);
		return;

	case IMPROV_CMD_SET_HOSTNAME:
		if (!frame_string(&frame, first, sizeof(first))) {
			set_error(IMPROV_ERROR_INVALID_RPC);
			return;
		}
		handle_set_hostname(first);
		return;

	case IMPROV_CMD_SET_ROOT_PASSWORD:
		if (!frame_string(&frame, second, sizeof(second))) {
			set_error(IMPROV_ERROR_INVALID_RPC);
			return;
		}
		handle_set_root_password(second);
		return;

	case IMPROV_CMD_SET_TIMEZONE:
		if (!frame_string(&frame, first, sizeof(first))) {
			set_error(IMPROV_ERROR_INVALID_RPC);
			return;
		}
		handle_set_timezone(first);
		return;

	default:
		logmsg("[IMPROV] Unknown command 0x%02x\n", frame.command);
		set_error(IMPROV_ERROR_UNKNOWN_RPC);
		return;
	}
}

static int gatt_access(uint16_t conn_handle, uint16_t attr_handle,
		       struct ble_gatt_access_ctxt *ctxt, void *arg)
{
	enum chr_id id = (enum chr_id)(uintptr_t)arg;
	uint8_t rpc_frame[RPC_FRAME_MAX];
	uint16_t len;
	int rc;

	(void)conn_handle;
	(void)attr_handle;

	if (ctxt->op == BLE_GATT_ACCESS_OP_WRITE_CHR) {
		if (id != CHR_RPC_COMMAND)
			return BLE_ATT_ERR_WRITE_NOT_PERMITTED;

		len = OS_MBUF_PKTLEN(ctxt->om);
		if (len > sizeof(rpc_frame))
			return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;

		os_mbuf_copydata(ctxt->om, 0, len, rpc_frame);
		handle_rpc(rpc_frame, len);
		return 0;
	}

	if (ctxt->op != BLE_GATT_ACCESS_OP_READ_CHR)
		return BLE_ATT_ERR_UNLIKELY;

	switch (id) {
	case CHR_STATE:
		rc = os_mbuf_append(ctxt->om, &g_state, 1);
		break;
	case CHR_ERROR:
		rc = os_mbuf_append(ctxt->om, &g_error, 1);
		break;
	case CHR_RPC_RESULT:
		rc = os_mbuf_append(ctxt->om, g_rpc_result, g_rpc_result_len);
		break;
	case CHR_CAPABILITIES: {
		uint8_t caps = IMPROV_CAP_IDENTIFY | IMPROV_CAP_DEVICE_INFO;

		rc = os_mbuf_append(ctxt->om, &caps, 1);
		break;
	}
	default:
		return BLE_ATT_ERR_READ_NOT_PERMITTED;
	}

	return rc == 0 ? 0 : BLE_ATT_ERR_INSUFFICIENT_RES;
}

static const struct ble_gatt_chr_def g_improv_chrs[] = {
	{
		.uuid = (const ble_uuid_t *)&g_state_uuid,
		.access_cb = gatt_access,
		.arg = (void *)CHR_STATE,
		.flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_NOTIFY,
		.val_handle = &g_state_val_handle,
	},
	{
		.uuid = (const ble_uuid_t *)&g_error_uuid,
		.access_cb = gatt_access,
		.arg = (void *)CHR_ERROR,
		.flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_NOTIFY,
		.val_handle = &g_error_val_handle,
	},
	{
		.uuid = (const ble_uuid_t *)&g_rpc_command_uuid,
		.access_cb = gatt_access,
		.arg = (void *)CHR_RPC_COMMAND,
		.flags = BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_WRITE_NO_RSP,
	},
	{
		.uuid = (const ble_uuid_t *)&g_rpc_result_uuid,
		.access_cb = gatt_access,
		.arg = (void *)CHR_RPC_RESULT,
		.flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_NOTIFY,
		.val_handle = &g_rpc_result_val_handle,
	},
	{
		.uuid = (const ble_uuid_t *)&g_capabilities_uuid,
		.access_cb = gatt_access,
		.arg = (void *)CHR_CAPABILITIES,
		.flags = BLE_GATT_CHR_F_READ,
	},
	{
		.uuid = NULL,
	},
};

static const struct ble_gatt_svc_def g_improv_svcs[] = {
	{
		.type = BLE_GATT_SVC_TYPE_PRIMARY,
		.uuid = (const ble_uuid_t *)&g_svc_uuid,
		.characteristics = g_improv_chrs,
	},
	{
		.uuid = NULL,
	},
};

static void host_task(void *arg)
{
	(void)arg;
	logmsg("[BLE] Host task started\n");
	nimble_port_run();
	logmsg("[BLE] Host task stopped\n");
}

static void sync_cb(void)
{
	uint8_t addr_type;
	int rc;

	rc = ble_hs_util_ensure_addr(0);
	if (rc == 0)
		rc = ble_hs_id_infer_auto(0, &addr_type);
	if (rc != 0) {
		logmsg("[BLE] Failed to set up address: %d\n", rc);
	} else {
		g_own_addr_type = addr_type;
		g_synced = true;
	}

	sem_post(&g_sync_sem);
}

static void reset_cb(int reason)
{
	logmsg("[BLE] Host reset: %d\n", reason);
	g_synced = false;
}

static bool wait_for_sync(unsigned timeout_s)
{
	struct timespec ts;

	clock_gettime(CLOCK_REALTIME, &ts);
	ts.tv_sec += timeout_s;

	for (;;) {
		if (sem_timedwait(&g_sync_sem, &ts) == 0)
			return g_synced;
		if (errno == EINTR)
			continue;	/* SIGIO from the BLE transport */
		if (errno == ETIMEDOUT)
			return false;
		return false;
	}
}

static void stop_handler(int sig)
{
	(void)sig;
	sem_post(&g_stop_sem);
}

int main(int argc, char *argv[])
{
	bool force = false;
	struct sigaction sa;
	int rc;
	int i;

	setvbuf(stdout, NULL, _IOLBF, 0);

	for (i = 1; i < argc; i++) {
		if (strcmp(argv[i], "-f") == 0)
			force = true;
	}

	if (!force && is_provisioned()) {
		logmsg("[MAIN] Device already provisioned, exiting\n");
		return 0;
	}

	detect_hardware();
	detect_hostname();

	logmsg("========================================\n");
	logmsg("===  IMPROV WIFI SERVICE (NimBLE)    ===\n");
	logmsg("========================================\n");

	sem_init(&g_stop_sem, 0, 0);
	sem_init(&g_sync_sem, 0, 0);

	ble_hs_cfg.sync_cb = sync_cb;
	ble_hs_cfg.reset_cb = reset_cb;

	nimble_port_init();
	ble_gatts_reset();
	ble_npl_event_init(&g_adv_ev, adv_event_cb, NULL);

	hif_ioctl_init();

	rc = ble_gatts_count_cfg(g_improv_svcs);
	if (rc != 0) {
		logmsg("[MAIN] Failed to count GATT services: %d\n", rc);
		return 1;
	}

	rc = ble_gatts_add_svcs(g_improv_svcs);
	if (rc != 0) {
		logmsg("[MAIN] Failed to register GATT services: %d\n", rc);
		return 1;
	}

	nimble_port_atbmos_init(host_task);
	ble_hs_sched_start();

	if (!wait_for_sync(10)) {
		logmsg("[MAIN] Timed out waiting for the BLE host\n");
		return 1;
	}

	logmsg("[MAIN] Handles: state=%u error=%u result=%u\n",
	       (unsigned)g_state_val_handle, (unsigned)g_error_val_handle,
	       (unsigned)g_rpc_result_val_handle);

	memset(&sa, 0, sizeof(sa));
	sa.sa_handler = stop_handler;
	sigaction(SIGINT, &sa, NULL);
	sigaction(SIGTERM, &sa, NULL);

	adv_restart_async();
	logmsg("[MAIN] Ready, waiting for Improv clients\n");

	for (;;) {
		if (sem_wait(&g_stop_sem) == 0)
			break;
		if (errno != EINTR)
			break;
	}

	logmsg("[MAIN] Stopping\n");
	g_stopping = true;
	ble_gap_adv_stop();

	sem_destroy(&g_stop_sem);
	sem_destroy(&g_sync_sem);

	return 0;
}
