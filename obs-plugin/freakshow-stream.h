/* SPDX-License-Identifier: GPL-2.0-or-later */
#ifndef FREAKSHOW_STREAM_H
#define FREAKSHOW_STREAM_H

#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/* FSV2 packet limits (header + JPEG + optional zlib alpha). */
#define FS_STREAM_HEADER_SIZE 64u
#define FS_STREAM_MAX_WIDTH 3840u
#define FS_STREAM_MAX_HEIGHT 2160u
#define FS_STREAM_MAX_PIXELS 8294400u
#define FS_STREAM_MAX_JPEG (32u * 1024u * 1024u)
#define FS_STREAM_MAX_ALPHA (9u * 1024u * 1024u)

/* Call from obs_module_load. Prepares locks only; no socket, thread or OBS call. */
bool fs_stream_init(void);

/* Call from obs_module_post_load. Registers the FreakShow vendor request ConfigureTransport
 * with obs-websocket. The network listener stays off until that request enables it. */
void fs_stream_post_load(void);

/* Register with obs_add_tick_callback. Runs on the OBS graphics thread. */
void fs_stream_tick(void *param, float seconds);

/* Call from obs_module_unload after obs_remove_tick_callback(fs_stream_tick, ...).
 * Stops the listener, joins all threads and releases scenes and GPU objects. */
void fs_stream_shutdown(void);

/* Test helper: encodes one packet exactly like the live worker.
 * rgba: tightly packed width*height*4 bytes as read back from an OBS GS_RGBA surface
 * (sRGB-encoded, premultiplied alpha). On success *packet is a malloc'ed block of
 * *packet_size bytes (header + JPEG + optional zlib alpha); release it with
 * fs_stream_free_for_test. quality is 1..100. */
bool fs_stream_encode_for_test(const unsigned char *rgba, unsigned int width, unsigned int height, unsigned int quality,
			       unsigned int fps, unsigned int sequence, unsigned long long capture_ns,
			       unsigned long long epoch, unsigned char **packet, size_t *packet_size);
void fs_stream_free_for_test(void *packet);

#ifdef __cplusplus
}
#endif

#endif
