/* SPDX-License-Identifier: GPL-2.0-or-later */
#ifndef FREAKSHOW_CONNECTION_H
#define FREAKSHOW_CONNECTION_H

#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Identity and image channel of this OBS. name is UTF-8 (max 128 bytes), bind_address a
 * dotted IPv4 string. managed is true only when the plugin is loaded by OBS
 * (obs_current_module() != NULL); isolated native tests get managed=false plus defaults
 * (computer name, 127.0.0.1, 18084) and never touch the frontend or the config file. */
struct fs_connection_settings {
	bool managed;
	char name[129];
	char bind_address[64];
	unsigned short port;
};

/* Call from obs_module_post_load. Loads the config, registers the private settings source
 * once and adds Tools > FreakShow connection. Does nothing when managed is false. */
void fs_connection_post_load(void);

/* Call from obs_module_unload. Releases the private source. Safe without post_load. */
void fs_connection_shutdown(void);

/* Thread-safe snapshot of the current settings. Never blocks on the OBS UI. */
void fs_connection_get(struct fs_connection_settings *out);

#ifdef __cplusplus
}
#endif

#endif
