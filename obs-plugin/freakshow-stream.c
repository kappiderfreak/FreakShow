/* SPDX-License-Identifier: GPL-2.0-or-later */
#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <obs.h>
#include <graphics/vec4.h>
#include <turbojpeg.h>
#include "vendor/obs-websocket-api.h"
#include "freakshow-stream.h"
#include "freakshow-connection.h"

#define FS_LOG "[FreakShow OBS] "
#define FS_SLOTS 4
#define FS_CLIENTS 8
#define FS_MAX_REQUEST_HEAD 8192
#define FS_HANDSHAKE_MS 3000
#define FS_SEND_TIMEOUT_MS 1500
#define FS_PACKET_DEADLINE_MS 10000
#define FS_SEND_CHUNK 65536
#define FS_IDLE_WAIT_MS 250
#define FS_STALE_FRAME_NS 500000000ULL
#define FS_UUID_LENGTH 36
#define FS_TOKEN_LENGTH 64
#define FS_PROTOCOL 2
#define FS_VERSION "2.1.0"

/* The OBS Windows distribution provides zlib.dll. */
extern int compress2(unsigned char *, unsigned long *, const unsigned char *, unsigned long, int);

/* ---------------------------------------------------------------- packets */

struct fs_packet {
	volatile LONG refs;
	unsigned long long id;
	size_t size;
	unsigned char data[];
};

static struct fs_packet *packet_new(size_t size)
{
	struct fs_packet *packet = malloc(sizeof *packet + size);
	if (!packet)
		return NULL;
	packet->refs = 1;
	packet->id = 0;
	packet->size = size;
	return packet;
}

static void packet_release(struct fs_packet *packet)
{
	if (packet && InterlockedDecrement(&packet->refs) == 0)
		free(packet);
}

static void put_le16(unsigned char *out, unsigned int value)
{
	out[0] = (unsigned char)value;
	out[1] = (unsigned char)(value >> 8);
}

static void put_le32(unsigned char *out, unsigned long value)
{
	for (int i = 0; i < 4; ++i)
		out[i] = (unsigned char)(value >> (8 * i));
}

static void put_le64(unsigned char *out, unsigned long long value)
{
	for (int i = 0; i < 8; ++i)
		out[i] = (unsigned char)(value >> (8 * i));
}

/* ---------------------------------------------------------------- encoder */

struct fs_encoder {
	tjhandle tj;
	unsigned char lut[256][256];
	unsigned char *rgba;
	size_t rgba_cap;
	unsigned char *alpha;
	size_t alpha_cap;
	unsigned char *zbuf;
	size_t zbuf_cap;
	unsigned char *jpeg;
	size_t jpeg_cap;
	unsigned int width, height;
	bool opaque;
	bool alpha_cache_valid;
	unsigned long alpha_cache_size;
};

static void prepare_straight_srgb(unsigned char lut[256][256])
{
	/* OBS composites in linear light but GS_RGBA readback contains sRGB-
	 * encoded premultiplied colors. Undo alpha in linear light, then encode
	 * sRGB. A lookup avoids pow() in the per-frame pixel loop. */
	double linear[256];
	for (unsigned int color = 0; color < 256; ++color) {
		const double encoded = color / 255.0;
		linear[color] = encoded <= 0.04045 ? encoded / 12.92 : pow((encoded + 0.055) / 1.055, 2.4);
		lut[255][color] = (unsigned char)color;
		lut[0][color] = 0;
	}
	for (unsigned int alpha = 1; alpha < 255; ++alpha) {
		for (unsigned int color = 0; color < 256; ++color) {
			const double value = linear[color] * 255.0 / alpha;
			const double encoded = value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1.0 / 2.4) - 0.055;
			lut[alpha][color] = encoded >= 1.0 ? 255 : (unsigned char)(encoded * 255.0 + 0.5);
		}
	}
}

static void fs_encoder_destroy(struct fs_encoder *enc)
{
	if (!enc)
		return;
	if (enc->tj)
		tj3Destroy(enc->tj);
	tj3Free(enc->jpeg);
	free(enc->rgba);
	free(enc->alpha);
	free(enc->zbuf);
	free(enc);
}

static struct fs_encoder *fs_encoder_create(void)
{
	struct fs_encoder *enc = calloc(1, sizeof *enc);
	if (!enc)
		return NULL;
	enc->tj = tj3Init(TJINIT_COMPRESS);
	if (!enc->tj || tj3Set(enc->tj, TJPARAM_SUBSAMP, TJSAMP_444) != 0 ||
	    tj3Set(enc->tj, TJPARAM_COLORSPACE, TJCS_RGB) != 0 || tj3Set(enc->tj, TJPARAM_NOREALLOC, 1) != 0 ||
	    tj3Set(enc->tj, TJPARAM_QUALITY, 90) != 0) {
		fs_encoder_destroy(enc);
		return NULL;
	}
	prepare_straight_srgb(enc->lut);
	return enc;
}

static bool fs_encoder_reserve(struct fs_encoder *enc, unsigned int width, unsigned int height)
{
	const size_t pixels = (size_t)width * height;
	if (pixels * 4 > enc->rgba_cap) {
		enc->alpha_cache_valid = false;
		enc->width = enc->height = 0;
		free(enc->rgba);
		enc->rgba_cap = 0;
		enc->rgba = malloc(pixels * 4);
		if (!enc->rgba)
			return false;
		enc->rgba_cap = pixels * 4;
	}
	if (pixels > enc->alpha_cap) {
		enc->alpha_cache_valid = false;
		enc->width = enc->height = 0;
		free(enc->alpha);
		enc->alpha_cap = 0;
		enc->alpha = malloc(pixels);
		if (!enc->alpha)
			return false;
		enc->alpha_cap = pixels;
	}
	const size_t zbuf_need = pixels + pixels / 1000 + 1024;
	if (zbuf_need > enc->zbuf_cap) {
		enc->alpha_cache_valid = false;
		enc->width = enc->height = 0;
		free(enc->zbuf);
		enc->zbuf_cap = 0;
		enc->zbuf = malloc(zbuf_need);
		if (!enc->zbuf)
			return false;
		enc->zbuf_cap = zbuf_need;
	}
	const size_t jpeg_need = tj3JPEGBufSize((int)width, (int)height, TJSAMP_444);
	if (!jpeg_need)
		return false;
	if (jpeg_need > enc->jpeg_cap) {
		enc->alpha_cache_valid = false;
		enc->width = enc->height = 0;
		tj3Free(enc->jpeg);
		enc->jpeg_cap = 0;
		enc->jpeg = tj3Alloc(jpeg_need);
		if (!enc->jpeg)
			return false;
		enc->jpeg_cap = jpeg_need;
	}
	return true;
}

/* Reads premultiplied sRGB RGBA, writes straight RGB (alpha forced to 255) and a
 * separate alpha plane. The source may be reused as soon as this returns. */
static bool fs_encoder_convert(struct fs_encoder *enc, const unsigned char *src, unsigned int width, unsigned int height)
{
	if (!width || !height || width > FS_STREAM_MAX_WIDTH || height > FS_STREAM_MAX_HEIGHT ||
	    (size_t)width * height > FS_STREAM_MAX_PIXELS || !fs_encoder_reserve(enc, width, height))
		return false;
	const size_t pixels = (size_t)width * height;
	unsigned char *out = enc->rgba;
	unsigned char *alpha = enc->alpha;
	unsigned char all_alpha = 0xFF;
	const bool comparable = enc->width == width && enc->height == height;
	unsigned int alpha_delta = 0;
	for (size_t i = 0; i < pixels; ++i, src += 4, out += 4) {
		const unsigned char a = src[3];
		if (comparable)
			alpha_delta |= alpha[i] ^ a;
		if (a == 255) {
			memcpy(out, src, 4);
		} else if (a == 0) {
			out[0] = out[1] = out[2] = 0;
			out[3] = 255;
		} else {
			const unsigned char *row = enc->lut[a];
			out[0] = row[src[0]];
			out[1] = row[src[1]];
			out[2] = row[src[2]];
			out[3] = 255;
		}
		alpha[i] = a;
		all_alpha &= a;
	}
	/* Invalidate at conversion, before JPEG can fail, so the next frame never
	 * reuses compressed alpha belonging to an older mask. */
	if (!comparable || alpha_delta)
		enc->alpha_cache_valid = false;
	enc->width = width;
	enc->height = height;
	enc->opaque = all_alpha == 0xFF;
	return true;
}

static struct fs_packet *fs_encoder_build(struct fs_encoder *enc, unsigned int quality, unsigned int fps,
					  unsigned int sequence, unsigned long long capture_ns,
					  unsigned long long epoch)
{
	const unsigned int width = enc->width, height = enc->height;
	const size_t pixels = (size_t)width * height;
	if (quality < 1 || quality > 100 || tj3Set(enc->tj, TJPARAM_QUALITY, (int)quality) != 0)
		return NULL;

	unsigned char *jpeg = enc->jpeg;
	size_t jpeg_size = enc->jpeg_cap;
	if (tj3Compress8(enc->tj, enc->rgba, (int)width, 0, (int)height, TJPF_RGBA, &jpeg, &jpeg_size) != 0 ||
	    jpeg != enc->jpeg || !jpeg_size || jpeg_size > FS_STREAM_MAX_JPEG)
		return NULL;

	unsigned long alpha_size = 0;
	if (!enc->opaque) {
		if (!enc->alpha_cache_valid) {
			alpha_size = (unsigned long)enc->zbuf_cap;
			if (compress2(enc->zbuf, &alpha_size, enc->alpha, (unsigned long)pixels, 1) != 0 || !alpha_size ||
			    alpha_size > FS_STREAM_MAX_ALPHA)
				return NULL;
			enc->alpha_cache_size = alpha_size;
			enc->alpha_cache_valid = true;
		}
		alpha_size = enc->alpha_cache_size;
	}

	struct fs_packet *packet = packet_new(FS_STREAM_HEADER_SIZE + jpeg_size + alpha_size);
	if (!packet)
		return NULL;
	unsigned char *out = packet->data;
	memset(out, 0, FS_STREAM_HEADER_SIZE);
	memcpy(out, "FSV2", 4);
	put_le16(out + 4, FS_PROTOCOL);
	put_le16(out + 6, FS_STREAM_HEADER_SIZE);
	put_le32(out + 8, enc->opaque ? 0 : 1);
	put_le32(out + 12, width);
	put_le32(out + 16, height);
	put_le32(out + 20, (unsigned long)jpeg_size);
	put_le32(out + 24, alpha_size);
	put_le32(out + 28, sequence);
	put_le64(out + 32, capture_ns);
	put_le64(out + 40, epoch);
	put_le32(out + 48, fps);
	put_le32(out + 52, 1);
	put_le32(out + 56, quality);
	memcpy(out + FS_STREAM_HEADER_SIZE, enc->jpeg, jpeg_size);
	if (alpha_size)
		memcpy(out + FS_STREAM_HEADER_SIZE + jpeg_size, enc->zbuf, alpha_size);
	return packet;
}

bool fs_stream_encode_for_test(const unsigned char *rgba, unsigned int width, unsigned int height, unsigned int quality,
			       unsigned int fps, unsigned int sequence, unsigned long long capture_ns,
			       unsigned long long epoch, unsigned char **packet, size_t *packet_size)
{
	if (!rgba || !packet || !packet_size)
		return false;
	*packet = NULL;
	*packet_size = 0;
	struct fs_encoder *enc = fs_encoder_create();
	if (!enc)
		return false;
	struct fs_packet *built = NULL;
	if (fs_encoder_convert(enc, rgba, width, height))
		built = fs_encoder_build(enc, quality, fps, sequence, capture_ns, epoch);
	fs_encoder_destroy(enc);
	if (!built)
		return false;
	unsigned char *copy = malloc(built->size);
	if (copy) {
		memcpy(copy, built->data, built->size);
		*packet = copy;
		*packet_size = built->size;
	}
	packet_release(built);
	return copy != NULL;
}

void fs_stream_free_for_test(void *packet)
{
	free(packet);
}

/* ------------------------------------------------------------ shared state */

enum mailbox_state { MB_EMPTY, MB_WRITING, MB_READY, MB_CONVERTING };

struct fs_config {
	bool loopback;
	char bind_address[64];
	unsigned short port;
	char token[FS_TOKEN_LENGTH + 1];
	unsigned int fps, quality, max_width, max_height;
};

struct fs_slot {
	bool used, gone;
	char uuid[FS_UUID_LENGTH + 1];
	uint32_t gen;
	int clients;
	struct fs_packet *packet;
};

struct fs_client {
	bool used, finished;
	SOCKET sock;
	HANDLE thread;
	volatile LONG revoke;
	LONG cfg_gen;
	int slot;
	uint32_t slot_gen;
};

struct fs_mailbox {
	int state;
	unsigned char *data;
	size_t cap;
	int slot;
	uint32_t slot_gen;
	LONG cfg_gen;
	unsigned int width, height, sequence;
	unsigned long long capture_ns;
};

static struct {
	CRITICAL_SECTION lock;     /* short critical sections only: tables, packets, mailbox state */
	CRITICAL_SECTION cfg_mutex; /* serializes start/stop/shutdown, may be held long */
	CONDITION_VARIABLE cond;   /* signalled with lock: new packet or revoked state */
	HANDLE mb_event;
	bool sync_ready, initialized;
	bool server_active; /* cfg_mutex */
	volatile LONG down, active, stop, cfg_gen;
	bool running;       /* lock */
	struct fs_config cfg;
	unsigned long long epoch;
	uint32_t slot_counter;
	unsigned long long packet_counter;
	struct fs_slot slots[FS_SLOTS];
	struct fs_client clients[FS_CLIENTS];
	struct fs_mailbox mb;
	struct fs_encoder *encoder;
	SOCKET listener;
	HANDLE accept_thread, worker_thread;
	obs_websocket_vendor vendor;
} g;

static LONG atomic_get(volatile LONG *value)
{
	return InterlockedCompareExchange(value, 0, 0);
}

static bool client_alive(struct fs_client *c)
{
	return !atomic_get(&c->revoke) && !atomic_get(&g.stop) && atomic_get(&g.cfg_gen) == c->cfg_gen;
}

static bool client_valid_locked(struct fs_client *c)
{
	if (!g.running || !client_alive(c) || c->slot < 0)
		return false;
	const struct fs_slot *slot = &g.slots[c->slot];
	return slot->used && !slot->gone && slot->gen == c->slot_gen;
}

static void slot_free_locked(struct fs_slot *slot)
{
	packet_release(slot->packet);
	memset(slot, 0, sizeof *slot);
}

static void slot_mark_gone(int index, uint32_t gen)
{
	EnterCriticalSection(&g.lock);
	struct fs_slot *slot = &g.slots[index];
	if (slot->used && slot->gen == gen && !slot->gone) {
		slot->gone = true;
		packet_release(slot->packet);
		slot->packet = NULL;
		WakeAllConditionVariable(&g.cond);
	}
	LeaveCriticalSection(&g.lock);
}

/* ---------------------------------------------------------------- sockets */

static int wait_readable(SOCKET s, DWORD ms)
{
	fd_set set;
	FD_ZERO(&set);
	FD_SET(s, &set);
	struct timeval tv = {(long)(ms / 1000), (long)((ms % 1000) * 1000)};
	return select(0, &set, NULL, NULL, &tv);
}

static bool peer_gone(SOCKET s)
{
	const int ready = wait_readable(s, 0);
	if (ready < 0)
		return true;
	if (ready == 0)
		return false;
	char unused;
	/* A streaming client never sends more; EOF, error or data all end the session. */
	recv(s, &unused, 1, 0);
	return true;
}

static bool send_all(struct fs_client *c, SOCKET s, const unsigned char *data, size_t size, DWORD deadline_ms)
{
	const ULONGLONG deadline = GetTickCount64() + deadline_ms;
	while (size) {
		if (!client_alive(c) || GetTickCount64() > deadline)
			return false;
		const int chunk = size > FS_SEND_CHUNK ? FS_SEND_CHUNK : (int)size;
		const int sent = send(s, (const char *)data, chunk, 0);
		if (sent <= 0)
			return false;
		data += sent;
		size -= (size_t)sent;
	}
	return true;
}

static void close_socket(SOCKET s, bool graceful)
{
	if (graceful) {
		shutdown(s, SD_SEND);
		if (wait_readable(s, 150) > 0) {
			char sink[256];
			recv(s, sink, sizeof sink, 0);
		}
	}
	/* Abortive close leaves no TIME_WAIT entry that could block a rebind on reconfiguration. */
	struct linger abortive = {1, 0};
	setsockopt(s, SOL_SOCKET, SO_LINGER, (const char *)&abortive, sizeof abortive);
	closesocket(s);
}

static const char *status_text(int code)
{
	switch (code) {
	case 401:
		return "Unauthorized";
	case 404:
		return "Not Found";
	case 431:
		return "Request Header Fields Too Large";
	case 503:
		return "Service Unavailable";
	default:
		return "Bad Request";
	}
}

static void send_status(struct fs_client *c, SOCKET s, int code)
{
	char response[256];
	const int length = snprintf(response, sizeof response,
				    "HTTP/1.1 %d %s\r\nCache-Control: no-store\r\nConnection: close\r\nContent-Length: 0\r\n%s\r\n",
				    code, status_text(code), code == 401 ? "WWW-Authenticate: Bearer\r\n" : "");
	if (length > 0)
		send_all(c, s, (const unsigned char *)response, (size_t)length, FS_SEND_TIMEOUT_MS);
}

/* ------------------------------------------------------------ HTTP request */

static bool hex_digit(char c)
{
	return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
}

static bool valid_uuid_lower(const char *id)
{
	for (size_t i = 0; i < FS_UUID_LENGTH; ++i) {
		const char c = id[i];
		if (i == 8 || i == 13 || i == 18 || i == 23) {
			if (c != '-')
				return false;
		} else if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) {
			return false;
		}
	}
	return true;
}

static bool valid_token(const char *token, size_t length)
{
	if (length != FS_TOKEN_LENGTH)
		return false;
	for (size_t i = 0; i < length; ++i) {
		if (!hex_digit(token[i]))
			return false;
	}
	return true;
}

static bool token_equal(const char *a, const char *b)
{
	unsigned char diff = 0;
	for (size_t i = 0; i < FS_TOKEN_LENGTH; ++i)
		diff |= (unsigned char)(a[i] ^ b[i]);
	return diff == 0;
}

static bool header_name_is(const char *name, size_t length, const char *expected)
{
	return strlen(expected) == length && _strnicmp(name, expected, length) == 0;
}

static bool token_char(unsigned char c)
{
	return (c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || strchr("!#$%&'*+-.^_`|~", c);
}

/* Reads until the blank line. Returns 0 (head complete, nothing after it), an HTTP status
 * or -1 (drop silently: timeout, closed, shutdown). */
static int read_head(struct fs_client *c, SOCKET s, unsigned char *buffer, size_t *head_length)
{
	size_t length = 0;
	const ULONGLONG deadline = GetTickCount64() + FS_HANDSHAKE_MS;
	for (;;) {
		const ULONGLONG now = GetTickCount64();
		if (!client_alive(c) || now >= deadline)
			return -1;
		const DWORD wait = deadline - now > 250 ? 250 : (DWORD)(deadline - now);
		const int ready = wait_readable(s, wait);
		if (ready < 0)
			return -1;
		if (ready == 0)
			continue;
		const int received = recv(s, (char *)buffer + length, (int)(FS_MAX_REQUEST_HEAD - length), 0);
		if (received <= 0)
			return -1;
		const size_t from = length >= 3 ? length - 3 : 0;
		length += (size_t)received;
		for (size_t i = from; i + 4 <= length; ++i) {
			if (memcmp(buffer + i, "\r\n\r\n", 4) == 0) {
				*head_length = i + 4;
				return length == i + 4 ? 0 : 400;
			}
		}
		if (length >= FS_MAX_REQUEST_HEAD)
			return 431;
	}
}

/* Returns 0, 400 or 401. path_ok tells whether the target was exactly /stream/<lowercase uuid>. */
static int parse_request(const unsigned char *buffer, size_t length, const char *token, char *uuid, bool *path_ok)
{
	*path_ok = false;
	for (size_t i = 0; i < length; ++i) {
		const unsigned char ch = buffer[i];
		if (ch == '\r') {
			if (i + 1 >= length || buffer[i + 1] != '\n')
				return 400;
		} else if (ch == '\n') {
			if (i == 0 || buffer[i - 1] != '\r')
				return 400;
		} else if ((ch < 0x20 && ch != '\t') || ch == 0x7f) {
			return 400;
		}
	}

	const char *text = (const char *)buffer;
	size_t position = 0;
	bool first = true, have_auth = false, auth_ok = false;
	while (position + 2 <= length) {
		const char *line = text + position;
		size_t end = position;
		while (end + 1 < length && !(text[end] == '\r' && text[end + 1] == '\n'))
			++end;
		const size_t line_length = end - position;
		position = end + 2;
		if (line_length == 0)
			break;
		if (first) {
			first = false;
			if (line_length < 13 || memcmp(line, "GET ", 4) != 0 || memcmp(line + line_length - 9, " HTTP/1.1", 9) != 0)
				return 400;
			const char *target = line + 4;
			const size_t target_length = line_length - 13;
			if (target_length == 8 + FS_UUID_LENGTH && memcmp(target, "/stream/", 8) == 0 &&
			    valid_uuid_lower(target + 8)) {
				memcpy(uuid, target + 8, FS_UUID_LENGTH);
				uuid[FS_UUID_LENGTH] = 0;
				*path_ok = true;
			}
			continue;
		}
		if (line[0] == ' ' || line[0] == '\t')
			return 400;
		const char *colon = memchr(line, ':', line_length);
		if (!colon || colon == line)
			return 400;
		const size_t name_length = (size_t)(colon - line);
		for (size_t i = 0; i < name_length; ++i) {
			if (!token_char((unsigned char)line[i]))
				return 400;
		}
		const char *value = colon + 1;
		size_t value_length = line_length - name_length - 1;
		while (value_length && (*value == ' ' || *value == '\t')) {
			++value;
			--value_length;
		}
		while (value_length && (value[value_length - 1] == ' ' || value[value_length - 1] == '\t'))
			--value_length;

		if (header_name_is(line, name_length, "authorization")) {
			if (have_auth)
				return 400;
			have_auth = true;
			auth_ok = value_length == 7 + FS_TOKEN_LENGTH && memcmp(value, "Bearer ", 7) == 0 &&
				  valid_token(value + 7, FS_TOKEN_LENGTH) && token_equal(value + 7, token);
		} else if (header_name_is(line, name_length, "transfer-encoding")) {
			return 400;
		} else if (header_name_is(line, name_length, "content-length") &&
			   !(value_length == 1 && value[0] == '0')) {
			return 400;
		}
	}
	if (first)
		return 400;
	return have_auth && auth_ok ? 0 : 401;
}

static bool scene_exists(const char *uuid)
{
	obs_source_t *scene = obs_get_source_by_uuid(uuid);
	const bool ok = scene && obs_source_get_type(scene) == OBS_SOURCE_TYPE_SCENE && !obs_source_is_group(scene) &&
			!obs_source_removed(scene);
	obs_source_release(scene);
	return ok;
}

/* 0 = bound, 503 = no free scene slot, -1 = revoked meanwhile. */
static int bind_slot(struct fs_client *c, const char *uuid)
{
	EnterCriticalSection(&g.lock);
	if (!g.running || !client_alive(c)) {
		LeaveCriticalSection(&g.lock);
		return -1;
	}
	int found = -1, free_index = -1;
	for (int i = 0; i < FS_SLOTS; ++i) {
		const struct fs_slot *slot = &g.slots[i];
		if (slot->used && !slot->gone && strcmp(slot->uuid, uuid) == 0)
			found = i;
		else if (!slot->used && free_index < 0)
			free_index = i;
	}
	if (found < 0) {
		if (free_index < 0) {
			LeaveCriticalSection(&g.lock);
			return 503;
		}
		struct fs_slot *slot = &g.slots[free_index];
		memset(slot, 0, sizeof *slot);
		slot->used = true;
		memcpy(slot->uuid, uuid, FS_UUID_LENGTH);
		slot->gen = ++g.slot_counter;
		found = free_index;
	}
	g.slots[found].clients++;
	c->slot = found;
	c->slot_gen = g.slots[found].gen;
	LeaveCriticalSection(&g.lock);
	return 0;
}

/* Returns true when the socket may be closed gracefully. */
static bool client_serve(struct fs_client *c, SOCKET s)
{
	unsigned char head[FS_MAX_REQUEST_HEAD];
	size_t head_length = 0;
	int status = read_head(c, s, head, &head_length);
	if (status < 0)
		return false;

	char token[FS_TOKEN_LENGTH + 1];
	EnterCriticalSection(&g.lock);
	const bool running = g.running;
	memcpy(token, g.cfg.token, sizeof token);
	LeaveCriticalSection(&g.lock);
	if (!running) {
		SecureZeroMemory(token, sizeof token);
		return false;
	}

	char uuid[FS_UUID_LENGTH + 1] = {0};
	bool path_ok = false;
	if (status == 0)
		status = parse_request(head, head_length, token, uuid, &path_ok);
	SecureZeroMemory(token, sizeof token);
	if (status == 0 && (!path_ok || !scene_exists(uuid)))
		status = 404;
	if (status == 0)
		status = bind_slot(c, uuid);
	if (status < 0)
		return false;
	if (status > 0) {
		send_status(c, s, status);
		return true;
	}

	static const char response[] = "HTTP/1.1 200 OK\r\nContent-Type: application/x-freakshow-frames\r\n"
				       "Cache-Control: no-store\r\nConnection: close\r\nX-Content-Type-Options: nosniff\r\n\r\n";
	if (!send_all(c, s, (const unsigned char *)response, sizeof response - 1, FS_SEND_TIMEOUT_MS))
		return false;

	unsigned long long last_id = 0;
	for (;;) {
		struct fs_packet *packet = NULL;
		EnterCriticalSection(&g.lock);
		if (!client_valid_locked(c)) {
			LeaveCriticalSection(&g.lock);
			return false;
		}
		struct fs_packet *current = g.slots[c->slot].packet;
		if (current && current->id != last_id) {
			InterlockedIncrement(&current->refs);
			packet = current;
			last_id = current->id;
		} else {
			SleepConditionVariableCS(&g.cond, &g.lock, FS_IDLE_WAIT_MS);
		}
		LeaveCriticalSection(&g.lock);
		if (!packet) {
			if (peer_gone(s))
				return false;
			continue;
		}
		const bool sent = send_all(c, s, packet->data, packet->size, FS_PACKET_DEADLINE_MS);
		packet_release(packet);
		if (!sent)
			return false;
	}
}

static DWORD WINAPI client_main(LPVOID param)
{
	struct fs_client *c = param;
	const SOCKET s = c->sock;
	const bool graceful = client_serve(c, s);
	if (graceful)
		shutdown(s, SD_SEND);
	EnterCriticalSection(&g.lock);
	if (c->slot >= 0) {
		struct fs_slot *slot = &g.slots[c->slot];
		if (slot->used && slot->gen == c->slot_gen && --slot->clients <= 0)
			slot_free_locked(slot);
		c->slot = -1;
	}
	c->sock = INVALID_SOCKET;
	c->finished = true;
	LeaveCriticalSection(&g.lock);
	/* c must not be touched after finished is set. */
	close_socket(s, graceful);
	return 0;
}

/* ------------------------------------------------------------ accept thread */

static void register_client(SOCKET s)
{
	u_long blocking = 0;
	ioctlsocket(s, FIONBIO, &blocking);
	DWORD send_timeout = FS_SEND_TIMEOUT_MS;
	setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, (const char *)&send_timeout, sizeof send_timeout);
	BOOL no_delay = TRUE;
	setsockopt(s, IPPROTO_TCP, TCP_NODELAY, (const char *)&no_delay, sizeof no_delay);

	bool registered = false;
	EnterCriticalSection(&g.lock);
	if (g.running && !atomic_get(&g.stop)) {
		for (int i = 0; i < FS_CLIENTS && !registered; ++i) {
			struct fs_client *c = &g.clients[i];
			if (c->used)
				continue;
			memset(c, 0, sizeof *c);
			c->used = true;
			c->sock = s;
			c->slot = -1;
			c->cfg_gen = atomic_get(&g.cfg_gen);
			c->thread = CreateThread(NULL, 0, client_main, c, 0, NULL);
			if (c->thread)
				registered = true;
			else
				memset(c, 0, sizeof *c);
			break;
		}
	}
	LeaveCriticalSection(&g.lock);
	if (!registered)
		close_socket(s, false);
}

static void reap_clients(void)
{
	for (int i = 0; i < FS_CLIENTS; ++i) {
		HANDLE thread = NULL;
		EnterCriticalSection(&g.lock);
		if (g.clients[i].used && g.clients[i].finished) {
			thread = g.clients[i].thread;
			memset(&g.clients[i], 0, sizeof g.clients[i]);
		}
		LeaveCriticalSection(&g.lock);
		if (thread) {
			WaitForSingleObject(thread, INFINITE);
			CloseHandle(thread);
		}
	}
}

static DWORD WINAPI accept_main(LPVOID unused)
{
	(void)unused;
	while (!atomic_get(&g.stop)) {
		reap_clients();
		const int ready = wait_readable(g.listener, 200);
		if (ready == SOCKET_ERROR) {
			blog(LOG_WARNING, FS_LOG "Stream listener failed (%d)", WSAGetLastError());
			InterlockedExchange(&g.active, 0);
			InterlockedExchange(&g.stop, 1);
			EnterCriticalSection(&g.lock);
			g.running = false;
			WakeAllConditionVariable(&g.cond);
			LeaveCriticalSection(&g.lock);
			SetEvent(g.mb_event);
			break;
		}
		if (ready == 0)
			continue;
		SOCKET s = accept(g.listener, NULL, NULL);
		if (s == INVALID_SOCKET) {
			Sleep(10);
			continue;
		}
		register_client(s);
	}
	closesocket(g.listener);
	g.listener = INVALID_SOCKET;
	return 0;
}

/* ------------------------------------------------------------ encoder thread */

static DWORD WINAPI worker_main(LPVOID unused)
{
	(void)unused;
	while (!atomic_get(&g.stop)) {
		WaitForSingleObject(g.mb_event, 100);

		EnterCriticalSection(&g.lock);
		if (g.mb.state != MB_READY) {
			LeaveCriticalSection(&g.lock);
			continue;
		}
		const struct fs_mailbox meta = g.mb;
		const struct fs_slot *slot = &g.slots[meta.slot];
		if (!g.running || meta.cfg_gen != atomic_get(&g.cfg_gen) || !slot->used || slot->gone ||
		    slot->gen != meta.slot_gen) {
			g.mb.state = MB_EMPTY;
			LeaveCriticalSection(&g.lock);
			continue;
		}
		g.mb.state = MB_CONVERTING;
		const unsigned int quality = g.cfg.quality, fps = g.cfg.fps;
		const unsigned long long epoch = g.epoch;
		LeaveCriticalSection(&g.lock);

		const bool converted = fs_encoder_convert(g.encoder, meta.data, meta.width, meta.height);
		EnterCriticalSection(&g.lock);
		g.mb.state = MB_EMPTY;
		LeaveCriticalSection(&g.lock);
		if (!converted)
			continue;

		struct fs_packet *packet = fs_encoder_build(g.encoder, quality, fps, meta.sequence, meta.capture_ns, epoch);
		if (!packet)
			continue;

		struct fs_packet *old = NULL;
		EnterCriticalSection(&g.lock);
		struct fs_slot *target = &g.slots[meta.slot];
		if (g.running && meta.cfg_gen == atomic_get(&g.cfg_gen) && target->used && !target->gone &&
		    target->gen == meta.slot_gen) {
			packet->id = ++g.packet_counter;
			old = target->packet;
			target->packet = packet;
			packet = NULL;
			WakeAllConditionVariable(&g.cond);
		}
		LeaveCriticalSection(&g.lock);
		packet_release(old);
		packet_release(packet);
	}
	return 0;
}

/* ------------------------------------------------------------ server control */

static void join_and_close(HANDLE *thread)
{
	if (*thread) {
		WaitForSingleObject(*thread, INFINITE);
		CloseHandle(*thread);
		*thread = NULL;
	}
}

/* Caller holds cfg_mutex. Safe to call when nothing runs. */
static void server_stop(void)
{
	if (!g.server_active)
		return;
	InterlockedExchange(&g.stop, 1);
	InterlockedExchange(&g.active, 0);

	EnterCriticalSection(&g.lock);
	g.running = false;
	InterlockedIncrement(&g.cfg_gen);
	for (int i = 0; i < FS_CLIENTS; ++i) {
		struct fs_client *c = &g.clients[i];
		if (!c->used)
			continue;
		InterlockedExchange(&c->revoke, 1);
		if (c->sock != INVALID_SOCKET)
			shutdown(c->sock, SD_BOTH);
	}
	WakeAllConditionVariable(&g.cond);
	LeaveCriticalSection(&g.lock);
	SetEvent(g.mb_event);

	join_and_close(&g.accept_thread);
	join_and_close(&g.worker_thread);
	for (int i = 0; i < FS_CLIENTS; ++i) {
		HANDLE thread;
		EnterCriticalSection(&g.lock);
		thread = g.clients[i].used ? g.clients[i].thread : NULL;
		g.clients[i].thread = NULL;
		LeaveCriticalSection(&g.lock);
		join_and_close(&thread);
	}
	if (g.listener != INVALID_SOCKET) {
		closesocket(g.listener);
		g.listener = INVALID_SOCKET;
	}

	EnterCriticalSection(&g.lock);
	memset(g.clients, 0, sizeof g.clients);
	for (int i = 0; i < FS_SLOTS; ++i)
		slot_free_locked(&g.slots[i]);
	if (g.mb.state == MB_READY)
		g.mb.state = MB_EMPTY;
	LeaveCriticalSection(&g.lock);
	fs_encoder_destroy(g.encoder);
	g.encoder = NULL;
	WSACleanup();
	g.server_active = false;
	blog(LOG_INFO, FS_LOG "Network stream stopped");
}

static SOCKET open_listener(const struct fs_config *cfg)
{
	SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
	if (s == INVALID_SOCKET)
		return INVALID_SOCKET;
	BOOL exclusive = TRUE;
	setsockopt(s, SOL_SOCKET, SO_EXCLUSIVEADDRUSE, (const char *)&exclusive, sizeof exclusive);
	struct sockaddr_in address;
	memset(&address, 0, sizeof address);
	address.sin_family = AF_INET;
	address.sin_port = htons(cfg->port);
	if (InetPtonA(AF_INET, cfg->bind_address, &address.sin_addr) != 1) {
		closesocket(s);
		return INVALID_SOCKET;
	}
	bool bound = false;
	for (int attempt = 0; attempt < 5 && !bound; ++attempt) {
		bound = bind(s, (const struct sockaddr *)&address, sizeof address) == 0;
		if (!bound && WSAGetLastError() == WSAEADDRINUSE)
			Sleep(100);
		else if (!bound)
			break;
	}
	u_long non_blocking = 1;
	if (!bound || listen(s, FS_CLIENTS) != 0 || ioctlsocket(s, FIONBIO, &non_blocking) != 0) {
		closesocket(s);
		return INVALID_SOCKET;
	}
	return s;
}

/* Caller holds cfg_mutex with the server stopped. */
static bool server_start(const struct fs_config *cfg)
{
	WSADATA wsa;
	if (WSAStartup(MAKEWORD(2, 2), &wsa) != 0)
		return false;
	g.encoder = fs_encoder_create();
	g.listener = g.encoder ? open_listener(cfg) : INVALID_SOCKET;
	if (!g.encoder || g.listener == INVALID_SOCKET) {
		fs_encoder_destroy(g.encoder);
		g.encoder = NULL;
		WSACleanup();
		return false;
	}

	EnterCriticalSection(&g.lock);
	g.cfg = *cfg;
	++g.epoch;
	InterlockedIncrement(&g.cfg_gen);
	memset(g.clients, 0, sizeof g.clients);
	for (int i = 0; i < FS_SLOTS; ++i)
		slot_free_locked(&g.slots[i]);
	if (g.mb.state == MB_READY)
		g.mb.state = MB_EMPTY;
	g.running = true;
	LeaveCriticalSection(&g.lock);
	InterlockedExchange(&g.stop, 0);
	g.server_active = true;

	g.worker_thread = CreateThread(NULL, 0, worker_main, NULL, 0, NULL);
	g.accept_thread = g.worker_thread ? CreateThread(NULL, 0, accept_main, NULL, 0, NULL) : NULL;
	if (!g.worker_thread || !g.accept_thread) {
		server_stop();
		return false;
	}
	InterlockedExchange(&g.active, 1);
	blog(LOG_INFO, FS_LOG "Network stream listening on %s:%u", cfg->bind_address, cfg->port);
	return true;
}

/* ------------------------------------------------------------ vendor request */

enum {
	F_ENABLED = 1,
	F_BIND = 2,
	F_PORT = 4,
	F_TOKEN = 8,
	F_FPS = 16,
	F_QUALITY = 32,
	F_WIDTH = 64,
	F_HEIGHT = 128,
	F_ALL = 255
};

static bool item_int(obs_data_item_t *item, long long *value)
{
	if (obs_data_item_gettype(item) != OBS_DATA_NUMBER || obs_data_item_numtype(item) != OBS_DATA_NUM_INT)
		return false;
	*value = obs_data_item_get_int(item);
	return true;
}

/* Strict parse: exact field names and JSON types. Returns false for any deviation. */
static bool parse_config(obs_data_t *request, bool *enabled, struct fs_config *cfg)
{
	if (!request)
		return false;
	memset(cfg, 0, sizeof *cfg);
	*enabled = false;
	unsigned int seen = 0;
	long long port = 0, fps = 0, quality = 0, width = 0, height = 0;
	bool bind_ok = true, token_ok = true;

	for (obs_data_item_t *item = obs_data_first(request); item; obs_data_item_next(&item)) {
		const char *name = obs_data_item_get_name(item);
		unsigned int bit = 0;
		bool ok = false;
		if (!name) {
			obs_data_item_release(&item);
			return false;
		}
		if (strcmp(name, "enabled") == 0) {
			bit = F_ENABLED;
			ok = obs_data_item_gettype(item) == OBS_DATA_BOOLEAN;
			if (ok)
				*enabled = obs_data_item_get_bool(item);
		} else if (strcmp(name, "bindAddress") == 0) {
			bit = F_BIND;
			const char *value = obs_data_item_gettype(item) == OBS_DATA_STRING ? obs_data_item_get_string(item) : NULL;
			ok = value != NULL;
			if (ok) {
				cfg->loopback = strcmp(value, "127.0.0.1") == 0;
				bind_ok = cfg->loopback || strcmp(value, "0.0.0.0") == 0;
			}
		} else if (strcmp(name, "token") == 0) {
			bit = F_TOKEN;
			const char *value = obs_data_item_gettype(item) == OBS_DATA_STRING ? obs_data_item_get_string(item) : NULL;
			ok = value != NULL;
			if (ok) {
				token_ok = valid_token(value, strlen(value));
				if (token_ok)
					memcpy(cfg->token, value, FS_TOKEN_LENGTH);
			}
		} else if (strcmp(name, "port") == 0) {
			bit = F_PORT;
			ok = item_int(item, &port);
		} else if (strcmp(name, "fps") == 0) {
			bit = F_FPS;
			ok = item_int(item, &fps);
		} else if (strcmp(name, "quality") == 0) {
			bit = F_QUALITY;
			ok = item_int(item, &quality);
		} else if (strcmp(name, "maxWidth") == 0) {
			bit = F_WIDTH;
			ok = item_int(item, &width);
		} else if (strcmp(name, "maxHeight") == 0) {
			bit = F_HEIGHT;
			ok = item_int(item, &height);
		}
		if (!ok || (seen & bit)) {
			obs_data_item_release(&item);
			return false;
		}
		seen |= bit;
	}

	if (!(seen & F_ENABLED))
		return false;
	if (!*enabled)
		return true;
	if (seen != F_ALL || !bind_ok || !token_ok || port < 1024 || port > 65535 || (fps < 30 || fps > 144) ||
	    quality < 90 || quality > 100 || width < 1 || width > FS_STREAM_MAX_WIDTH || height < 1 ||
	    height > FS_STREAM_MAX_HEIGHT || (unsigned long long)width * (unsigned long long)height > FS_STREAM_MAX_PIXELS)
		return false;
	cfg->port = (unsigned short)port;
	strcpy(cfg->bind_address, cfg->loopback ? "127.0.0.1" : "0.0.0.0");
	cfg->fps = (unsigned int)fps;
	cfg->quality = (unsigned int)quality;
	cfg->max_width = (unsigned int)width;
	cfg->max_height = (unsigned int)height;
	return true;
}

static void respond(obs_data_t *response, bool ok, unsigned int port, const char *error)
{
	if (!response)
		return;
	obs_data_set_bool(response, "ok", ok);
	if (ok) {
		obs_data_set_int(response, "protocol", FS_PROTOCOL);
		obs_data_set_int(response, "port", port);
		obs_data_set_string(response, "version", FS_VERSION);
	} else {
		obs_data_set_string(response, "error", error);
	}
}

static void connection_info(obs_data_t *request, obs_data_t *response, void *unused)
{
	(void)request; (void)unused;
	struct fs_connection_settings settings;
	fs_connection_get(&settings);
	obs_data_set_bool(response, "ok", true);
	obs_data_set_int(response, "protocol", FS_PROTOCOL);
	obs_data_set_string(response, "version", FS_VERSION);
	obs_data_set_string(response, "name", settings.name);
	obs_data_set_string(response, "bindAddress", settings.bind_address);
	obs_data_set_int(response, "port", settings.port);
	obs_data_set_bool(response, "managed", settings.managed);
}

static void configure_transport(obs_data_t *request, obs_data_t *response, void *unused)
{
	(void)unused;
	bool enabled = false;
	struct fs_config cfg;
	const bool valid = parse_config(request, &enabled, &cfg);
	if (!valid) {
		SecureZeroMemory(cfg.token, sizeof cfg.token);
		respond(response, false, 0, "invalid_settings");
		return;
	}

	struct fs_connection_settings local;
	fs_connection_get(&local);
	if (enabled && local.managed) {
		cfg.port = local.port;
		strcpy(cfg.bind_address, local.bind_address);
		cfg.loopback = strcmp(local.bind_address, "127.0.0.1") == 0;
	}
	EnterCriticalSection(&g.cfg_mutex);
	bool ok = false;
	if (g.initialized && !atomic_get(&g.down)) {
		server_stop();
		ok = enabled ? server_start(&cfg) : true;
	}
	LeaveCriticalSection(&g.cfg_mutex);
	SecureZeroMemory(cfg.token, sizeof cfg.token);
	respond(response, ok, enabled && ok ? cfg.port : 0, "unavailable");
}

/* ------------------------------------------------------------ GPU capture */

struct gpu_slot {
	obs_source_t *source;
	uint32_t gen;
	gs_texrender_t *render;
	gs_stagesurf_t *stage[2];
	unsigned int stage_width, stage_height;
	int next_stage;
	int pending;
	unsigned int pending_width, pending_height, pending_sequence;
	unsigned long long pending_ns;
	unsigned int sequence;
	LONGLONG next_due;
};

static struct gpu_slot gpu[FS_SLOTS];
static unsigned int gpu_rotation;

struct slot_view {
	bool used, gone;
	uint32_t gen;
	char uuid[FS_UUID_LENGTH + 1];
};

static LONGLONG now_us(void)
{
	LARGE_INTEGER frequency, counter;
	QueryPerformanceFrequency(&frequency);
	QueryPerformanceCounter(&counter);
	return (counter.QuadPart / frequency.QuadPart) * 1000000LL +
	       (counter.QuadPart % frequency.QuadPart) * 1000000LL / frequency.QuadPart;
}

static bool gpu_in_use(const struct gpu_slot *s)
{
	return s->source || s->render || s->stage[0] || s->stage[1];
}

static void gpu_release_source(struct gpu_slot *s)
{
	if (s->source) {
		obs_source_dec_showing(s->source);
		obs_source_release(s->source);
		s->source = NULL;
	}
	s->pending = -1;
}

/* Needs the graphics context. */
static void gpu_free_objects(struct gpu_slot *s)
{
	gs_stagesurface_destroy(s->stage[0]);
	gs_stagesurface_destroy(s->stage[1]);
	gs_texrender_destroy(s->render);
	s->stage[0] = s->stage[1] = NULL;
	s->render = NULL;
	s->stage_width = s->stage_height = 0;
	s->next_stage = 0;
	s->pending = -1;
}

static bool gpu_acquire_source(struct gpu_slot *s, const struct slot_view *view, LONGLONG now)
{
	obs_source_t *scene = obs_get_source_by_uuid(view->uuid);
	if (!scene || obs_source_get_type(scene) != OBS_SOURCE_TYPE_SCENE || obs_source_is_group(scene) ||
	    obs_source_removed(scene)) {
		obs_source_release(scene);
		return false;
	}
	s->source = scene;
	s->gen = view->gen;
	s->pending = -1;
	s->sequence = 0;
	s->next_due = now;
	obs_source_inc_showing(scene);
	return true;
}

static bool mailbox_claim(size_t bytes)
{
	EnterCriticalSection(&g.lock);
	if (!g.running || g.mb.state != MB_EMPTY) {
		LeaveCriticalSection(&g.lock);
		return false;
	}
	g.mb.state = MB_WRITING;
	LeaveCriticalSection(&g.lock);
	/* WRITING gives the tick exclusive ownership of the buffer. */
	if (g.mb.cap < bytes) {
		free(g.mb.data);
		g.mb.cap = 0;
		g.mb.data = malloc(bytes);
		if (!g.mb.data) {
			EnterCriticalSection(&g.lock);
			g.mb.state = MB_EMPTY;
			LeaveCriticalSection(&g.lock);
			return false;
		}
		g.mb.cap = bytes;
	}
	return true;
}

static void mailbox_finish(bool filled, int slot, const struct gpu_slot *s, LONG cfg_gen)
{
	EnterCriticalSection(&g.lock);
	if (filled && g.running && atomic_get(&g.cfg_gen) == cfg_gen) {
		g.mb.slot = slot;
		g.mb.slot_gen = s->gen;
		g.mb.cfg_gen = cfg_gen;
		g.mb.width = s->pending_width;
		g.mb.height = s->pending_height;
		g.mb.sequence = s->pending_sequence;
		g.mb.capture_ns = s->pending_ns;
		g.mb.state = MB_READY;
		SetEvent(g.mb_event);
	} else {
		g.mb.state = MB_EMPTY;
	}
	LeaveCriticalSection(&g.lock);
}

/* Maps the frame staged on an earlier tick and copies it into the mailbox. If the
 * mailbox is busy the frame stays pending (backpressure) unless it became stale. */
static void gpu_read_pending(struct gpu_slot *s, int slot, LONG cfg_gen)
{
	if (GetTickCount64() * 1000000ULL - s->pending_ns > FS_STALE_FRAME_NS) {
		s->pending = -1;
		return;
	}
	const size_t row_bytes = (size_t)s->pending_width * 4;
	if (!mailbox_claim(row_bytes * s->pending_height))
		return;
	uint8_t *pixels = NULL;
	uint32_t stride = 0;
	bool filled = false;
	if (gs_stagesurface_map(s->stage[s->pending], &pixels, &stride)) {
		if (stride >= row_bytes) {
			if (stride == row_bytes)
				memcpy(g.mb.data, pixels, row_bytes * s->pending_height);
			else
				for (unsigned int y = 0; y < s->pending_height; ++y)
					memcpy(g.mb.data + y * row_bytes, pixels + (size_t)y * stride, row_bytes);
			filled = true;
		}
		gs_stagesurface_unmap(s->stage[s->pending]);
	}
	s->pending = -1;
	mailbox_finish(filled, slot, s, cfg_gen);
}

static bool gpu_stage_frame(struct gpu_slot *s, unsigned int max_width, unsigned int max_height)
{
	const uint32_t source_width = obs_source_get_width(s->source);
	const uint32_t source_height = obs_source_get_height(s->source);
	if (!source_width || !source_height)
		return false;
	const double scale_x = (double)max_width / source_width;
	const double scale_y = (double)max_height / source_height;
	double scale = scale_x < scale_y ? scale_x : scale_y;
	if (scale > 1)
		scale = 1;
	unsigned int width = (unsigned int)(source_width * scale);
	unsigned int height = (unsigned int)(source_height * scale);
	if (!width)
		width = 1;
	if (!height)
		height = 1;
	if (width > max_width)
		width = max_width;
	if (height > max_height)
		height = max_height;

	if (!s->render)
		s->render = gs_texrender_create(GS_RGBA, GS_ZS_NONE);
	if (!s->stage[0] || !s->stage[1] || s->stage_width != width || s->stage_height != height) {
		gs_stagesurface_destroy(s->stage[0]);
		gs_stagesurface_destroy(s->stage[1]);
		s->stage[0] = gs_stagesurface_create(width, height, GS_RGBA);
		s->stage[1] = gs_stagesurface_create(width, height, GS_RGBA);
		s->stage_width = width;
		s->stage_height = height;
		s->next_stage = 0;
	}
	if (!s->render || !s->stage[0] || !s->stage[1])
		return false;

	gs_texrender_reset(s->render);
	if (!gs_texrender_begin(s->render, width, height))
		return false;
	struct vec4 clear;
	vec4_zero(&clear);
	gs_clear(GS_CLEAR_COLOR, &clear, 0.0f, 0);
	gs_viewport_push();
	gs_projection_push();
	gs_blend_state_push();
	gs_set_viewport(0, 0, (int)width, (int)height);
	gs_ortho(0.0f, (float)source_width, 0.0f, (float)source_height, -100.0f, 100.0f);
	gs_blend_function(GS_BLEND_ONE, GS_BLEND_ZERO);
	obs_source_video_render(s->source);
	gs_blend_state_pop();
	gs_projection_pop();
	gs_viewport_pop();
	gs_texrender_end(s->render);
	gs_stage_texture(s->stage[s->next_stage], gs_texrender_get_texture(s->render));

	s->pending = s->next_stage;
	s->next_stage ^= 1;
	s->pending_width = width;
	s->pending_height = height;
	s->pending_sequence = ++s->sequence;
	s->pending_ns = GetTickCount64() * 1000000ULL;
	return true;
}

void fs_stream_tick(void *unused, float seconds)
{
	(void)unused;
	(void)seconds;
	bool in_use = false;
	for (int i = 0; i < FS_SLOTS; ++i)
		in_use = in_use || gpu_in_use(&gpu[i]);
	if (atomic_get(&g.down) || (!atomic_get(&g.active) && !in_use))
		return;

	struct slot_view views[FS_SLOTS];
	EnterCriticalSection(&g.lock);
	const bool running = g.running;
	const LONG cfg_gen = atomic_get(&g.cfg_gen);
	const unsigned int fps = g.cfg.fps ? g.cfg.fps : 30;
	const unsigned int max_width = g.cfg.max_width, max_height = g.cfg.max_height;
	for (int i = 0; i < FS_SLOTS; ++i) {
		views[i].used = g.slots[i].used;
		views[i].gone = g.slots[i].gone;
		views[i].gen = g.slots[i].gen;
		memcpy(views[i].uuid, g.slots[i].uuid, sizeof views[i].uuid);
	}
	LeaveCriticalSection(&g.lock);

	/* Showing refcounts are changed outside the graphics lock, like the pipe bridge does. */
	const LONGLONG now = now_us();
	in_use = false;
	for (int i = 0; i < FS_SLOTS; ++i) {
		struct gpu_slot *s = &gpu[i];
		const bool wanted = running && views[i].used && !views[i].gone;
		if (s->source && (!wanted || views[i].gen != s->gen || obs_source_removed(s->source)))
			gpu_release_source(s);
		if (wanted && !s->source && !gpu_acquire_source(s, &views[i], now))
			slot_mark_gone(i, views[i].gen);
		in_use = in_use || gpu_in_use(s);
	}
	if (!in_use)
		return;

	const LONGLONG period = 1000000LL / fps;
	obs_enter_graphics();
	for (unsigned int k = 0; k < FS_SLOTS; ++k) {
		const int i = (int)((gpu_rotation + k) % FS_SLOTS);
		struct gpu_slot *s = &gpu[i];
		if (!s->source) {
			gpu_free_objects(s);
			continue;
		}
		if (s->pending >= 0)
			gpu_read_pending(s, i, cfg_gen);
		if (s->pending < 0 && now + 1500 >= s->next_due) {
			gpu_stage_frame(s, max_width, max_height);
			s->next_due = s->next_due + period < now ? now + period : s->next_due + period;
		}
	}
	gpu_rotation = (gpu_rotation + 1) % FS_SLOTS;
	obs_leave_graphics();
}

/* ------------------------------------------------------------ module hooks */

bool fs_stream_init(void)
{
	if (g.initialized)
		return true;
	if (!g.sync_ready) {
		InitializeCriticalSection(&g.lock);
		InitializeCriticalSection(&g.cfg_mutex);
		InitializeConditionVariable(&g.cond);
		g.sync_ready = true;
	}
	if (!g.mb_event) {
		g.mb_event = CreateEventW(NULL, FALSE, FALSE, NULL);
		if (!g.mb_event)
			return false;
	}
	g.listener = INVALID_SOCKET;
	for (int i = 0; i < FS_SLOTS; ++i)
		gpu[i].pending = -1;
	InterlockedExchange(&g.down, 0);
	g.initialized = true;
	return true;
}

void fs_stream_post_load(void)
{
	if (!g.initialized)
		return;
	if (!obs_websocket_ensure_ph()) {
		blog(LOG_INFO, FS_LOG "obs-websocket is not available; network stream stays off");
		return;
	}
	/* obs-websocket copies a callback under its lock, then invokes it after
	 * unlocking. Unregister cannot join that gap. Keep this small module mapped
	 * until OBS exits so a late copied callback can safely observe g.down.
	 * Threads, sockets and GPU resources still stop in fs_stream_shutdown. */
	HMODULE self;
	if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN,
			       (LPCWSTR)(const void *)&g, &self)) {
		blog(LOG_WARNING, FS_LOG "Could not retain vendor callback lifetime; network stream stays off");
		return;
	}
	g.vendor = obs_websocket_register_vendor("FreakShow");
	if (!g.vendor || !obs_websocket_vendor_register_request(g.vendor, "ConfigureTransport", configure_transport, NULL) ||
	    !obs_websocket_vendor_register_request(g.vendor, "GetConnectionInfo", connection_info, NULL))
		blog(LOG_WARNING, FS_LOG "Could not register the ConfigureTransport request");
}

void fs_stream_shutdown(void)
{
	if (!g.initialized)
		return;
	InterlockedExchange(&g.down, 1);
	/* Resolve through the living global handler, never dereference a cached
	 * obs-websocket handler after that module has already unloaded. */
	if (g.vendor) {
		proc_handler_t *live_ph = obs_websocket_get_ph();
		if (live_ph && live_ph == _ph) {
			obs_websocket_vendor_unregister_request(g.vendor, "ConfigureTransport");
			obs_websocket_vendor_unregister_request(g.vendor, "GetConnectionInfo");
		}
		g.vendor = NULL;
		_ph = NULL;
	}
	EnterCriticalSection(&g.cfg_mutex);
	InterlockedExchange(&g.down, 1);
	server_stop();
	LeaveCriticalSection(&g.cfg_mutex);

	bool objects = false;
	for (int i = 0; i < FS_SLOTS; ++i) {
		gpu_release_source(&gpu[i]);
		objects = objects || gpu_in_use(&gpu[i]);
	}
	if (objects) {
		obs_enter_graphics();
		for (int i = 0; i < FS_SLOTS; ++i)
			gpu_free_objects(&gpu[i]);
		obs_leave_graphics();
	}

	EnterCriticalSection(&g.lock);
	free(g.mb.data);
	g.mb.data = NULL;
	g.mb.cap = 0;
	g.mb.state = MB_EMPTY;
	LeaveCriticalSection(&g.lock);
	g.initialized = false;
}
