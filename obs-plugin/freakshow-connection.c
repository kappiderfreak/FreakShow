/* SPDX-License-Identifier: GPL-2.0-or-later */
#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <ws2tcpip.h>
#include <iphlpapi.h>
#include <windows.h>
#include <obs-module.h>
#include <sys/stat.h>
#include <util/platform.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "freakshow-connection.h"

#define SOURCE_ID "freakshow_connection_settings"
#define CONFIG_FILE "connection.json"
#define DEFAULT_BIND "127.0.0.1"
#define DEFAULT_PORT 18084
#define MIN_PORT 1024
#define MAX_PORT 65535
#define MAX_NAME_BYTES 128
#define MAX_ADDRESSES 32
#define ERROR_TEXT_SIZE 384

/* Provided by obs-frontend-api.dll. Only called when managed (a real OBS process). */
extern void obs_frontend_add_tools_menu_item(const char *name, void (*callback)(void *), void *private_data);
extern void obs_frontend_open_source_properties(obs_source_t *source);

enum message {
	MSG_MENU,
	MSG_NAME,
	MSG_BIND,
	MSG_PORT,
	MSG_HELP_TITLE,
	MSG_ERROR_TITLE,
	MSG_HELP,
	MSG_ERR_NAME,
	MSG_ERR_BIND,
	MSG_ERR_FOREIGN,
	MSG_ERR_PORT,
	MSG_ERR_SAVE,
	MSG_WARN_FALLBACK,
	MSG_LOOPBACK,
	MSG_ALL_INTERFACES,
	MSG_UNAVAILABLE,
	MSG_COUNT
};

enum field_error { ERR_NONE, ERR_NAME, ERR_BIND, ERR_FOREIGN, ERR_PORT, ERR_SAVE };

/* German (default), English, Spanish. Selected through obs_get_locale(). */
static const char *const texts[MSG_COUNT][3] = {
	[MSG_MENU] = {"FreakShow-Verbindung", "FreakShow connection", "Conexión de FreakShow"},
	[MSG_NAME] = {"Name dieses OBS", "Name of this OBS", "Nombre de este OBS"},
	[MSG_BIND] = {"Lokale IP-Adresse für den Bildkanal", "Local IP address for the image channel",
		      "Dirección IP local para el canal de imagen"},
	[MSG_PORT] = {"Bild-Port (1024-65535)", "Image port (1024-65535)", "Puerto de imagen (1024-65535)"},
	[MSG_HELP_TITLE] = {"Hilfe", "Help", "Ayuda"},
	[MSG_ERROR_TITLE] = {"Fehler", "Error", "Error"},
	[MSG_HELP] =
		{"Diese Einstellungen gelten nur für dieses OBS. Der Name hilft FreakShow, mehrere eigenständige "
		 "OBS-Installationen (z. B. auf verschiedenen Rechnern) zu unterscheiden. Die lokale IP-Adresse und "
		 "der Bild-Port gehören zum eigenständigen Bildkanal des FreakShow-Plugins, über den FreakShow die "
		 "Szenenbilder genau dieses OBS abholt. Das ist nicht der OBS-WebSocket-Steuerport: Dieser bleibt im "
		 "vorhandenen OBS-WebSocket-Dialog (Werkzeuge > WebSocket-Servereinstellungen) und wird in FreakShow "
		 "als Ziel eingetragen. FreakShow verwendet nur die dort ausgewählte Verbindung. Änderungen gelten "
		 "ab der nächsten FreakShow-Verbindung; danach in FreakShow speichern bzw. verbinden. Stream, "
		 "Aufnahme und Szenen werden nicht verändert, Passwörter werden hier nicht gespeichert.",
		 "These settings apply to this OBS only. The name helps FreakShow tell several standalone OBS "
		 "installations apart (for example on different computers). The local IP address and the image port "
		 "belong to the standalone image channel of the FreakShow plugin, through which FreakShow fetches the "
		 "scene images of exactly this OBS. This is not the OBS WebSocket control port: that one stays in the "
		 "existing OBS WebSocket dialog (Tools > WebSocket Server Settings) and is entered in FreakShow as "
		 "the target. FreakShow only uses the connection selected there. Changes apply from the next "
		 "FreakShow connection; then save or connect in FreakShow. Stream, recording and scenes are not "
		 "changed, and no passwords are stored here.",
		 "Estos ajustes solo se aplican a este OBS. El nombre ayuda a FreakShow a distinguir varias "
		 "instalaciones independientes de OBS (por ejemplo en distintos equipos). La dirección IP local y el "
		 "puerto de imagen pertenecen al canal de imagen independiente del plugin de FreakShow, por el que "
		 "FreakShow obtiene las imágenes de escena de este OBS. No es el puerto de control de OBS WebSocket: "
		 "ese sigue en el diálogo existente de OBS WebSocket (Herramientas > Ajustes del servidor WebSocket) "
		 "y se indica en FreakShow como destino. FreakShow solo usa la conexión seleccionada allí. Los "
		 "cambios se aplican desde la siguiente conexión de FreakShow; después guarda o conecta en FreakShow. "
		 "No se modifican la transmisión, la grabación ni las escenas, y aquí no se guardan contraseñas."},
	[MSG_ERR_NAME] = {"Der Name muss 1 bis 128 Byte (UTF-8) lang sein und darf keine Steuerzeichen enthalten. "
			  "Es wurde nichts gespeichert, die bisherigen Einstellungen bleiben aktiv.",
			  "The name must be 1 to 128 bytes (UTF-8) long and must not contain control characters. "
			  "Nothing was saved; the previous settings stay active.",
			  "El nombre debe tener de 1 a 128 bytes (UTF-8) y no puede contener caracteres de control. "
			  "No se guardó nada; se mantienen los ajustes anteriores."},
	[MSG_ERR_BIND] = {"Ungültige IPv4-Adresse. Es wurde nichts gespeichert, die bisherigen Einstellungen "
			  "bleiben aktiv.",
			  "Invalid IPv4 address. Nothing was saved; the previous settings stay active.",
			  "Dirección IPv4 no válida. No se guardó nada; se mantienen los ajustes anteriores."},
	[MSG_ERR_FOREIGN] = {"Diese IP-Adresse gehört nicht zu diesem Rechner. Es wurde nichts gespeichert, die "
			     "bisherigen Einstellungen bleiben aktiv.",
			     "This IP address does not belong to this computer. Nothing was saved; the previous "
			     "settings stay active.",
			     "Esta dirección IP no pertenece a este equipo. No se guardó nada; se mantienen los "
			     "ajustes anteriores."},
	[MSG_ERR_PORT] = {"Der Bild-Port muss zwischen 1024 und 65535 liegen. Es wurde nichts gespeichert, die "
			  "bisherigen Einstellungen bleiben aktiv.",
			  "The image port must be between 1024 and 65535. Nothing was saved; the previous settings "
			  "stay active.",
			  "El puerto de imagen debe estar entre 1024 y 65535. No se guardó nada; se mantienen los "
			  "ajustes anteriores."},
	[MSG_ERR_SAVE] = {"Die Einstellungen konnten nicht gespeichert werden. Die bisherige Konfiguration bleibt "
			  "aktiv.",
			  "The settings could not be saved. The previous configuration stays active.",
			  "No se pudieron guardar los ajustes. Se mantiene la configuración anterior."},
	[MSG_WARN_FALLBACK] = {"Die gespeicherte IP-Adresse gehört nicht mehr zu diesem Rechner, deshalb wird "
			       "vorübergehend 127.0.0.1 verwendet. Gespeichert war:",
			       "The saved IP address no longer belongs to this computer, so 127.0.0.1 is used for "
			       "now. Saved value:",
			       "La dirección IP guardada ya no pertenece a este equipo, por eso se usa 127.0.0.1 "
			       "temporalmente. Valor guardado:"},
	[MSG_LOOPBACK] = {"nur dieser Rechner", "this computer only", "solo este equipo"},
	[MSG_ALL_INTERFACES] = {"alle IPv4-Schnittstellen", "all IPv4 interfaces", "todas las interfaces IPv4"},
	[MSG_UNAVAILABLE] = {"nicht mehr verfügbar", "no longer available", "ya no disponible"},
};

struct address_entry {
	char ip[16];
	char label[96];
};

static SRWLOCK lock = SRWLOCK_INIT;
static struct fs_connection_settings current; /* guarded by lock */
static bool loaded;                           /* guarded by lock */
static char last_error[ERROR_TEXT_SIZE];      /* guarded by lock */

/* UI state, only touched on the OBS UI thread (post_load, menu, source callbacks, unload). */
static obs_source_t *ui_source;
static bool ui_ready;
static bool ui_refreshing;
static bool source_registered;
static bool menu_added;

static const char *tr(enum message id)
{
	const char *locale = obs_get_locale();
	int language = 0;
	if (locale && locale[0] == 'e' && locale[1] == 'n')
		language = 1;
	else if (locale && locale[0] == 'e' && locale[1] == 's')
		language = 2;
	return texts[id][language];
}

static void copy_text(char *destination, size_t capacity, const char *source)
{
	snprintf(destination, capacity, "%s", source ? source : "");
}

static bool valid_utf8(const unsigned char *s, size_t length)
{
	size_t i = 0;
	while (i < length) {
		unsigned char c = s[i];
		unsigned long cp;
		size_t extra;
		if (c < 0x80) {
			if (c < 0x20 || c == 0x7f)
				return false;
			++i;
			continue;
		}
		if (c >= 0xc2 && c <= 0xdf) {
			extra = 1;
			cp = c & 0x1fu;
		} else if ((c & 0xf0) == 0xe0) {
			extra = 2;
			cp = c & 0x0fu;
		} else if (c >= 0xf0 && c <= 0xf4) {
			extra = 3;
			cp = c & 0x07u;
		} else {
			return false;
		}
		if (extra > length - i - 1)
			return false;
		for (size_t k = 1; k <= extra; ++k) {
			if ((s[i + k] & 0xc0) != 0x80)
				return false;
			cp = (cp << 6) | (s[i + k] & 0x3fu);
		}
		if ((extra == 2 && cp < 0x800) || (extra == 3 && (cp < 0x10000 || cp > 0x10ffff)))
			return false;
		if ((cp >= 0xd800 && cp <= 0xdfff) || (cp >= 0x80 && cp <= 0x9f))
			return false;
		i += extra + 1;
	}
	return true;
}

/* Trims spaces, requires 1..128 bytes of valid UTF-8 without control characters. */
static bool normalize_name(const char *text, char *out)
{
	if (!text)
		return false;
	while (*text == ' ')
		++text;
	size_t length = strlen(text);
	while (length > 0 && text[length - 1] == ' ')
		--length;
	if (length == 0 || length > MAX_NAME_BYTES || !valid_utf8((const unsigned char *)text, length))
		return false;
	memcpy(out, text, length);
	out[length] = '\0';
	return true;
}

/* Strict dotted quad: four decimal parts 0..255, no leading zeros, nothing else. */
static bool canonical_ipv4(const char *text, char *out)
{
	unsigned int parts[4];
	size_t i = 0;
	if (!text)
		return false;
	for (int part = 0; part < 4; ++part) {
		size_t digits = 0;
		unsigned int value = 0;
		while (text[i] >= '0' && text[i] <= '9') {
			value = value * 10 + (unsigned int)(text[i] - '0');
			++digits;
			++i;
			if (digits > 3)
				return false;
		}
		if (digits == 0 || value > 255 || (digits > 1 && text[i - digits] == '0'))
			return false;
		parts[part] = value;
		if (part < 3) {
			if (text[i] != '.')
				return false;
			++i;
		}
	}
	if (text[i] != '\0')
		return false;
	snprintf(out, 16, "%u.%u.%u.%u", parts[0], parts[1], parts[2], parts[3]);
	return true;
}

static void default_name(char *out)
{
	wchar_t wide[MAX_COMPUTERNAME_LENGTH + 1];
	DWORD size = (DWORD)(sizeof(wide) / sizeof(wide[0]));
	char utf8[MAX_NAME_BYTES + 1];
	if (GetComputerNameW(wide, &size) &&
	    WideCharToMultiByte(CP_UTF8, 0, wide, -1, utf8, (int)sizeof(utf8), NULL, NULL) > 0 &&
	    normalize_name(utf8, out))
		return;
	copy_text(out, MAX_NAME_BYTES + 1, "OBS");
}

/* Running IPv4 unicast addresses of this computer, without loopback. Frees the adapter list. */
static size_t list_addresses(struct address_entry *out, size_t capacity)
{
	const ULONG flags = GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST | GAA_FLAG_SKIP_DNS_SERVER;
	IP_ADAPTER_ADDRESSES *buffer = NULL;
	ULONG size = 15000;
	ULONG result = ERROR_BUFFER_OVERFLOW;
	size_t count = 0;

	for (int attempt = 0; attempt < 4 && result == ERROR_BUFFER_OVERFLOW; ++attempt) {
		free(buffer);
		buffer = malloc(size);
		if (!buffer)
			return 0;
		result = GetAdaptersAddresses(AF_INET, flags, NULL, buffer, &size);
	}
	if (result != NO_ERROR) {
		free(buffer);
		return 0;
	}
	for (IP_ADAPTER_ADDRESSES *adapter = buffer; adapter && count < capacity; adapter = adapter->Next) {
		if (adapter->OperStatus != IfOperStatusUp || adapter->IfType == IF_TYPE_SOFTWARE_LOOPBACK)
			continue;
		for (IP_ADAPTER_UNICAST_ADDRESS *unicast = adapter->FirstUnicastAddress; unicast && count < capacity;
		     unicast = unicast->Next) {
			if (!unicast->Address.lpSockaddr || unicast->Address.lpSockaddr->sa_family != AF_INET ||
			    unicast->DadState != IpDadStatePreferred)
				continue;
			const struct sockaddr_in *address = (const struct sockaddr_in *)unicast->Address.lpSockaddr;
			const unsigned char *b = (const unsigned char *)&address->sin_addr;
			if (b[0] == 127 || (b[0] == 0 && b[1] == 0 && b[2] == 0 && b[3] == 0))
				continue;
			char ip[16];
			snprintf(ip, sizeof(ip), "%u.%u.%u.%u", b[0], b[1], b[2], b[3]);
			bool duplicate = false;
			for (size_t i = 0; i < count; ++i) {
				if (strcmp(out[i].ip, ip) == 0)
					duplicate = true;
			}
			if (duplicate)
				continue;
			char name[80] = "";
			if (adapter->FriendlyName)
				WideCharToMultiByte(CP_UTF8, 0, adapter->FriendlyName, -1, name, (int)sizeof(name), NULL,
						    NULL);
			copy_text(out[count].ip, sizeof(out[count].ip), ip);
			if (name[0])
				snprintf(out[count].label, sizeof(out[count].label), "%s (%s)", ip, name);
			else
				copy_text(out[count].label, sizeof(out[count].label), ip);
			++count;
		}
	}
	free(buffer);
	return count;
}

/* Only loopback, 0.0.0.0 and addresses really owned by a running adapter are accepted. */
static bool own_address(const char *ip)
{
	struct address_entry entries[MAX_ADDRESSES];
	if (strcmp(ip, DEFAULT_BIND) == 0 || strcmp(ip, "0.0.0.0") == 0)
		return true;
	size_t count = list_addresses(entries, MAX_ADDRESSES);
	for (size_t i = 0; i < count; ++i) {
		if (strcmp(entries[i].ip, ip) == 0)
			return true;
	}
	return false;
}

/* The directory is the private plugin config folder of this module. */
static char *config_file(bool create)
{
	obs_module_t *module = obs_current_module();
	if (!module)
		return NULL;
	char *directory = obs_module_get_config_path(module, "");
	if (directory) {
		if (create) os_mkdirs(directory);
		bfree(directory);
	}
	return obs_module_get_config_path(module, CONFIG_FILE);
}

/* Caller holds the exclusive lock. Invalid fields keep their default. */
static void load_config(struct fs_connection_settings *settings)
{
	char *path = config_file(false);
	if (!path)
		return;
	obs_data_t *data = obs_data_create_from_json_file_safe(path, "bak");
	bfree(path);
	if (!data)
		return;
	char name[MAX_NAME_BYTES + 1];
	char bind[16];
	if (normalize_name(obs_data_get_string(data, "name"), name))
		copy_text(settings->name, sizeof(settings->name), name);
	if (canonical_ipv4(obs_data_get_string(data, "bindAddress"), bind)) {
		if (own_address(bind)) {
			copy_text(settings->bind_address, sizeof(settings->bind_address), bind);
		} else {
			snprintf(last_error, sizeof(last_error), "%s %s", tr(MSG_WARN_FALLBACK), bind);
			blog(LOG_WARNING, "[FreakShow OBS] Saved bind address is not available, using loopback");
		}
	}
	long long port = obs_data_get_int(data, "port");
	if (port >= MIN_PORT && port <= MAX_PORT)
		settings->port = (unsigned short)port;
	obs_data_release(data);
}

/* Writes only name, bind address and port. Temp file + backup swap keep the old file intact. */
static bool save_config(const struct fs_connection_settings *settings)
{
	char *path = config_file(true);
	if (!path)
		return false;
	obs_data_t *data = obs_data_create();
	obs_data_set_int(data, "schema", 1);
	obs_data_set_string(data, "name", settings->name);
	obs_data_set_string(data, "bindAddress", settings->bind_address);
	obs_data_set_int(data, "port", settings->port);
	bool ok = obs_data_save_json_safe(data, path, "tmp", "bak");
	obs_data_release(data);
	bfree(path);
	return ok;
}

static void ensure_loaded(void)
{
	AcquireSRWLockShared(&lock);
	const bool ready = loaded;
	ReleaseSRWLockShared(&lock);
	if (ready) return;
	AcquireSRWLockExclusive(&lock);
	if (!loaded) {
		memset(&current, 0, sizeof(current));
		last_error[0] = '\0';
		default_name(current.name);
		copy_text(current.bind_address, sizeof(current.bind_address), DEFAULT_BIND);
		current.port = DEFAULT_PORT;
		current.managed = obs_current_module() != NULL;
		if (current.managed)
			load_config(&current);
		loaded = true;
	}
	ReleaseSRWLockExclusive(&lock);
}

void fs_connection_get(struct fs_connection_settings *out)
{
	if (!out)
		return;
	ensure_loaded();
	AcquireSRWLockShared(&lock);
	*out = current;
	ReleaseSRWLockShared(&lock);
}

static bool same_settings(const struct fs_connection_settings *a, const struct fs_connection_settings *b)
{
	return a->port == b->port && strcmp(a->name, b->name) == 0 && strcmp(a->bind_address, b->bind_address) == 0;
}

/* Validates the UI values. Unchanged values always pass so a stale-but-kept config can be confirmed. */
static enum field_error candidate(obs_data_t *settings, struct fs_connection_settings *out)
{
	memset(out, 0, sizeof(*out));
	if (!normalize_name(obs_data_get_string(settings, "name"), out->name))
		return ERR_NAME;
	if (!canonical_ipv4(obs_data_get_string(settings, "bindAddress"), out->bind_address))
		return ERR_BIND;
	long long port = obs_data_get_int(settings, "port");
	if (port < MIN_PORT || port > MAX_PORT)
		return ERR_PORT;
	out->port = (unsigned short)port;

	AcquireSRWLockShared(&lock);
	out->managed = current.managed;
	bool unchanged = strcmp(current.bind_address, out->bind_address) == 0;
	ReleaseSRWLockShared(&lock);
	if (unchanged)
		return ERR_NONE;
	return own_address(out->bind_address) ? ERR_NONE : ERR_FOREIGN;
}

static const char *error_text(enum field_error error)
{
	switch (error) {
	case ERR_NAME:
		return tr(MSG_ERR_NAME);
	case ERR_BIND:
		return tr(MSG_ERR_BIND);
	case ERR_FOREIGN:
		return tr(MSG_ERR_FOREIGN);
	case ERR_PORT:
		return tr(MSG_ERR_PORT);
	case ERR_SAVE:
		return tr(MSG_ERR_SAVE);
	default:
		return "";
	}
}

/* Shows the accepted values, the help text and the pending error inside an OBS settings object. */
static void write_settings(obs_data_t *settings)
{
	struct fs_connection_settings snapshot;
	char error[ERROR_TEXT_SIZE];
	fs_connection_get(&snapshot);
	AcquireSRWLockShared(&lock);
	copy_text(error, sizeof(error), last_error);
	ReleaseSRWLockShared(&lock);
	obs_data_set_string(settings, "name", snapshot.name);
	obs_data_set_string(settings, "bindAddress", snapshot.bind_address);
	obs_data_set_int(settings, "port", snapshot.port);
	obs_data_set_string(settings, "help", tr(MSG_HELP));
	obs_data_set_string(settings, "status", error);
}

static void set_error(enum field_error error)
{
	AcquireSRWLockExclusive(&lock);
	copy_text(last_error, sizeof(last_error), error_text(error));
	ReleaseSRWLockExclusive(&lock);
}

static const char *source_get_name(void *type_data)
{
	UNUSED_PARAMETER(type_data);
	return tr(MSG_MENU);
}

static void *source_create(obs_data_t *settings, obs_source_t *source)
{
	static int token;
	UNUSED_PARAMETER(settings);
	UNUSED_PARAMETER(source);
	return &token;
}

static void source_destroy(void *data)
{
	UNUSED_PARAMETER(data);
}

static void source_defaults(obs_data_t *settings)
{
	struct fs_connection_settings snapshot;
	fs_connection_get(&snapshot);
	obs_data_set_default_string(settings, "name", snapshot.name);
	obs_data_set_default_string(settings, "bindAddress", snapshot.bind_address);
	obs_data_set_default_int(settings, "port", snapshot.port);
	obs_data_set_default_string(settings, "help", tr(MSG_HELP));
	obs_data_set_default_string(settings, "status", "");
}

/* Called by the properties dialog (defer update): only on OK, never for intermediate edits or Cancel.
 * Also called once by obs_source_create_private and by our own refresh; both are ignored. */
static void source_update(void *data, obs_data_t *settings)
{
	UNUSED_PARAMETER(data);
	if (!ui_ready || ui_refreshing)
		return;

	struct fs_connection_settings accepted;
	enum field_error error = candidate(settings, &accepted);
	if (error == ERR_NONE) {
		AcquireSRWLockShared(&lock);
		bool changed = !same_settings(&current, &accepted);
		ReleaseSRWLockShared(&lock);
		if (changed) {
			if (!save_config(&accepted)) {
				error = ERR_SAVE;
			} else {
				AcquireSRWLockExclusive(&lock);
				copy_text(current.name, sizeof(current.name), accepted.name);
				copy_text(current.bind_address, sizeof(current.bind_address), accepted.bind_address);
				current.port = accepted.port;
				ReleaseSRWLockExclusive(&lock);
				blog(LOG_INFO, "[FreakShow OBS] Connection settings saved (port %u)",
				     (unsigned int)accepted.port);
			}
		}
	}
	if (error == ERR_NONE) {
		AcquireSRWLockExclusive(&lock);
		last_error[0] = '\0';
		ReleaseSRWLockExclusive(&lock);
	} else {
		set_error(error);
		blog(LOG_WARNING, "[FreakShow OBS] Connection settings rejected, keeping previous configuration");
	}
	/* Rejected input never survives inside the source: show the kept values and the error. */
	write_settings(settings);
}

/* Live validation inside the dialog. Does not save anything. */
static bool field_modified(obs_properties_t *props, obs_property_t *property, obs_data_t *settings)
{
	UNUSED_PARAMETER(property);
	struct fs_connection_settings checked;
	enum field_error error = candidate(settings, &checked);
	obs_property_t *status = obs_properties_get(props, "status");
	if (!status)
		return false;
	obs_data_set_string(settings, "status", error_text(error));
	obs_property_set_visible(status, error != ERR_NONE);
	return true;
}

static void add_address(obs_property_t *list, const char *ip, const char *label)
{
	obs_property_list_add_string(list, label, ip);
}

static obs_properties_t *source_properties(void *data)
{
	UNUSED_PARAMETER(data);
	struct fs_connection_settings snapshot;
	struct address_entry entries[MAX_ADDRESSES];
	char error[ERROR_TEXT_SIZE];
	char label[128];
	bool listed = false;
	fs_connection_get(&snapshot);
	AcquireSRWLockShared(&lock);
	copy_text(error, sizeof(error), last_error);
	ReleaseSRWLockShared(&lock);

	obs_properties_t *props = obs_properties_create();
	obs_properties_set_flags(props, OBS_PROPERTIES_DEFER_UPDATE);

	obs_property_t *status = obs_properties_add_text(props, "status", tr(MSG_ERROR_TITLE), OBS_TEXT_INFO);
	obs_property_text_set_info_type(status, OBS_TEXT_INFO_ERROR);
	obs_property_text_set_info_word_wrap(status, true);
	obs_property_set_visible(status, error[0] != '\0');

	obs_property_t *name = obs_properties_add_text(props, "name", tr(MSG_NAME), OBS_TEXT_DEFAULT);
	obs_property_set_modified_callback(name, field_modified);

	obs_property_t *bind = obs_properties_add_list(props, "bindAddress", tr(MSG_BIND), OBS_COMBO_TYPE_LIST,
						       OBS_COMBO_FORMAT_STRING);
	snprintf(label, sizeof(label), "%s (%s)", DEFAULT_BIND, tr(MSG_LOOPBACK));
	add_address(bind, DEFAULT_BIND, label);
	snprintf(label, sizeof(label), "0.0.0.0 (%s)", tr(MSG_ALL_INTERFACES));
	add_address(bind, "0.0.0.0", label);
	size_t count = list_addresses(entries, MAX_ADDRESSES);
	for (size_t i = 0; i < count; ++i) {
		add_address(bind, entries[i].ip, entries[i].label);
		if (strcmp(entries[i].ip, snapshot.bind_address) == 0)
			listed = true;
	}
	if (strcmp(snapshot.bind_address, DEFAULT_BIND) == 0 || strcmp(snapshot.bind_address, "0.0.0.0") == 0)
		listed = true;
	if (!listed) {
		snprintf(label, sizeof(label), "%s (%s)", snapshot.bind_address, tr(MSG_UNAVAILABLE));
		size_t index = obs_property_list_add_string(bind, label, snapshot.bind_address);
		obs_property_list_item_disable(bind, index, true);
	}
	obs_property_set_modified_callback(bind, field_modified);

	obs_property_t *port = obs_properties_add_int(props, "port", tr(MSG_PORT), MIN_PORT, MAX_PORT, 1);
	obs_property_set_modified_callback(port, field_modified);

	obs_property_t *help = obs_properties_add_text(props, "help", tr(MSG_HELP_TITLE), OBS_TEXT_INFO);
	obs_property_text_set_info_word_wrap(help, true);
	return props;
}

static void open_dialog(void *private_data)
{
	UNUSED_PARAMETER(private_data);
	if (!ui_source)
		return;
	/* Refresh the private source with the current values, then show the native properties dialog. */
	obs_data_t *settings = obs_data_create();
	write_settings(settings);
	ui_refreshing = true;
	obs_source_update(ui_source, settings);
	ui_refreshing = false;
	obs_data_release(settings);
	obs_frontend_open_source_properties(ui_source);
	/* The dialog has been built and already shows a pending message; show it only once. */
	AcquireSRWLockExclusive(&lock);
	last_error[0] = '\0';
	ReleaseSRWLockExclusive(&lock);
}

void fs_connection_post_load(void)
{
	struct fs_connection_settings snapshot;
	fs_connection_get(&snapshot);
	if (!snapshot.managed)
		return;

	if (!source_registered) {
		/* No video/audio output flags: hidden from the add-source menus, never duplicated. */
		static struct obs_source_info info = {
			.id = SOURCE_ID,
			.type = OBS_SOURCE_TYPE_INPUT,
			.output_flags = OBS_SOURCE_CAP_DISABLED | OBS_SOURCE_DO_NOT_DUPLICATE,
			.get_name = source_get_name,
			.create = source_create,
			.destroy = source_destroy,
			.update = source_update,
			.get_defaults = source_defaults,
			.get_properties = source_properties,
		};
		obs_register_source(&info);
		source_registered = true;
	}
	if (!ui_source) {
		/* Private: not part of any scene or scene collection. */
		obs_data_t *settings = obs_data_create();
		write_settings(settings);
		ui_source = obs_source_create_private(SOURCE_ID, tr(MSG_MENU), settings);
		obs_data_release(settings);
		ui_ready = ui_source != NULL;
	}
	if (!ui_source) {
		blog(LOG_WARNING, "[FreakShow OBS] Could not create the connection settings source");
		return;
	}
	if (!menu_added) {
		obs_frontend_add_tools_menu_item(tr(MSG_MENU), open_dialog, NULL);
		menu_added = true;
	}
}

void fs_connection_shutdown(void)
{
	obs_source_t *source = ui_source;
	ui_ready = false;
	ui_source = NULL;
	if (source)
		obs_source_release(source);
	AcquireSRWLockExclusive(&lock);
	/* Isolated tests start from fresh defaults; a real OBS keeps its loaded values until exit. */
	if (!current.managed)
		loaded = false;
	ReleaseSRWLockExclusive(&lock);
}
