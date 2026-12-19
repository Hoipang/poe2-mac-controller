// Steam settings: see SteamConfig.h.
#import "SteamConfig.h"

#import <AppKit/AppKit.h>

static NSString *const kApp = @"2694490";
static NSString *const kOn = @"2";
static NSArray *LaunchPath(void) { return @[@"UserLocalConfigStore", @"Software", @"Valve", @"Steam", @"apps", kApp, @"LaunchOptions"]; }
static NSArray *InputPath(void) { return @[@"UserLocalConfigStore", @"apps", kApp, @"UseSteamControllerConfig"]; }

// ---------- KeyValues text: a list of [key, value] pairs; a value is the raw (still escaped) string or a list ----------

NSMutableArray *SCParse(NSString *text) {
    NSMutableArray *root = [NSMutableArray array], *cur = root, *stack = [NSMutableArray array];
    NSString *key = nil;
    NSUInteger i = 0, n = text.length;
    while (i < n) {
        unichar c = [text characterAtIndex:i];
        if ([[NSCharacterSet whitespaceAndNewlineCharacterSet] characterIsMember:c]) { i++; continue; }
        if (c == '/' && i + 1 < n && [text characterAtIndex:i + 1] == '/') {
            while (i < n && [text characterAtIndex:i] != '\n') i++;
            continue;
        }
        if (c == '"') {
            NSUInteger s = ++i;
            while (i < n && [text characterAtIndex:i] != '"') i += [text characterAtIndex:i] == '\\' ? 2 : 1;
            if (i >= n) return nil;
            NSString *str = [text substringWithRange:NSMakeRange(s, i - s)];
            i++;
            if (!key) key = str;
            else { [cur addObject:[NSMutableArray arrayWithObjects:key, str, nil]]; key = nil; }
        } else if (c == '{') {
            if (!key) return nil;
            NSMutableArray *node = [NSMutableArray array];
            [cur addObject:[NSMutableArray arrayWithObjects:key, node, nil]];
            [stack addObject:cur];
            cur = node; key = nil; i++;
        } else if (c == '}') {
            if (!stack.count) return nil;
            cur = stack.lastObject; [stack removeLastObject]; key = nil; i++;
        } else {
            return nil;
        }
    }
    return stack.count || key ? nil : root;
}

static void writeNode(NSArray *node, NSUInteger depth, NSMutableString *out) {
    NSString *tabs = [@"" stringByPaddingToLength:depth withString:@"\t" startingAtIndex:0];
    for (NSArray *pair in node) {
        if ([pair[1] isKindOfClass:[NSArray class]]) {
            [out appendFormat:@"%@\"%@\"\n%@{\n", tabs, pair[0], tabs];
            writeNode(pair[1], depth + 1, out);
            [out appendFormat:@"%@}\n", tabs];
        } else {
            [out appendFormat:@"%@\"%@\"\t\t\"%@\"\n", tabs, pair[0], pair[1]];
        }
    }
}
NSString *SCWrite(NSArray *node) { NSMutableString *s = [NSMutableString string]; writeNode(node, 0, s); return s; }

static id get(NSArray *node, NSArray *path) {
    id cur = node;
    for (NSString *k in path) {
        if (![cur isKindOfClass:[NSArray class]]) return nil;
        id next = nil;
        for (NSArray *pair in (NSArray *)cur) if ([pair[0] caseInsensitiveCompare:k] == NSOrderedSame) { next = pair[1]; break; }
        if (!next) return nil;
        cur = next;
    }
    return cur;
}

static void put(NSMutableArray *node, NSArray *path, NSString *value) {
    for (NSUInteger i = 0; i < path.count; i++) {
        BOOL last = i + 1 == path.count;
        NSMutableArray *found = nil;
        for (NSMutableArray *pair in node) if ([pair[0] caseInsensitiveCompare:path[i]] == NSOrderedSame) { found = pair; break; }
        if (found && last) { found[1] = value; return; }
        if (found && [found[1] isKindOfClass:[NSMutableArray class]]) { node = found[1]; continue; }
        if (last) { [node addObject:[NSMutableArray arrayWithObjects:path[i], value, nil]]; return; }
        NSMutableArray *child = [NSMutableArray array];
        [node addObject:[NSMutableArray arrayWithObjects:path[i], child, nil]];
        node = child;
    }
}

static void removeKey(NSMutableArray *node, NSArray *path) {
    id parent = get(node, [path subarrayWithRange:NSMakeRange(0, path.count - 1)]);
    if (![parent isKindOfClass:[NSMutableArray class]]) return;
    NSIndexSet *gone = [parent indexesOfObjectsPassingTest:^BOOL(NSArray *p, NSUInteger i, BOOL *stop) {
        (void)i; (void)stop; return [p[0] caseInsensitiveCompare:path.lastObject] == NSOrderedSame;
    }];
    [parent removeObjectsAtIndexes:gone];
}

static NSString *esc(NSString *s) {
    return [[s stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"] stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
}
static NSString *unesc(NSString *s) {
    NSMutableString *o = [NSMutableString string];
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c == '\\' && i + 1 < s.length) c = [s characterAtIndex:++i];
        [o appendFormat:@"%C", c];
    }
    return o;
}

static void flatten(NSArray *node, NSString *prefix, NSMutableDictionary *out) {
    for (NSArray *pair in node) {
        NSString *p = [prefix stringByAppendingFormat:@"/%@", [pair[0] lowercaseString]];
        if ([pair[1] isKindOfClass:[NSArray class]]) flatten(pair[1], p, out);
        else out[p] = pair[1];
    }
}
static NSString *flatKey(NSArray *path) { return [@"/" stringByAppendingString:[[path componentsJoinedByString:@"/"] lowercaseString]]; }

// Every key of before is in after with the same value (and nothing new), apart from our two settings.
static BOOL onlyOursChanged(NSArray *before, NSArray *after) {
    NSMutableDictionary *a = [NSMutableDictionary dictionary], *b = [NSMutableDictionary dictionary];
    flatten(before, @"", a);
    flatten(after, @"", b);
    for (NSString *k in @[flatKey(LaunchPath()), flatKey(InputPath())]) { [a removeObjectForKey:k]; [b removeObjectForKey:k]; }
    return [a isEqualToDictionary:b];
}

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

static NSMutableArray *load(NSString *path, NSString **text);

static NSString *SteamDir(void) {
    NSString *test = NSProcessInfo.processInfo.environment[@"POE2_CONTROLLER_STEAM_DIR"];  // tests
    return test.length ? test : [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Steam"];
}

// Steam account folders in userdata are numbered (32-bit account ids). Others, such as "anonymous", are not accounts.
static BOOL isAccount(NSString *name) {
    return name.length && ![name isEqual:@"0"] &&
           [name rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location == NSNotFound;
}

static NSDate *modified(NSString *path) {
    return [NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL].fileModificationDate ?: NSDate.distantPast;
}

// The account to use, of several: the one Steam marks MostRecent in config/loginusers.vdf; else the only one listed
// there; else the one listed with the newest sign-in time (AutoLogin first on a tie); else the account whose settings
// Steam wrote last.
NSString *SCConfigPath(void) {
    NSString *userdata = [SteamDir() stringByAppendingPathComponent:@"userdata"];
    NSMutableDictionary<NSString *, NSString *> *files = [NSMutableDictionary dictionary];  // account -> localconfig.vdf
    for (NSString *account in [NSFileManager.defaultManager contentsOfDirectoryAtPath:userdata error:NULL]) {
        if (!isAccount(account)) continue;
        NSString *f = [userdata stringByAppendingPathComponent:[account stringByAppendingPathComponent:@"config/localconfig.vdf"]];
        if ([NSFileManager.defaultManager fileExistsAtPath:f]) files[account] = f;
    }
    if (files.count <= 1) return files.allValues.firstObject;
    NSString *users = [NSString stringWithContentsOfFile:[SteamDir() stringByAppendingPathComponent:@"config/loginusers.vdf"] encoding:NSUTF8StringEncoding error:NULL];
    NSArray *list = users ? get(SCParse(users) ?: @[], @[@"users"]) : nil;
    NSString *recent = nil, *newest = nil;
    long long newestTime = -1;
    BOOL newestAuto = NO;
    NSUInteger listed = 0;
    NSString *onlyListed = nil;
    for (NSArray *pair in [list isKindOfClass:[NSArray class]] ? list : @[]) {
        if (![pair[1] isKindOfClass:[NSArray class]]) continue;
        NSString *account = [NSString stringWithFormat:@"%llu", (unsigned long long)([pair[0] longLongValue] - 76561197960265728LL)];
        if (!files[account]) continue;
        listed++;
        onlyListed = account;
        if ([get(pair[1], @[@"MostRecent"]) isEqual:@"1"]) recent = recent ?: account;
        id ts = get(pair[1], @[@"timestamp"]);
        long long t = [ts isKindOfClass:[NSString class]] ? [ts longLongValue] : 0;
        BOOL autoLogin = [get(pair[1], @[@"AutoLogin"]) isEqual:@"1"];
        if (t > newestTime || (t == newestTime && autoLogin && !newestAuto)) { newest = account; newestTime = t; newestAuto = autoLogin; }
    }
    if (recent) return files[recent];
    if (listed == 1) return files[onlyListed];
    if (newest && newestTime > 0) return files[newest];
    NSString *best = nil;
    for (NSString *account in files)
        if (!best || [modified(files[account]) compare:modified(files[best])] == NSOrderedDescending) best = account;
    return files[best];
}

NSString *SCAccount(NSString *configPath) {
    return configPath.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent.lastPathComponent;
}

// ---------- Controller layouts chosen in Steam ----------
// Steam Controller Configs/<account>/config/configset_<controller>.vdf holds one entry per game with a layout chosen in
// Steam: "controller_config" { "<app id>" { "workshop" "<id>" | "template" "<file>" | "autosave" "1" ... } }. Such an
// entry replaces the default layout this tool gives Steam, so the controller connects but its buttons do nothing.
// "autosave" is the player's own edit of a layout, saved in config/<app id>/: harmless when it is an edit of ours (it
// still uses our "Gamepad" controls).

static NSString *ControllerConfigs(NSString *configPath) {
    return [SteamDir() stringByAppendingPathComponent:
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
    id cc = get(tree, @[@"controller_config"]);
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
        if (get(entry, @[@"workshop"])) kind = @"a community layout";
        else if (get(entry, @[@"template"])) kind = @"one of Steam's templates";
        else if (get(entry, @[@"autosave"])) { if (ownEditsAreOurs(dir)) continue; kind = @"a layout saved in Steam"; }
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
        NSMutableArray *tree = load(path, NULL);
        if (!tree || !entryFor(tree)) continue;
        NSArray *before = SCParse(SCWrite(tree));
        NSMutableArray *cc = get(tree, @[@"controller_config"]);
        NSIndexSet *mine = [cc indexesOfObjectsPassingTest:^BOOL(NSArray *pair, NSUInteger i, BOOL *stop) { (void)i; (void)stop; return [pair[0] isEqual:kApp]; }];
        [cc removeObjectsAtIndexes:mine];
        // Only this game's entry may go.
        NSMutableArray *check = SCParse(SCWrite(before));
        [(NSMutableArray *)get(check, @[@"controller_config"]) removeObjectsAtIndexes:mine];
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

BOOL SCSteamRunning(void) {
    if (NSProcessInfo.processInfo.environment[@"POE2_CONTROLLER_STEAM_DIR"].length) return NO;  // tests
    return [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.valvesoftware.steam"].count > 0;
}

static NSMutableArray *load(NSString *path, NSString **text) {
    NSString *t = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
    NSMutableArray *tree = t ? SCParse(t) : nil;
    // Only a file that comes back the same after reading and writing is edited.
    if (!tree || ![SCParse(SCWrite(tree)) isEqual:tree]) return nil;
    if (text) *text = t;
    return tree;
}

SCState SCRead(NSString *configPath, NSString *launcher) {
    SCState s = {0};
    NSMutableArray *tree = configPath ? load(configPath, NULL) : nil;
    if (!tree) return s;
    s.found = YES;
    id lo = get(tree, LaunchPath()), si = get(tree, InputPath());
    NSString *text = [lo isKindOfClass:[NSString class]] ? unesc(lo) : @"";
    s.launcherSet = [text containsString:[NSString stringWithFormat:@"\"%@\"", launcher]];
    s.otherInstall = !s.launcherSet && hasOurs(text);
    s.steamInputOn = [si isEqual:kOn];
    return s;
}

NSString *SCLaunchOptions(NSString *configPath) {
    id lo = configPath ? get(load(configPath, NULL) ?: @[], LaunchPath()) : nil;
    return [lo isKindOfClass:[NSString class]] ? unesc(lo) : nil;
}

static BOOL save(NSString *path, NSArray *before, NSArray *after, NSString **why) {
    if (!onlyOursChanged(before, after)) { if (why) *why = @"the edit would change other settings; nothing written"; return NO; }
    NSString *text = SCWrite(after);
    if (![SCParse(text) isEqual:after]) { if (why) *why = @"the edited settings don't read back; nothing written"; return NO; }
    NSString *bak = [path stringByAppendingString:@".poe2-mac-controller.bak"], *tmp = [path stringByAppendingString:@".poe2-mac-controller.new"];
    [NSFileManager.defaultManager removeItemAtPath:bak error:NULL];
    NSError *e = nil;
    if (![NSFileManager.defaultManager copyItemAtPath:path toPath:bak error:&e] ||
        ![text writeToFile:tmp atomically:NO encoding:NSUTF8StringEncoding error:&e] ||
        rename(tmp.fileSystemRepresentation, path.fileSystemRepresentation) != 0) {
        if (why) *why = e.localizedDescription ?: @"can't write Steam's settings";
        return NO;
    }
    return YES;
}

BOOL SCSet(NSString *configPath, NSString *launcher, NSString *stateFile, NSString **why) {
    if (SCSteamRunning()) { if (why) *why = @"Steam is open"; return NO; }
    NSMutableArray *tree = configPath ? load(configPath, NULL) : nil;
    if (!tree) { if (why) *why = configPath ? @"can't read Steam's settings safely" : @"no Steam account found (start Steam once)"; return NO; }
    NSArray *before = SCParse(SCWrite(tree));
    id lo = get(tree, LaunchPath()), si = get(tree, InputPath());
    NSString *prev = [lo isKindOfClass:[NSString class]] ? unesc(lo) : nil;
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
    put(tree, LaunchPath(), esc(SCWithLauncher(prev, launcher)));
    put(tree, InputPath(), kOn);
    return save(configPath, before, tree, why);
}

BOOL SCRestore(NSString *configPath, NSString *stateFile, NSString **why) {
    if (SCSteamRunning()) { if (why) *why = @"Steam is open"; return NO; }
    NSMutableArray *tree = configPath ? load(configPath, NULL) : nil;
    if (!tree) { if (why) *why = @"can't read Steam's settings safely"; return NO; }
    NSArray *before = SCParse(SCWrite(tree));
    NSDictionary *state = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:stateFile] ?: [NSData data] options:0 error:NULL];
    if (![state isKindOfClass:[NSDictionary class]]) state = @{};
    id lo = get(tree, LaunchPath());
    if ([lo isKindOfClass:[NSString class]] && hasOurs(unesc(lo))) {
        id prev = state[@"launch_options"];
        if ([prev isKindOfClass:[NSString class]] && [prev length] && ![prev isEqual:@"%command%"]) put(tree, LaunchPath(), esc(prev));
        else removeKey(tree, LaunchPath());
    }
    if (state[@"steam_input"]) {
        id prev = state[@"steam_input"];
        if ([prev isKindOfClass:[NSString class]]) put(tree, InputPath(), prev);
        else removeKey(tree, InputPath());
    }
    return save(configPath, before, tree, why);
}
