/* SPDX-License-Identifier: GPL-2.0-or-later
 * Exercises the actual plugin against libobs in an isolated process. No OBS
 * application, user profile, graphics device, scene collection or audio opens.
 */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <obs-module.h>
#include <stdio.h>
#ifdef NDEBUG
#undef NDEBUG
#endif
#include <assert.h>

static bool fail_next_event;
static LONG fail_next_connect;
static LONG warning_count;
static HANDLE WINAPI test_create_event(LPSECURITY_ATTRIBUTES access, BOOL manual, BOOL initial, LPCWSTR name)
{
	if (fail_next_event) {
		fail_next_event = false;
		SetLastError(ERROR_NOT_ENOUGH_MEMORY);
		return NULL;
	}
	return CreateEventW(access, manual, initial, name);
}
static BOOL WINAPI test_connect_named_pipe(HANDLE pipe, LPOVERLAPPED io)
{
	if (InterlockedExchange(&fail_next_connect, 0)) {
		SetLastError(ERROR_NO_DATA);
		return FALSE;
	}
	return ConnectNamedPipe(pipe, io);
}

#define CreateEventW test_create_event
#define ConnectNamedPipe test_connect_named_pipe
#define PIPE_NAME L"\\\\.\\pipe\\FreakShow.OBS.NativeTest.v1"
#include "../obs-plugin/freakshow-obs.c"
#include "../obs-plugin/freakshow-connection.c"
#undef CreateEventW
#undef ConnectNamedPipe

extern int uncompress(unsigned char *, unsigned long *, const unsigned char *, unsigned long);

static void quiet_log(int level, const char *format, va_list args, void *param)
{
	(void)format; (void)args; (void)param;
	if (level == LOG_WARNING)
		InterlockedIncrement(&warning_count);
}

static void check_png(void)
{
	/* OBS composites in linear light and stores an sRGB texture. A half-alpha
	 * sRGB gray128 becomes stored gray92, and red255 becomes stored red188. */
	const unsigned char pixels[] = {188, 0, 0, 128, 92, 92, 92, 128, 200, 190, 180, 0, 11, 22, 33, 255};
	/* Readback quantization makes stored gray92 reconstruct to gray127. */
	const unsigned char expected[] = {0, 255, 0, 0, 128, 127, 127, 127, 128, 0, 0, 0, 0, 11, 22, 33, 255};
	memcpy(frame_pixels, pixels, sizeof pixels);
	DWORD length = encode_png(4, 1);
	assert(length > 57);
	assert(memcmp(png, "\x89PNG\r\n\x1a\n", 8) == 0);
	assert(png[19] == 4 && png[23] == 1 && png[24] == 8 && png[25] == 6);
	unsigned char decoded[sizeof expected];
	unsigned long size = sizeof decoded;
	assert(uncompress(decoded, &size, png + 41, length - 57) == 0);
	if (size != sizeof expected || memcmp(decoded, expected, sizeof expected)) {
		for (size_t i = 0; i < size; ++i)
			fprintf(stderr, "%u%s", decoded[i], i + 1 == size ? "\n" : ",");
	}
	assert(size == sizeof expected && memcmp(decoded, expected, sizeof expected) == 0);
	/* Highest supported resolution with incompressible data exercises capacity. */
	unsigned int random = 17;
	for (size_t i = 0; i < sizeof frame_pixels; ++i) {
		random ^= random << 13; random ^= random >> 17; random ^= random << 5;
		frame_pixels[i] = (unsigned char)random;
	}
	assert(encode_png(MAX_WIDTH, MAX_HEIGHT) > 0);
	puts("PNG: transparent / half-alpha / opaque pixels and maximum frame OK");
}

static HANDLE connect_client(void)
{
	for (int i = 0; i < 200; ++i) {
		HANDLE pipe = CreateFileW(PIPE_NAME, GENERIC_READ | GENERIC_WRITE, 0, NULL, OPEN_EXISTING, 0, NULL);
		if (pipe != INVALID_HANDLE_VALUE)
			return pipe;
		Sleep(10);
	}
	assert(!"test pipe did not become available");
	return INVALID_HANDLE_VALUE;
}

static DWORD query(const char *request, char *out, DWORD capacity)
{
	HANDLE pipe = connect_client();
	DWORD count, length;
	assert(WriteFile(pipe, request, (DWORD)strlen(request), &count, NULL));
	assert(ReadFile(pipe, &length, sizeof length, &count, NULL) && count == sizeof length);
	assert(length < capacity);
	DWORD read = 0;
	while (read < length) {
		assert(ReadFile(pipe, out + read, length - read, &count, NULL) && count);
		read += count;
	}
	out[length] = 0;
	CloseHandle(pipe);
	return length;
}

static void check_connection_settings(void)
{
    struct fs_connection_settings identity;
    fs_connection_get(&identity);
    assert(!identity.managed && identity.port == 18084 && identity.name[0]);
    char name[129], address[16];
    assert(normalize_name("  Studio <A> &  ", name) && strcmp(name, "Studio <A> &") == 0);
    assert(!normalize_name("bad\nname", name));
    assert(!normalize_name("", name));
    assert(canonical_ipv4("127.0.0.1", address));
    assert(!canonical_ipv4("127.0.0.1:18084", address));
    obs_data_t *data = obs_data_create();
    obs_data_set_string(data, "name", "Studio Test");
    obs_data_set_string(data, "bindAddress", "127.0.0.1");
    obs_data_set_int(data, "port", 18123);
    assert(candidate(data, &identity) == ERR_NONE && identity.port == 18123);
    obs_data_set_int(data, "port", 65536);
    assert(candidate(data, &identity) != ERR_NONE);
    obs_data_set_int(data, "port", 18123);
    obs_data_set_string(data, "bindAddress", "203.0.113.77");
    assert(candidate(data, &identity) != ERR_NONE);
    obs_data_release(data);
    obs_properties_t *properties=source_properties(NULL);assert(properties);
    assert(obs_properties_get_flags(properties)&OBS_PROPERTIES_DEFER_UPDATE);
    obs_property_t *port_field=obs_properties_get(properties,"port");
    assert(port_field&&obs_property_int_min(port_field)==1024&&obs_property_int_max(port_field)==65535);
    obs_property_t *bind_field=obs_properties_get(properties,"bindAddress");assert(bind_field);
    bool loopback_found=false,all_found=false;
    for(size_t i=0;i<obs_property_list_item_count(bind_field);i++){
        const char *address=obs_property_list_item_string(bind_field,i);
        loopback_found=loopback_found||strcmp(address,"127.0.0.1")==0;
        all_found=all_found||strcmp(address,"0.0.0.0")==0;
    }
    assert(loopback_found&&all_found);obs_properties_destroy(properties);
    puts("OBS connection identity: local defaults, UTF-8 name/IPv4/port validation passed; no frontend/config touched");
}

int main(void)
{
	base_set_log_handler(quiet_log, NULL);
	/* Resolve the actual delivered DLL and its runtime imports as well. */
	HMODULE built_plugin = LoadLibraryW(L"freakshow-obs.dll");
	assert(built_plugin);
	FARPROC version_address = GetProcAddress(built_plugin, "obs_module_ver");
	assert(version_address);
	uint32_t (*plugin_version)(void);
	memcpy(&plugin_version, &version_address, sizeof plugin_version);
	assert(plugin_version() == LIBOBS_API_VER);
	FreeLibrary(built_plugin);
	puts("Built DLL: runtime imports resolved and OBS API version matches SDK");
	check_png();
	assert(valid_uuid("59b50a58-1273-4099-bd8d-f55a4aa2871a"));
	assert(!valid_uuid("../other"));
	assert(!valid_uuid("59b50a58-1273-4099-bd8d-f55a4aa2871z"));

	/* A failed OS resource allocation must fail plugin loading and clean up. */
	fail_next_event = true;
	assert(!obs_module_load());
	obs_module_unload();
	assert(obs_startup("en-US", NULL, NULL));
	check_connection_settings();
	obs_scene_t *scene = obs_scene_create("Native test scene \"quoted\" \xe2\x9c\x93");
	assert(scene);
	const char *id = obs_source_get_uuid(obs_scene_get_source(scene));
	assert(id && valid_uuid(id));
	/* Worker initialization failures must leave an observable diagnostic. */
	assert(obs_module_load());
	LONG previous_warnings = InterlockedCompareExchange(&warning_count, 0, 0);
	fail_next_event = true;
	obs_module_post_load();
	assert(WaitForSingleObject(worker, 1000) == WAIT_OBJECT_0);
	assert(InterlockedCompareExchange(&warning_count, 0, 0) > previous_warnings);
	obs_module_unload();
	/* A transient connect error must not kill the worker permanently. */
	assert(obs_module_load());
	InterlockedExchange(&fail_next_connect, 1);
	obs_module_post_load();

	char response[MAX_SCENE_JSON + 1];
	assert(query("LIST", response, sizeof response) > 0);
	assert(strstr(response, id) && strstr(response, "Native test scene") && strstr(response, "\\\"quoted\\\""));
	/* Oversized JSON must be diagnosed, not silently reported as no data. */
	obs_scene_t *large_scenes[260];
	char large_name[1200];
	for (size_t i = 0; i < sizeof large_scenes / sizeof large_scenes[0]; ++i) {
		memset(large_name, 'x', sizeof large_name - 1);
		large_name[sizeof large_name - 1] = 0;
		snprintf(large_name, 20, "oversize scene %03u", (unsigned int)i);
		large_name[strlen(large_name)] = ' ';
		large_scenes[i] = obs_scene_create(large_name);
		assert(large_scenes[i]);
	}
	previous_warnings = InterlockedCompareExchange(&warning_count, 0, 0);
	assert(query("LIST", response, sizeof response) == 0);
	assert(InterlockedCompareExchange(&warning_count, 0, 0) > previous_warnings);
	for (size_t i = 0; i < sizeof large_scenes / sizeof large_scenes[0]; ++i) {
		obs_source_remove(obs_scene_get_source(large_scenes[i]));
		obs_scene_release(large_scenes[i]);
	}
	assert(query("FRAME ../other", response, sizeof response) == 0);
	assert(query("UNKNOWN", response, sizeof response) == 0);
	char frame_request[64];
	snprintf(frame_request, sizeof frame_request, "FRAME %s", id);
	ULONGLONG started = GetTickCount64();
	/* No graphics loop is started: a frame must time out instead of hanging. */
	assert(query(frame_request, response, sizeof response) == 0);
	assert(GetTickCount64() - started < 1500);
	assert(query("LIST", response, sizeof response) > 0);
	/* A client that abandons its request must not block subsequent clients. */
	HANDLE abandoned = connect_client();
	CloseHandle(abandoned);
	assert(query("LIST", response, sizeof response) > 0);
	/* A connected but silent client must not prevent bounded unload. */
	abandoned = connect_client();
	started = GetTickCount64();
	obs_module_unload();
	assert(GetTickCount64() - started < 1500);
	CloseHandle(abandoned);
	obs_source_remove(obs_scene_get_source(scene));
	obs_scene_release(scene);
	obs_shutdown();
	puts("Named pipe: LIST / escaped names / invalid requests / frame timeout / abandoned client / bounded unload OK");
	puts("Worker failure diagnostic / transient connect recovery / oversized scene list diagnostic OK");
	return 0;
}
