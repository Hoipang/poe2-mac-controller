// settings.json: the controller's on/off settings, written by the app's Settings window.
#pragma once
#include <stdbool.h>

typedef struct { bool enabled, rumble, panel_fix, menu_icon; } pc_settings_t;

// Reads the file at path. All settings default to on; a key counts only if its JSON value is a boolean.
// A missing, unreadable or malformed file (or one that is not a JSON object) gives the defaults.
pc_settings_t pc_settings_read(const char *path);

// $HOME/Library/Application Support/poe2-mac-controller/settings.json (NULL if HOME is not set).
const char *pc_settings_path(void);

// The adaptive-trigger probe (an undocumented experiment, not in Settings): on while a file named trigger-probe exists
// in the same folder.
bool pc_trigger_probe_wanted(void);
