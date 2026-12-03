/* SPDX-License-Identifier: GPL-2.0-or-later
 * Real D3D11 -> scene -> delivered plugin DLL -> Windows pipe -> PNG test.
 * Own libobs instance and synthetic sources only. No OBS application/profile.
 */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <obs-module.h>
#include <graphics/vec4.h>
#include <graphics/vec2.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef NDEBUG
#undef NDEBUG
#endif
#include <assert.h>

#ifndef TEST_PIPE
#define TEST_PIPE L"\\\\.\\pipe\\FreakShow.OBS.v1"
#endif
#define LIMIT (960 * 540 * 4 + 16384)
extern int uncompress(unsigned char *, unsigned long *, const unsigned char *, unsigned long);
static unsigned char response[LIMIT], decoded[960 * 540 * 4 + 540];
static LONG phase;
static LONG logged_errors;

static void test_log(int level, const char *format, va_list args, void *param)
{
	(void)param;
	if (level <= LOG_ERROR)
		InterlockedIncrement(&logged_errors);
	/* Do not persist hardware/account inventory. Keep graphics failures useful. */
	if (level <= LOG_WARNING) {
		vfprintf(stderr, format, args);
		fputc('\n', stderr);
	}
}

struct fixture { bool green, gray; };
static const char *fixture_name(void *unused) { (void)unused; return "GPU test solid"; }
static void *fixture_create(obs_data_t *settings, obs_source_t *source)
{
	(void)source;
	struct fixture *fixture = calloc(1, sizeof *fixture);
	if (fixture) {
		fixture->green = obs_data_get_bool(settings, "green");
		fixture->gray = obs_data_get_bool(settings, "gray");
	}
	return fixture;
}
static void fixture_destroy(void *data) { free(data); }
static uint32_t fixture_width(void *data) { (void)data; return 640; }
static uint32_t fixture_height(void *data) { (void)data; return 360; }
static void fixture_draw(void *data, gs_effect_t *unused)
{
	(void)unused;
	const struct fixture *fixture = data;
	struct vec4 color;
	if (fixture->gray)
		vec4_set(&color, 0.2158605001f, 0.2158605001f, 0.2158605001f, 128.0f / 255.0f);
	else if (fixture->green)
		vec4_set(&color, 0, 1, 0, 1);
	else if (InterlockedCompareExchange(&phase, 0, 0))
		vec4_set(&color, 0, 0, 1, 0.5f);
	else
		vec4_set(&color, 1, 0, 0, 0.5f);
	gs_effect_t *effect = obs_get_base_effect(OBS_EFFECT_SOLID);
	/* Match the sRGB/linear-alpha path of OBS 33's actual color source. */
	const bool previous_srgb = gs_framebuffer_srgb_enabled();
	gs_enable_framebuffer_srgb(true);
	gs_effect_set_vec4(gs_effect_get_param_by_name(effect, "color"), &color);
	while (gs_effect_loop(effect, "Solid"))
		gs_draw_sprite(NULL, 0, 640, 360);
	gs_enable_framebuffer_srgb(previous_srgb);
}

static DWORD query(const char *request)
{
	HANDLE pipe = INVALID_HANDLE_VALUE;
	for (int i = 0; i < 200; ++i) {
		pipe = CreateFileW(TEST_PIPE, GENERIC_READ | GENERIC_WRITE, 0, NULL, OPEN_EXISTING, 0, NULL);
		if (pipe != INVALID_HANDLE_VALUE)
			break;
		Sleep(10);
	}
	assert(pipe != INVALID_HANDLE_VALUE);
	ULONG server = 0;
	assert(GetNamedPipeServerProcessId(pipe, &server) && server == GetCurrentProcessId());
	DWORD count = 0, length = 0;
	assert(WriteFile(pipe, request, (DWORD)strlen(request), &count, NULL));
	assert(ReadFile(pipe, &length, sizeof length, &count, NULL) && count == sizeof length);
	assert(length < sizeof response);
	for (DWORD received = 0; received < length;) {
		assert(ReadFile(pipe, response + received, length - received, &count, NULL) && count);
		received += count;
	}
	response[length] = 0;
	CloseHandle(pipe);
	return length;
}

static unsigned int be32(const unsigned char *p)
{
	return (unsigned int)p[0] << 24 | (unsigned int)p[1] << 16 | (unsigned int)p[2] << 8 | p[3];
}

static bool near_pixel(unsigned int x, unsigned int y, const unsigned char expected[4])
{
	const unsigned char *pixel = decoded + y * (960 * 4 + 1) + 1 + x * 4;
	for (unsigned int c = 0; c < 4; ++c)
		if (abs((int)pixel[c] - expected[c]) > 1)
			return false;
	return true;
}

static DWORD capture(const char *id, bool blue)
{
	char command[64];
	snprintf(command, sizeof command, "FRAME %s", id);
	const unsigned char color[] = {blue ? 0 : 255, 0, blue ? 255 : 0, 128};
	const unsigned char green[] = {0, 255, 0, 255};
	const unsigned char gray[] = {128, 128, 128, 128};
	const unsigned char transparent[] = {0, 0, 0, 0};
	DWORD length = 0;
	for (int attempt = 0; attempt < 30; ++attempt) {
		length = query(command);
		if (!length) { Sleep(40); continue; }
		assert(length > 57 && memcmp(response, "\x89PNG\r\n\x1a\n", 8) == 0);
		assert(be32(response + 16) == 960 && be32(response + 20) == 540);
		assert(response[24] == 8 && response[25] == 6);
		assert(be32(response + 33) == length - 57 && memcmp(response + 37, "IDAT", 4) == 0);
		unsigned long count = sizeof decoded;
		assert(uncompress(decoded, &count, response + 41, length - 57) == 0 && count == sizeof decoded);
		for (unsigned int y = 0; y < 540; ++y)
			assert(decoded[y * (960 * 4 + 1)] == 0);
		if (near_pixel(100, 100, color) && near_pixel(600, 350, green) && near_pixel(600, 100, gray) && near_pixel(900, 500, transparent)) {
			printf("GPU frame %s: 960x540, RGBA color/sRGB-gray/half-alpha/opaque/transparent samples match (attempt %d)\n",
			       blue ? "blue" : "red", attempt + 1);
			return length;
		}
		Sleep(40);
	}
	const unsigned char *p = decoded + 100 * (960 * 4 + 1) + 1 + 100 * 4;
	fprintf(stderr, "GPU mismatch: sampled RGBA=%u,%u,%u,%u\n", p[0], p[1], p[2], p[3]);
	p = decoded + 100 * (960 * 4 + 1) + 1 + 600 * 4;
	fprintf(stderr, "GPU gray sample: RGBA=%u,%u,%u,%u, expected128,128,128,128\n", p[0], p[1], p[2], p[3]);
	assert(!"expected scene pixels did not arrive");
	return 0;
}

static void save_png(const char *name, DWORD length)
{
	FILE *file = fopen(name, "wb");
	assert(file && fwrite(response, 1, length, file) == length);
	fclose(file);
}

static void drain_task(void *unused) { (void)unused; }

struct poll_context { char command[64]; LONG stop, frames; HANDLE issued; };
static DWORD WINAPI poll_during_shutdown(LPVOID param)
{
	struct poll_context *context = param;
	while (!InterlockedCompareExchange(&context->stop, 0, 0)) {
		HANDLE pipe = CreateFileW(TEST_PIPE, GENERIC_READ | GENERIC_WRITE, 0, NULL, OPEN_EXISTING, 0, NULL);
		if (pipe == INVALID_HANDLE_VALUE) { Sleep(1); continue; }
		ULONG server = 0;
		assert(GetNamedPipeServerProcessId(pipe, &server) && server == GetCurrentProcessId());
		DWORD count = 0, length = 0;
		if (WriteFile(pipe, context->command, (DWORD)strlen(context->command), &count, NULL)) {
			SetEvent(context->issued);
			if (ReadFile(pipe, &length, sizeof length, &count, NULL) && count == sizeof length) {
				assert(length < LIMIT);
				DWORD received = 0;
				unsigned char block[4096];
				while (received < length) {
					DWORD remaining = length - received;
					if (!ReadFile(pipe, block, remaining < sizeof block ? remaining : sizeof block, &count, NULL) || !count)
						break;
					received += count;
				}
				if (length && received == length)
					InterlockedIncrement(&context->frames);
			}
		}
		CloseHandle(pipe);
	}
	return 0;
}

int main(int argc, char **argv)
{
	assert(argc == 3); /* D3D11 library path and data/libobs path */
	/* A foreign server must never receive test requests or expose its scenes. */
	SetLastError(0);
	assert(!WaitNamedPipeW(TEST_PIPE, 1) && GetLastError() == ERROR_FILE_NOT_FOUND);
	base_set_log_handler(test_log, NULL);
	assert(obs_startup("en-US", NULL, NULL));
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"
	obs_add_data_path(argv[2]);
#pragma GCC diagnostic pop
	struct obs_video_info video = {
		.graphics_module = argv[1], .fps_num = 30, .fps_den = 1,
		.base_width = 1920, .base_height = 1080, .output_width = 1280, .output_height = 720,
		.output_format = VIDEO_FORMAT_RGBA, .adapter = 0, .gpu_conversion = false,
		.colorspace = VIDEO_CS_709, .range = VIDEO_RANGE_FULL, .scale_type = OBS_SCALE_BILINEAR,
	};
	int video_result = obs_reset_video(&video);
	printf("D3D11 obs_reset_video returned %d\n", video_result);
	assert(video_result == OBS_VIDEO_SUCCESS);
	obs_enter_graphics();
	assert(gs_get_device_type() == GS_DEVICE_DIRECT3D_11);
	obs_leave_graphics();
	struct obs_source_info fixture_info = {
		.id = "freakshow-gpu-test-fixture", .type = OBS_SOURCE_TYPE_INPUT,
		.output_flags = OBS_SOURCE_VIDEO | OBS_SOURCE_CUSTOM_DRAW | OBS_SOURCE_SRGB,
		.get_name = fixture_name, .create = fixture_create, .destroy = fixture_destroy,
		.get_width = fixture_width, .get_height = fixture_height, .video_render = fixture_draw,
	};
	obs_register_source(&fixture_info);
	obs_scene_t *sentinel = obs_scene_create("GPU test program sentinel");
	obs_scene_t *scene = obs_scene_create("GPU test transparent scene");
	assert(sentinel && scene);
	obs_set_output_source(0, obs_scene_get_source(sentinel));
	obs_source_t *red = obs_source_create(fixture_info.id, "GPU test red to blue", NULL, NULL);
	obs_data_t *settings = obs_data_create();
	obs_data_set_bool(settings, "green", true);
	obs_source_t *green = obs_source_create(fixture_info.id, "GPU test green", settings, NULL);
	obs_data_set_bool(settings, "green", false);
	obs_data_set_bool(settings, "gray", true);
	obs_source_t *gray = obs_source_create(fixture_info.id, "GPU test gray", settings, NULL);
	obs_data_release(settings);
	assert(red && green && gray);
	obs_sceneitem_t *red_item = obs_scene_add(scene, red);
	obs_sceneitem_t *green_item = obs_scene_add(scene, green);
	obs_sceneitem_t *gray_item = obs_scene_add(scene, gray);
	assert(red_item && green_item && gray_item);
	struct vec2 red_position, green_position;
	vec2_set(&red_position, 64, 64);
	vec2_set(&green_position, 960, 540);
	obs_sceneitem_set_pos(red_item, &red_position);
	obs_sceneitem_set_pos(green_item, &green_position);
	struct vec2 gray_position;
	vec2_set(&gray_position, 960, 64);
	obs_sceneitem_set_pos(gray_item, &gray_position);

	obs_module_t *plugin = NULL;
	assert(obs_open_module(&plugin, "freakshow-obs.dll", ".") == MODULE_SUCCESS);
	assert(plugin && obs_init_module(plugin));
	obs_post_load_modules();
	puts("Delivered plugin loaded and initialized by the real libobs module loader");
	assert(query("LIST") > 0);
	const char *id = obs_source_get_uuid(obs_scene_get_source(scene));
	assert(strstr((const char *)response, id));
	DWORD length = capture(id, false);
	save_png("gpu-test-red.png", length);
	InterlockedExchange(&phase, 1);
	length = capture(id, true);
	save_png("gpu-test-blue.png", length);
	obs_source_t *current = obs_get_output_source(0);
	assert(current == obs_scene_get_source(sentinel));
	obs_source_release(current);
	puts("GPU scene captured while program sentinel remained selected; live color change arrived through delivered DLL and owned pipe");
	struct poll_context polling = {0};
	snprintf(polling.command, sizeof polling.command, "FRAME %s", id);
	polling.issued = CreateEventW(NULL, TRUE, FALSE, NULL);
	assert(polling.issued);
	obs_set_output_source(0, NULL);
	/* Remove frontend/canvas ownership while the plugin still holds a showing
	 * reference. This models scene removal and the critical shutdown lifetime. */
	obs_source_remove(obs_scene_get_source(scene));
	obs_source_remove(obs_scene_get_source(sentinel));
	obs_source_release(red); obs_source_release(green); obs_source_release(gray);
	obs_scene_release(scene); obs_scene_release(sentinel);
	/* With no audio device, obs_wait_for_destroy_queue deliberately returns
	 * false. Drain the two running queues explicitly before core shutdown. */
	obs_queue_task(OBS_TASK_GRAPHICS, drain_task, NULL, true);
	obs_queue_task(OBS_TASK_DESTROY, drain_task, NULL, true);
	HANDLE poller = CreateThread(NULL, 0, poll_during_shutdown, &polling, 0, NULL);
	assert(poller && WaitForSingleObject(polling.issued, 1000) == WAIT_OBJECT_0);
	for (int i = 0; i < 100 && !InterlockedCompareExchange(&polling.frames, 0, 0); ++i)
		Sleep(5);
	assert(InterlockedCompareExchange(&polling.frames, 0, 0) > 0);
	ULONGLONG shutdown_started = GetTickCount64();
	/* Real core order: stop_video -> module unload -> source and graphics free. */
	obs_shutdown();
	assert(GetTickCount64() - shutdown_started < 2000);
	InterlockedExchange(&polling.stop, 1);
	assert(WaitForSingleObject(poller, 1000) == WAIT_OBJECT_0);
	CloseHandle(poller); CloseHandle(polling.issued);
	printf("Actual obs_shutdown during active frame polling completed in %llu ms; retained scene released safely\n",
	       (unsigned long long)(GetTickCount64() - shutdown_started));
	assert(InterlockedCompareExchange(&logged_errors, 0, 0) == 0);
	puts("GPU integration completed and isolated libobs instance shut down cleanly");
	return 0;
}
