/* SPDX-License-Identifier: GPL-2.0-or-later */
#define WIN32_LEAN_AND_MEAN
#define COBJMACROS
#include <windows.h>
#include <sddl.h>
#include <obs-module.h>
#include <graphics/vec4.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include "freakshow-stream.h"
#include "freakshow-connection.h"

OBS_DECLARE_MODULE()

#ifndef PIPE_NAME
#define PIPE_NAME L"\\\\.\\pipe\\FreakShow.OBS.v1"
#endif
#define MAX_WIDTH 960
#define MAX_HEIGHT 540
#define MAX_FRAME (MAX_WIDTH * MAX_HEIGHT * 4)
#define MAX_SCENES 512
#define MAX_SCENE_JSON (256 * 1024)
#define SCENE_ID_LENGTH 36
#define SHOWING_SLOTS 8

/* The OBS Windows distribution provides zlib.dll. */
extern int compress2(unsigned char *, unsigned long *, const unsigned char *, unsigned long, int);
extern unsigned long crc32(unsigned long, const unsigned char *, unsigned int);

static HANDLE stop_event, frame_event, worker;
static PSECURITY_DESCRIPTOR pipe_security;
static CRITICAL_SECTION frame_lock;
static bool frame_lock_initialized;
static bool stream_tick_registered;
static unsigned int requested, completed;
static char requested_scene[SCENE_ID_LENGTH + 1];
static unsigned int frame_width, frame_height;
static unsigned char frame_pixels[MAX_FRAME];
static unsigned char encode_pixels[MAX_FRAME + MAX_HEIGHT];
static unsigned char png[MAX_FRAME + 16384];
static unsigned char straight_srgb[256][256];
static bool straight_srgb_ready;
static gs_texrender_t *render_target;
static gs_stagesurf_t *staging;
static unsigned int staging_width, staging_height;

struct showing_scene {
	obs_source_t *source;
	ULONGLONG last_used;
};
static struct showing_scene showing[SHOWING_SLOTS];

static bool valid_uuid(const char *id)
{
	if (strlen(id) != SCENE_ID_LENGTH)
		return false;
	for (size_t i = 0; i < SCENE_ID_LENGTH; ++i) {
		char c = id[i];
		if (i == 8 || i == 13 || i == 18 || i == 23) {
			if (c != '-')
				return false;
		} else if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'))) {
			return false;
		}
	}
	return true;
}

static void release_showing(struct showing_scene *slot)
{
	if (!slot->source)
		return;
	obs_source_dec_showing(slot->source);
	obs_source_release(slot->source);
	slot->source = NULL;
}

static void keep_showing(obs_source_t *source, ULONGLONG now)
{
	struct showing_scene *oldest = &showing[0];
	for (size_t i = 0; i < SHOWING_SLOTS; ++i) {
		struct showing_scene *slot = &showing[i];
		if (slot->source == source) {
			slot->last_used = now;
			return;
		}
		if (!slot->source || (oldest->source && slot->last_used < oldest->last_used))
			oldest = slot;
	}
	release_showing(oldest);
	oldest->source = obs_source_get_ref(source);
	oldest->last_used = now;
	obs_source_inc_showing(source);
}

static bool render_scene(obs_source_t *scene, unsigned int *width, unsigned int *height)
{
	const uint32_t source_width = obs_source_get_width(scene);
	const uint32_t source_height = obs_source_get_height(scene);
	if (!source_width || !source_height)
		return false;
	const double scale_x = (double)MAX_WIDTH / source_width;
	const double scale_y = (double)MAX_HEIGHT / source_height;
	double scale = scale_x < scale_y ? scale_x : scale_y;
	if (scale > 1)
		scale = 1;
	*width = (unsigned int)(source_width * scale);
	*height = (unsigned int)(source_height * scale);
	if (!*width)
		*width = 1;
	if (!*height)
		*height = 1;

	if (!render_target)
		render_target = gs_texrender_create(GS_RGBA, GS_ZS_NONE);
	if (!staging || staging_width != *width || staging_height != *height) {
		gs_stagesurface_destroy(staging);
		staging = gs_stagesurface_create(*width, *height, GS_RGBA);
		staging_width = *width;
		staging_height = *height;
	}
	if (!render_target || !staging)
		return false;

	gs_texrender_reset(render_target);
	if (!gs_texrender_begin(render_target, *width, *height))
		return false;
	struct vec4 clear;
	vec4_zero(&clear);
	gs_clear(GS_CLEAR_COLOR, &clear, 0.0f, 0);
	gs_viewport_push();
	gs_projection_push();
	gs_blend_state_push();
	gs_set_viewport(0, 0, (int)*width, (int)*height);
	gs_ortho(0.0f, (float)source_width, 0.0f, (float)source_height, -100.0f, 100.0f);
	gs_blend_function(GS_BLEND_ONE, GS_BLEND_ZERO);
	obs_source_video_render(scene);
	gs_blend_state_pop();
	gs_projection_pop();
	gs_viewport_pop();
	gs_texrender_end(render_target);
	gs_stage_texture(staging, gs_texrender_get_texture(render_target));
	return true;
}

static void capture_tick(void *unused, float seconds)
{
	(void)unused;
	(void)seconds;
	const ULONGLONG now = GetTickCount64();
	for (size_t i = 0; i < SHOWING_SLOTS; ++i) {
		if (showing[i].source && now - showing[i].last_used > 2000)
			release_showing(&showing[i]);
	}

	char id[sizeof requested_scene];
	EnterCriticalSection(&frame_lock);
	const unsigned int request = requested;
	if (request == completed) {
		LeaveCriticalSection(&frame_lock);
		return;
	}
	memcpy(id, requested_scene, sizeof id);
	LeaveCriticalSection(&frame_lock);

	unsigned int width = 0, height = 0;
	uint8_t *pixels = NULL;
	uint32_t stride = 0;
	obs_source_t *scene = obs_get_source_by_uuid(id);
	const bool valid_scene = scene && obs_source_get_type(scene) == OBS_SOURCE_TYPE_SCENE && !obs_source_is_group(scene);
	if (valid_scene)
		keep_showing(scene, now);
	obs_enter_graphics();
	if (valid_scene && render_scene(scene, &width, &height))
		gs_stagesurface_map(staging, &pixels, &stride);

	EnterCriticalSection(&frame_lock);
	if (request == requested) {
		frame_width = 0;
		frame_height = 0;
		if (pixels && stride >= width * 4) {
			for (unsigned int y = 0; y < height; ++y)
				memcpy(frame_pixels + y * width * 4, pixels + y * stride, width * 4);
			frame_width = width;
			frame_height = height;
		}
		completed = request;
		SetEvent(frame_event);
	}
	LeaveCriticalSection(&frame_lock);
	if (pixels)
		gs_stagesurface_unmap(staging);
	obs_leave_graphics();
	obs_source_release(scene);
}

static void write_be32(unsigned char *out, unsigned long number)
{
	out[0] = (unsigned char)(number >> 24);
	out[1] = (unsigned char)(number >> 16);
	out[2] = (unsigned char)(number >> 8);
	out[3] = (unsigned char)number;
}

static void finish_chunk(unsigned char *out, const char *type, unsigned long length)
{
	write_be32(out, length);
	memcpy(out + 4, type, 4);
	write_be32(out + 8 + length, crc32(0, out + 4, (unsigned int)length + 4));
}

static void prepare_straight_srgb(void)
{
	/* OBS composites in linear light but GS_RGBA readback contains sRGB-
	 * encoded premultiplied colors. Undo alpha in linear light, then encode
	 * sRGB for PNG. A lookup avoids pow() in the per-frame pixel loop. Only
	 * the pipe worker encodes frames, so initialization cannot race. */
	double linear[256];
	for (unsigned int color = 0; color < 256; ++color) {
		const double encoded = color / 255.0;
		linear[color] = encoded <= 0.04045 ? encoded / 12.92 : pow((encoded + 0.055) / 1.055, 2.4);
		straight_srgb[255][color] = (unsigned char)color;
	}
	for (unsigned int alpha = 1; alpha < 255; ++alpha) {
		for (unsigned int color = 0; color < 256; ++color) {
			const double value = linear[color] * 255.0 / alpha;
			const double encoded = value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1.0 / 2.4) - 0.055;
			straight_srgb[alpha][color] = encoded >= 1.0 ? 255 : (unsigned char)(encoded * 255.0 + 0.5);
		}
	}
	straight_srgb_ready = true;
}

static DWORD encode_png(unsigned int width, unsigned int height)
{
	if (!straight_srgb_ready)
		prepare_straight_srgb();
	const unsigned int row_bytes = width * 4;
	for (unsigned int y = 0; y < height; ++y) {
		unsigned char *row = encode_pixels + y * (row_bytes + 1);
		row[0] = 0;
		for (unsigned int x = 0; x < row_bytes; x += 4) {
			const unsigned char *pixel = frame_pixels + y * row_bytes + x;
			const unsigned int alpha = pixel[3];
			for (unsigned int c = 0; c < 3; ++c)
				row[x + 1 + c] = straight_srgb[alpha][pixel[c]];
			row[x + 4] = pixel[3];
		}
	}

	memcpy(png, "\x89PNG\r\n\x1a\n", 8);
	write_be32(png + 16, width);
	write_be32(png + 20, height);
	memcpy(png + 24, "\x08\x06\x00\x00\x00", 5);
	finish_chunk(png + 8, "IHDR", 13);
	unsigned long size = sizeof png - 57;
	if (compress2(png + 41, &size, encode_pixels, (row_bytes + 1) * height, 1) != 0)
		return 0;
	finish_chunk(png + 33, "IDAT", size);
	finish_chunk(png + 45 + size, "IEND", 0);
	return (DWORD)(57 + size);
}

struct scene_list {
	obs_data_array_t *items;
	size_t count;
};

static bool add_scene(void *param, obs_source_t *scene)
{
	struct scene_list *list = param;
	const char *id = obs_source_get_uuid(scene);
	const char *name = obs_source_get_name(scene);
	if (id && name && valid_uuid(id) && !obs_source_is_group(scene)) {
		obs_data_t *item = obs_data_create();
		obs_data_set_string(item, "id", id);
		obs_data_set_string(item, "name", name);
		obs_data_array_push_back(list->items, item);
		obs_data_release(item);
		++list->count;
	}
	return list->count < MAX_SCENES;
}

static bool finish_io(HANDLE pipe, OVERLAPPED *io, BOOL immediate, DWORD *count, DWORD timeout)
{
	if (immediate)
		return GetOverlappedResult(pipe, io, count, FALSE);
	if (GetLastError() != ERROR_IO_PENDING)
		return false;
	HANDLE waits[] = {stop_event, io->hEvent};
	if (WaitForMultipleObjects(2, waits, FALSE, timeout) == WAIT_OBJECT_0 + 1)
		return GetOverlappedResult(pipe, io, count, FALSE);
	CancelIoEx(pipe, io);
	GetOverlappedResult(pipe, io, count, TRUE);
	return false;
}

static bool write_pipe(HANDLE pipe, HANDLE ready, const void *data, DWORD size)
{
	OVERLAPPED io = {0};
	io.hEvent = ready;
	DWORD count = 0;
	ResetEvent(ready);
	BOOL immediate = WriteFile(pipe, data, size, NULL, &io);
	return finish_io(pipe, &io, immediate, &count, 1000) && count == size;
}

static void send_payload(HANDLE pipe, HANDLE ready, const void *data, DWORD size)
{
	if (write_pipe(pipe, ready, &size, sizeof size) && size)
		write_pipe(pipe, ready, data, size);
}

static void send_scenes(HANDLE pipe, HANDLE ready)
{
	struct scene_list list = {obs_data_array_create(), 0};
	obs_enum_scenes(add_scene, &list);
	obs_data_t *result = obs_data_create();
	obs_data_set_array(result, "scenes", list.items);
	const char *json = obs_data_get_json(result);
	const size_t size = json ? strlen(json) : 0;
	if (list.count == MAX_SCENES)
		blog(LOG_WARNING, "[FreakShow OBS] Scene list reached the %u-entry limit", MAX_SCENES);
	if (size > MAX_SCENE_JSON)
		blog(LOG_WARNING, "[FreakShow OBS] Scene list exceeds the %u-byte limit (%zu bytes)", MAX_SCENE_JSON, size);
	send_payload(pipe, ready, json, size <= MAX_SCENE_JSON ? (DWORD)size : 0);
	obs_data_release(result);
	obs_data_array_release(list.items);
}

static void send_frame(HANDLE pipe, HANDLE ready, const char *scene)
{
	EnterCriticalSection(&frame_lock);
	memcpy(requested_scene, scene, sizeof requested_scene);
	++requested;
	ResetEvent(frame_event);
	LeaveCriticalSection(&frame_lock);

	HANDLE waits[] = {stop_event, frame_event};
	DWORD size = 0;
	if (WaitForMultipleObjects(2, waits, FALSE, 350) == WAIT_OBJECT_0 + 1) {
		/* Only this worker can enqueue another frame, so pixels stay valid here. */
		if (frame_width && frame_height)
			size = encode_png(frame_width, frame_height);
	}
	send_payload(pipe, ready, png, size);
}

static DWORD WINAPI serve(LPVOID unused)
{
	(void)unused;
	HANDLE ready = CreateEventW(NULL, TRUE, FALSE, NULL);
	if (!ready) {
		blog(LOG_WARNING, "[FreakShow OBS] Could not create pipe I/O event (%lu)", GetLastError());
		return 0;
	}
	SECURITY_ATTRIBUTES access = {sizeof access, pipe_security, FALSE};
	HANDLE pipe = CreateNamedPipeW(PIPE_NAME, PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED | FILE_FLAG_FIRST_PIPE_INSTANCE,
				       PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_REJECT_REMOTE_CLIENTS,
				       1, 65536, 128, 0, &access);
	if (pipe == INVALID_HANDLE_VALUE) {
		blog(LOG_WARNING, "[FreakShow OBS] Could not open named pipe (%lu)", GetLastError());
		CloseHandle(ready);
		return 0;
	}
	blog(LOG_INFO, "[FreakShow OBS] Scene service started");
	while (WaitForSingleObject(stop_event, 0) == WAIT_TIMEOUT) {
		OVERLAPPED io = {0};
		io.hEvent = ready;
		DWORD count = 0;
		ResetEvent(ready);
		BOOL immediate = ConnectNamedPipe(pipe, &io);
		const bool connected = immediate || GetLastError() == ERROR_PIPE_CONNECTED ||
				       finish_io(pipe, &io, FALSE, &count, INFINITE);
		if (!connected) {
			const DWORD connection_error = GetLastError();
			if (WaitForSingleObject(stop_event, 0) != WAIT_TIMEOUT)
				break;
			blog(LOG_WARNING, "[FreakShow OBS] Pipe connection failed (%lu); retrying", connection_error);
			DisconnectNamedPipe(pipe);
			if (WaitForSingleObject(stop_event, 100) != WAIT_TIMEOUT)
				break;
			continue;
		}

		char request[64] = {0};
		ResetEvent(ready);
		immediate = ReadFile(pipe, request, sizeof request - 1, NULL, &io);
		if (finish_io(pipe, &io, immediate, &count, 500)) {
			if (count == 4 && memcmp(request, "LIST", 4) == 0)
				send_scenes(pipe, ready);
			else if (count == 6 + SCENE_ID_LENGTH && memcmp(request, "FRAME ", 6) == 0 &&
				 valid_uuid(request + 6))
				send_frame(pipe, ready, request + 6);
			else
				send_payload(pipe, ready, NULL, 0);
		}
		/* A completed write can still be buffered. Let the reader close first. */
		ResetEvent(ready);
		char unused_byte;
		immediate = ReadFile(pipe, &unused_byte, 1, NULL, &io);
		finish_io(pipe, &io, immediate, &count, 500);
		DisconnectNamedPipe(pipe);
	}
	CloseHandle(pipe);
	CloseHandle(ready);
	return 0;
}

static bool restrict_pipe_to_user(void)
{
	HANDLE token;
	if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token))
		return false;
	DWORD length = 0;
	GetTokenInformation(token, TokenUser, NULL, 0, &length);
	TOKEN_USER *user = malloc(length);
	LPWSTR sid = NULL;
	bool ok = false;
	if (user && GetTokenInformation(token, TokenUser, user, length, &length) &&
	    ConvertSidToStringSidW(user->User.Sid, &sid)) {
		wchar_t descriptor[256];
		swprintf(descriptor, 256, L"D:P(A;;GA;;;%ls)", sid);
		ok = ConvertStringSecurityDescriptorToSecurityDescriptorW(descriptor, SDDL_REVISION_1,
									  &pipe_security, NULL);
		LocalFree(sid);
	}
	free(user);
	CloseHandle(token);
	return ok;
}

bool obs_module_load(void)
{
	if (!restrict_pipe_to_user()) {
		blog(LOG_WARNING, "[FreakShow OBS] Could not secure named pipe");
		return false;
	}
	stop_event = CreateEventW(NULL, TRUE, FALSE, NULL);
	frame_event = CreateEventW(NULL, TRUE, FALSE, NULL);
	if (!stop_event || !frame_event) {
		blog(LOG_WARNING, "[FreakShow OBS] Could not create synchronization events");
		obs_module_unload();
		return false;
	}
	InitializeCriticalSection(&frame_lock);
	frame_lock_initialized = true;
	if (!fs_stream_init()) {
		obs_module_unload();
		return false;
	}
	return true;
}

void obs_module_post_load(void)
{
	if (!frame_lock_initialized)
		return;
	fs_connection_post_load();
	fs_stream_post_load();
	obs_add_tick_callback(fs_stream_tick, NULL);
	stream_tick_registered = true;
	worker = CreateThread(NULL, 0, serve, NULL, 0, NULL);
	if (worker)
		obs_add_tick_callback(capture_tick, NULL);
	else
		blog(LOG_WARNING, "[FreakShow OBS] Could not start scene service thread");
}

void obs_module_unload(void)
{
	if (stream_tick_registered) {
		obs_remove_tick_callback(fs_stream_tick, NULL);
		stream_tick_registered = false;
	}
	fs_stream_shutdown();
	fs_connection_shutdown();
	if (worker) {
		SetEvent(stop_event);
		WaitForSingleObject(worker, INFINITE);
		obs_remove_tick_callback(capture_tick, NULL);
		for (size_t i = 0; i < SHOWING_SLOTS; ++i)
			release_showing(&showing[i]);
		obs_enter_graphics();
		gs_stagesurface_destroy(staging);
		gs_texrender_destroy(render_target);
		obs_leave_graphics();
		staging = NULL;
		render_target = NULL;
		CloseHandle(worker);
		worker = NULL;
	}
	if (frame_lock_initialized) {
		DeleteCriticalSection(&frame_lock);
		frame_lock_initialized = false;
	}
	if (stop_event) {
		CloseHandle(stop_event);
		stop_event = NULL;
	}
	if (frame_event) {
		CloseHandle(frame_event);
		frame_event = NULL;
	}
	if (pipe_security) {
		LocalFree(pipe_security);
		pipe_security = NULL;
	}
}

const char *obs_module_name(void)
{
	return "FreakShow OBS Scene Bridge";
}

const char *obs_module_description(void)
{
	return "Shares transparent OBS scenes with FreakShow using continuous authenticated video and a local compatibility pipe.";
}
