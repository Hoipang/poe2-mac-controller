// settings.json reading: defaults, one key at a time, and bad input.
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <stdlib.h>
#include "settings.h"

static int failures;
#define CHECK(c) do { if (!(c)) { printf("  FAIL %s:%d %s\n", __FILE__, __LINE__, #c); failures++; } } while (0)

static pc_settings_t read_text(NSString *text) {
    NSString *p = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"pc-settings-test-%@.json", NSUUID.UUID.UUIDString]];
    [text writeToFile:p atomically:NO encoding:NSUTF8StringEncoding error:nil];
    pc_settings_t s = pc_settings_read(p.fileSystemRepresentation);
    [NSFileManager.defaultManager removeItemAtPath:p error:nil];
    return s;
}
static bool all_true(pc_settings_t s) { return s.enabled && s.rumble && s.panel_fix && s.menu_icon; }

static void settings_missing_file_defaults(void) {
    CHECK(all_true(pc_settings_read("/nonexistent/dir/settings.json")));
    CHECK(all_true(pc_settings_read(NULL)));
    printf("  ok   settings_missing_file_defaults\n");
}
static void settings_reads_each_key(void) {
    pc_settings_t s = read_text(@"{\"rumble\":false}");
    CHECK(!s.rumble && s.enabled && s.panel_fix && s.menu_icon);
    s = read_text(@"{\"enabled\":false}");
    CHECK(!s.enabled && s.rumble && s.panel_fix && s.menu_icon);
    s = read_text(@"{\"panel_fix\":false}");
    CHECK(!s.panel_fix && s.enabled && s.rumble && s.menu_icon);
    s = read_text(@"{\"menu_icon\":false,\"extra\":1}");
    CHECK(!s.menu_icon && s.enabled && s.rumble && s.panel_fix);
    s = read_text(@"{\"rumble\":true,\"enabled\":true}");
    CHECK(all_true(s));
    printf("  ok   settings_reads_each_key\n");
}
static void settings_bad_json_defaults(void) {
    CHECK(all_true(read_text(@"{")));
    CHECK(all_true(read_text(@"[]")));
    CHECK(all_true(read_text(@"")));
    CHECK(all_true(read_text(@"{\"rumble\":\"no\",\"enabled\":0}")));
    CHECK(all_true(read_text(@"{\"rumble\":null,\"panel_fix\":[false],\"menu_icon\":{}}")));
    printf("  ok   settings_bad_json_defaults\n");
}
static void settings_trigger_probe_file(void) {
    NSString *home = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSString *dir = [home stringByAppendingPathComponent:@"Library/Application Support/poe2-mac-controller"];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    setenv("HOME", home.fileSystemRepresentation, 1);
    CHECK(!pc_trigger_probe_wanted());
    [@"" writeToFile:[dir stringByAppendingPathComponent:@"trigger-probe"] atomically:NO encoding:NSUTF8StringEncoding error:nil];
    CHECK(pc_trigger_probe_wanted());
    unsetenv("HOME");
    CHECK(!pc_trigger_probe_wanted());
    [NSFileManager.defaultManager removeItemAtPath:home error:nil];
    printf("  ok   settings_trigger_probe_file\n");
}
static void settings_path_from_home(void) {
    setenv("HOME", "/tmp/h", 1);
    CHECK(!strcmp(pc_settings_path(), "/tmp/h/Library/Application Support/poe2-mac-controller/settings.json"));
    unsetenv("HOME");
    CHECK(pc_settings_path() == NULL);
    printf("  ok   settings_path_from_home\n");
}

int main(void) {
    @autoreleasepool {
        settings_missing_file_defaults();
        settings_reads_each_key();
        settings_bad_json_defaults();
        settings_trigger_probe_file();
        settings_path_from_home();
    }
    return failures ? 1 : 0;
}
