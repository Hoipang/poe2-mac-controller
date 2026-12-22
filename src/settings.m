#import <Foundation/Foundation.h>
#include <stdio.h>
#include <stdlib.h>
#include <limits.h>
#include <unistd.h>
#include "settings.h"

static bool bool_key(NSDictionary *d, NSString *key) {  // on unless the value is a JSON boolean false
    id v = d[key];
    if (![v isKindOfClass:[NSNumber class]] || CFGetTypeID((__bridge CFTypeRef)v) != CFBooleanGetTypeID()) return true;
    return [v boolValue];
}

pc_settings_t pc_settings_read(const char *path) {
    pc_settings_t s = {true, true, true, true};
    if (!path) return s;
    @autoreleasepool {
        NSData *data = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:path]];
        if (!data) return s;
        id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (![root isKindOfClass:[NSDictionary class]]) return s;
        s.enabled = bool_key(root, @"enabled");
        s.rumble = bool_key(root, @"rumble");
        s.panel_fix = bool_key(root, @"panel_fix");
        s.menu_icon = bool_key(root, @"menu_icon");
    }
    return s;
}

const char *pc_settings_path(void) {
    static char path[PATH_MAX];
    const char *home = getenv("HOME");
    if (!home || !*home) return NULL;
    snprintf(path, sizeof path, "%s/Library/Application Support/poe2-mac-controller/settings.json", home);
    return path;
}

bool pc_trigger_probe_wanted(void) {
    const char *home = getenv("HOME");
    if (!home || !*home) return false;
    char path[PATH_MAX];
    snprintf(path, sizeof path, "%s/Library/Application Support/poe2-mac-controller/trigger-probe", home);
    return access(path, F_OK) == 0;
}
