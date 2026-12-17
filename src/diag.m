// Diagnostics for the log: see diag.h.
#import "diag.h"
#import <Foundation/Foundation.h>
#include <string.h>
#import "log.h"

static NSString *const kApp = @"2694490";

// The text of a VDF block "key" { ... } starting at the key's position, braces matched; nil if malformed.
static NSString *block_after(NSString *text, NSRange key) {
    NSUInteger i = NSMaxRange(key), n = text.length;
    while (i < n && [[NSCharacterSet whitespaceAndNewlineCharacterSet] characterIsMember:[text characterAtIndex:i]]) i++;
    if (i >= n || [text characterAtIndex:i] != '{') return nil;
    NSUInteger start = i;
    int depth = 0;
    bool quoted = false;
    for (; i < n; i++) {
        unichar c = [text characterAtIndex:i];
        if (c == '"' && (i == 0 || [text characterAtIndex:i - 1] != '\\')) quoted = !quoted;
        if (quoted) continue;
        if (c == '{') depth++;
        else if (c == '}' && --depth == 0) return [text substringWithRange:NSMakeRange(start, i - start + 1)];
    }
    return nil;
}

// Every block in `text` whose key is `"key"` (case-insensitive).
static NSArray<NSString *> *blocks(NSString *text, NSString *key) {
    NSMutableArray *out = [NSMutableArray array];
    NSString *needle = [NSString stringWithFormat:@"\"%@\"", key];
    NSRange r = NSMakeRange(0, text.length);
    for (;;) {
        NSRange f = [text rangeOfString:needle options:NSCaseInsensitiveSearch range:r];
        if (f.location == NSNotFound) break;
        NSString *b = block_after(text, f);
        if (b) [out addObject:b];
        r = NSMakeRange(NSMaxRange(f), text.length - NSMaxRange(f));
    }
    return out;
}

// A block on one line, whitespace collapsed, at most `max` characters.
static NSString *flat(NSString *block, NSUInteger max) {
    NSString *s = [[block componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
        componentsJoinedByString:@" "];
    while ([s containsString:@"  "]) s = [s stringByReplacingOccurrencesOfString:@"  " withString:@" "];
    return s.length > max ? [[s substringToIndex:max] stringByAppendingString:@" …"] : s;
}

static NSString *value_in(NSString *block, NSString *key) {
    NSString *pat = [NSString stringWithFormat:@"\"%@\"\\s+\"((?:[^\"\\\\]|\\\\.)*)\"", key];  // values may contain escaped quotes
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pat options:NSRegularExpressionCaseInsensitive error:nil];
    NSTextCheckingResult *m = [re firstMatchInString:block options:0 range:NSMakeRange(0, block.length)];
    return m ? [block substringWithRange:[m rangeAtIndex:1]] : nil;
}

static void log_environment(void) {
    NSProcessInfo *pi = NSProcessInfo.processInfo;
    NSBundle *game = NSBundle.mainBundle;
    pg_log("diag: macOS %s, game build %s (%s), %s", pi.operatingSystemVersionString.UTF8String,
           [[game objectForInfoDictionaryKey:@"CFBundleVersion"] description].UTF8String ?: "?",
           [[game objectForInfoDictionaryKey:@"CFBundleShortVersionString"] description].UTF8String ?: "?",
           getenv("SteamAppId") || getenv("SteamGameId") ? "started by Steam" : "not started by Steam (no SteamAppId)");
}

// Steam's per-game settings for Path of Exile 2, for every Steam account on this Mac (accounts are numbered, not
// named): the Steam Input override, and any controller layout chosen for the game.
static void log_steam_settings(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *steam = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Steam"];
    NSString *userdata = [steam stringByAppendingPathComponent:@"userdata"];
    int account = 0;
    for (NSString *user in [fm contentsOfDirectoryAtPath:userdata error:nil] ?: @[]) {
        NSString *cfg = [userdata stringByAppendingPathComponent:[user stringByAppendingPathComponent:@"config/localconfig.vdf"]];
        NSString *text = [NSString stringWithContentsOfFile:cfg encoding:NSUTF8StringEncoding error:nil];
        if (!text) continue;
        account++;
        NSString *input = nil, *launch = nil;
        for (NSString *b in blocks(text, kApp)) {
            input = input ?: value_in(b, @"UseSteamControllerConfig");
            launch = launch ?: value_in(b, @"LaunchOptions");
        }
        const char *meaning = !input ? "not set (Steam's default)" : [input isEqual:@"2"] ? "Enable Steam Input"
                            : [input isEqual:@"0"] ? "Disable Steam Input" : "other";
        pg_log("diag: Steam account %d: Steam Input override for the game: %s (%s); launch option %s", account,
               input.UTF8String ?: "-", meaning,
               !launch ? "not set" : [launch containsString:@"poe2-mac-controller"] ? "set to this tool" : "set to something else");
    }
    if (!account) pg_log("diag: no Steam account settings found");

    // Controller layouts chosen per game live in "Steam Controller Configs/<account>/config/configset_<controller>.vdf".
    NSString *configs = [steam stringByAppendingPathComponent:@"steamapps/common/Steam Controller Configs"];
    int found = 0, files = 0;
    for (NSString *acct in [fm contentsOfDirectoryAtPath:configs error:nil] ?: @[]) {
        NSString *dir = [configs stringByAppendingPathComponent:[acct stringByAppendingPathComponent:@"config"]];
        for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:nil] ?: @[]) {
            if (![f hasPrefix:@"configset_"] || ![f hasSuffix:@".vdf"]) continue;
            files++;
            NSString *text = [NSString stringWithContentsOfFile:[dir stringByAppendingPathComponent:f] encoding:NSUTF8StringEncoding error:nil];
            if (!text) continue;
            NSString *controller = [[f substringFromIndex:10] stringByDeletingPathExtension];
            for (NSString *key in @[kApp, @"path of exile 2"])
                for (NSString *b in blocks(text, key)) {
                    found++;
                    pg_log("diag: Steam has a controller layout chosen for the game (%s, key \"%s\"): %s",
                           controller.UTF8String, key.UTF8String, flat(b, 300).UTF8String);
                }
        }
    }
    pg_log("diag: Steam controller layout choices for the game: %d (in %d layout files)%s", found, files,
           found ? ": a layout chosen in Steam replaces this tool's \"PoE2 Mac gamepad\" layout" : "");
}

void diag_start(void) {
    log_environment();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ @autoreleasepool { log_steam_settings(); } });
}
