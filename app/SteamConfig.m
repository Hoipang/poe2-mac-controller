// Steam settings: see SteamConfig.h.
#import "SteamConfig.h"
#import "SteamVDF.h"

#import <AppKit/AppKit.h>

static NSString *const kApp = @"2694490";
static NSString *const kOn = @"2";
static NSArray *InputPath(void) { return @[@"UserLocalConfigStore", @"apps", kApp, @"UseSteamControllerConfig"]; }

// ---------- The launch options ----------

static NSRegularExpression *OurLauncher(void) {  // any poe2-mac-controller launcher, with the settings after it
    static NSRegularExpression *re;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        re = [NSRegularExpression regularExpressionWithPattern:@"\"[^\"]*poe2-mac-(?:controller|gamepad)[^\"]*/launch\\.sh\"(?:\\s+POE2_[A-Z_]+=\\S*)*\\s*"
                                                       options:0 error:NULL];
    });
    return re;
}
static BOOL hasOurs(NSString *s) { return s.length && [OurLauncher() firstMatchInString:s options:0 range:NSMakeRange(0, s.length)] != nil; }

NSString *SCWithLauncher(NSString *previous, NSString *launcher) {
    NSString *prev = [previous ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSTextCheckingResult *m = [OurLauncher() firstMatchInString:prev options:0 range:NSMakeRange(0, prev.length)];
    NSMutableArray *settings = [NSMutableArray array];
    if (m) {
        NSString *ours = [prev substringWithRange:m.range];
        NSRegularExpression *set = [NSRegularExpression regularExpressionWithPattern:@"POE2_[A-Z_]+=\\S*" options:0 error:NULL];
        for (NSTextCheckingResult *r in [set matchesInString:ours options:0 range:NSMakeRange(0, ours.length)])
            [settings addObject:[ours substringWithRange:r.range]];
    }
    NSString *prefix = [NSString stringWithFormat:@"\"%@\"%@%@", launcher, settings.count ? @" " : @"", [settings componentsJoinedByString:@" "]];
    prev = [[OurLauncher() stringByReplacingMatchesInString:prev options:0 range:NSMakeRange(0, prev.length) withTemplate:@""]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSRange cmd = [prev rangeOfString:@"%command%"];
    if (cmd.location != NSNotFound)
        return [prev stringByReplacingCharactersInRange:cmd withString:[prefix stringByAppendingString:@" %command%"]];
    return [[NSString stringWithFormat:@"%@ %%command%% %@", prefix, prev]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

// ---------- Files ----------

NSString *SCConfigPath(void) { return SVConfigPath(); }
NSString *SCAccount(NSString *configPath) { return SVAccount(configPath); }
BOOL SCSteamRunning(void) { return SVSteamRunning(); }

// ---------- Controller layouts chosen in Steam ----------
// Steam Controller Configs/<account>/config/configset_<controller>.vdf holds one entry per game with a layout chosen in
// Steam: "controller_config" { "<app id>" { "workshop" "<id>" | "template" "<file>" | "autosave" "1" ... } }. Such an
// entry replaces the default layout this tool gives Steam, so the controller connects but its buttons do nothing.
// "autosave" is the player's own edit of a layout, saved in config/<app id>/: harmless when it is an edit of ours (it
// still uses our "Gamepad" controls).

static NSString *ControllerConfigs(NSString *configPath) {
    return [SVSteamDir() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"steamapps/common/Steam Controller Configs/%@/config", SCAccount(configPath)]];
}

static NSString *controllerName(NSString *file) {  // configset_<controller>.vdf
    NSString *c = [[file substringFromIndex:10] stringByDeletingPathExtension].lowercaseString;
    if ([c hasPrefix:@"controller_xbox"] || [c hasPrefix:@"45e-"]) return @"Xbox";
    if ([c hasPrefix:@"controller_ps"] || [c hasPrefix:@"54c-"]) return @"PlayStation";
    if ([c hasPrefix:@"controller_switch"] || [c hasPrefix:@"nsp"] || [c hasPrefix:@"57e-"]) return @"Nintendo";
    if ([c hasPrefix:@"controller_steam"] || [c hasPrefix:@"controller_neptune"] || [c hasPrefix:@"28de-"]) return @"Steam";
    return @"other";
}

static BOOL touchOnly(NSString *file) {  // Steam Link's on-screen touch controls: not a controller
    NSString *c = file.lowercaseString;
    return [c containsString:@"mobile_touch"] || [c hasPrefix:@"configset_mt-"];
}

// YES if every layout the player saved for the game uses this tool's controls.
static BOOL ownEditsAreOurs(NSString *dir) {
    NSString *saved = [dir stringByAppendingPathComponent:kApp];
    NSArray *names = [NSFileManager.defaultManager contentsOfDirectoryAtPath:saved error:NULL];
    BOOL any = NO;
    for (NSString *n in names) {
        if (![n.pathExtension isEqual:@"vdf"]) continue;
        NSString *t = [NSString stringWithContentsOfFile:[saved stringByAppendingPathComponent:n] encoding:NSUTF8StringEncoding error:NULL];
        if (!t) continue;
        any = YES;
        if (![t containsString:@"game_action Gamepad "]) return NO;
    }
    return any;
}

static NSArray *entryFor(NSArray *tree) {
    id cc = SVGet(tree, @[@"controller_config"]);
    if (![cc isKindOfClass:[NSArray class]]) return nil;
    for (NSArray *pair in cc)
        if ([pair[0] isEqual:kApp] && [pair[1] isKindOfClass:[NSArray class]]) return pair[1];
    return nil;
}

NSArray<NSString *> *SCLayoutOverrides(NSString *configPath) {
    NSMutableArray *out = [NSMutableArray array];
    if (!configPath) return out;
    NSString *dir = ControllerConfigs(configPath);
    for (NSString *f in [[NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:NULL] sortedArrayUsingSelector:@selector(compare:)]) {
        if (![f hasPrefix:@"configset_"] || ![f hasSuffix:@".vdf"] || touchOnly(f)) continue;
        NSString *t = [NSString stringWithContentsOfFile:[dir stringByAppendingPathComponent:f] encoding:NSUTF8StringEncoding error:NULL];
        NSArray *entry = t ? entryFor(SCParse(t) ?: @[]) : nil;
        if (!entry) continue;
        NSString *kind;
        if (SVGet(entry, @[@"workshop"])) kind = @"a community layout";
        else if (SVGet(entry, @[@"template"])) kind = @"one of Steam's templates";
        else if (SVGet(entry, @[@"autosave"])) { if (ownEditsAreOurs(dir)) continue; kind = @"a layout saved in Steam"; }
        else kind = @"a layout chosen in Steam";
        NSString *line = [NSString stringWithFormat:@"%@ controller: %@", controllerName(f), kind];
        if (![out containsObject:line]) [out addObject:line];
    }
    return out;
}

BOOL SCClearLayoutOverrides(NSString *configPath, NSString **why) {
    if (SCSteamRunning()) { if (why) *why = @"Steam is open"; return NO; }
    NSString *dir = ControllerConfigs(configPath);
    for (NSString *f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:NULL]) {
        if (![f hasPrefix:@"configset_"] || ![f hasSuffix:@".vdf"] || touchOnly(f)) continue;
        NSString *path = [dir stringByAppendingPathComponent:f];
        NSMutableArray *tree = SVLoad(path, NULL);
        if (!tree || !entryFor(tree)) continue;
        NSArray *before = SCParse(SCWrite(tree));
        NSMutableArray *cc = SVGet(tree, @[@"controller_config"]);
        NSIndexSet *mine = [cc indexesOfObjectsPassingTest:^BOOL(NSArray *pair, NSUInteger i, BOOL *stop) { (void)i; (void)stop; return [pair[0] isEqual:kApp]; }];
        [cc removeObjectsAtIndexes:mine];
        // Only this game's entry may go.
        NSMutableArray *check = SCParse(SCWrite(before));
        [(NSMutableArray *)SVGet(check, @[@"controller_config"]) removeObjectsAtIndexes:mine];
        NSString *text = SCWrite(tree);
        if (![SCParse(text) isEqual:check]) { if (why) *why = @"the edit would change other settings; nothing written"; return NO; }
        NSString *bak = [path stringByAppendingString:@".poe2-mac-controller.bak"], *tmp = [path stringByAppendingString:@".poe2-mac-controller.new"];
        [NSFileManager.defaultManager removeItemAtPath:bak error:NULL];
        NSError *e = nil;
        if (![NSFileManager.defaultManager copyItemAtPath:path toPath:bak error:&e] ||
            ![text writeToFile:tmp atomically:NO encoding:NSUTF8StringEncoding error:&e] ||
            rename(tmp.fileSystemRepresentation, path.fileSystemRepresentation) != 0) {
            if (why) *why = e.localizedDescription ?: @"can't write Steam's controller settings";
            return NO;
        }
    }
    return YES;
}

SCState SCRead(NSString *configPath, NSString *launcher) {
    SCState s = {0};
    NSMutableArray *tree = configPath ? SVLoad(configPath, NULL) : nil;
    if (!tree) return s;
    s.found = YES;
    id lo = SVGet(tree, SVLaunchPath()), si = SVGet(tree, InputPath());
    NSString *text = [lo isKindOfClass:[NSString class]] ? SVUnescape(lo) : @"";
    s.launcherSet = [text containsString:[NSString stringWithFormat:@"\"%@\"", launcher]];
    s.otherInstall = !s.launcherSet && hasOurs(text);
    s.steamInputOn = [si isEqual:kOn];
    return s;
}

NSString *SCLaunchOptions(NSString *configPath) {
    id lo = configPath ? SVGet(SVLoad(configPath, NULL) ?: @[], SVLaunchPath()) : nil;
    return [lo isKindOfClass:[NSString class]] ? SVUnescape(lo) : nil;
}

BOOL SCSet(NSString *configPath, NSString *launcher, NSString *stateFile, NSString **why) {
    if (SCSteamRunning()) { if (why) *why = @"Steam is open"; return NO; }
    NSMutableArray *tree = configPath ? SVLoad(configPath, NULL) : nil;
    if (!tree) { if (why) *why = configPath ? @"can't read Steam's settings safely" : @"no Steam account found (start Steam once)"; return NO; }
    NSArray *before = SCParse(SCWrite(tree));
    id lo = SVGet(tree, SVLaunchPath()), si = SVGet(tree, InputPath());
    NSString *prev = [lo isKindOfClass:[NSString class]] ? SVUnescape(lo) : nil;
    if (![NSFileManager.defaultManager fileExistsAtPath:stateFile]) {  // first install: remember what was there
        NSString *kept = prev ? [[OurLauncher() stringByReplacingMatchesInString:prev options:0 range:NSMakeRange(0, prev.length) withTemplate:@""]
                                 stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : nil;
        BOOL none = !kept.length || [kept isEqual:@"%command%"];  // only %command% left: the same as none
        NSDictionary *state = @{@"launch_options": none ? NSNull.null : kept,
                                @"steam_input": [si isKindOfClass:[NSString class]] ? si : NSNull.null};
        [NSFileManager.defaultManager createDirectoryAtPath:stateFile.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
        if (![[NSJSONSerialization dataWithJSONObject:state options:0 error:NULL] writeToFile:stateFile atomically:YES]) {
            if (why) *why = @"can't save the current settings for uninstall"; return NO;
        }
    }
    SVPut(tree, SVLaunchPath(), SVEscape(SCWithLauncher(prev, launcher)));
    SVPut(tree, InputPath(), kOn);
    return SVSave(configPath, before, tree, @[SVLaunchPath(), InputPath()], why);
}

BOOL SCRestore(NSString *configPath, NSString *stateFile, NSString **why) {
    if (SCSteamRunning()) { if (why) *why = @"Steam is open"; return NO; }
    NSMutableArray *tree = configPath ? SVLoad(configPath, NULL) : nil;
    if (!tree) { if (why) *why = @"can't read Steam's settings safely"; return NO; }
    NSArray *before = SCParse(SCWrite(tree));
    NSDictionary *state = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:stateFile] ?: [NSData data] options:0 error:NULL];
    if (![state isKindOfClass:[NSDictionary class]]) state = @{};
    id lo = SVGet(tree, SVLaunchPath());
    if ([lo isKindOfClass:[NSString class]] && hasOurs(SVUnescape(lo))) {
        id prev = state[@"launch_options"];
        if ([prev isKindOfClass:[NSString class]] && [prev length] && ![prev isEqual:@"%command%"]) SVPut(tree, SVLaunchPath(), SVEscape(prev));
        else SVRemove(tree, SVLaunchPath());
    }
    if (state[@"steam_input"]) {
        id prev = state[@"steam_input"];
        if ([prev isKindOfClass:[NSString class]]) SVPut(tree, InputPath(), prev);
        else SVRemove(tree, InputPath());
    }
    return SVSave(configPath, before, tree, @[SVLaunchPath(), InputPath()], why);
}
