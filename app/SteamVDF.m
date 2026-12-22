// Steam localconfig.vdf editing: see SteamVDF.h.
#import "SteamVDF.h"

#import <AppKit/AppKit.h>

// ---------- KeyValues text ----------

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

id SVGet(NSArray *node, NSArray<NSString *> *path) {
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

void SVPut(NSMutableArray *node, NSArray<NSString *> *path, NSString *value) {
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

void SVRemove(NSMutableArray *node, NSArray<NSString *> *path) {
    id parent = SVGet(node, [path subarrayWithRange:NSMakeRange(0, path.count - 1)]);
    if (![parent isKindOfClass:[NSMutableArray class]]) return;
    NSIndexSet *gone = [parent indexesOfObjectsPassingTest:^BOOL(NSArray *p, NSUInteger i, BOOL *stop) {
        (void)i; (void)stop; return [p[0] caseInsensitiveCompare:path.lastObject] == NSOrderedSame;
    }];
    [parent removeObjectsAtIndexes:gone];
}

NSString *SVEscape(NSString *s) {
    return [[s stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"] stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
}
NSString *SVUnescape(NSString *s) {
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
NSString *SVSteamDir(void) {
    NSString *test = NSProcessInfo.processInfo.environment[@"POE2_STEAM_DIR"];  // tests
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
NSString *SVConfigPath(void) {
    NSString *userdata = [SVSteamDir() stringByAppendingPathComponent:@"userdata"];
    NSMutableDictionary<NSString *, NSString *> *files = [NSMutableDictionary dictionary];  // account -> localconfig.vdf
    for (NSString *account in [NSFileManager.defaultManager contentsOfDirectoryAtPath:userdata error:NULL]) {
        if (!isAccount(account)) continue;
        NSString *f = [userdata stringByAppendingPathComponent:[account stringByAppendingPathComponent:@"config/localconfig.vdf"]];
        if ([NSFileManager.defaultManager fileExistsAtPath:f]) files[account] = f;
    }
    if (files.count <= 1) return files.allValues.firstObject;
    NSString *users = [NSString stringWithContentsOfFile:[SVSteamDir() stringByAppendingPathComponent:@"config/loginusers.vdf"] encoding:NSUTF8StringEncoding error:NULL];
    NSArray *list = users ? SVGet(SCParse(users) ?: @[], @[@"users"]) : nil;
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
        if ([SVGet(pair[1], @[@"MostRecent"]) isEqual:@"1"]) recent = recent ?: account;
        id ts = SVGet(pair[1], @[@"timestamp"]);
        long long t = [ts isKindOfClass:[NSString class]] ? [ts longLongValue] : 0;
        BOOL autoLogin = [SVGet(pair[1], @[@"AutoLogin"]) isEqual:@"1"];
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

NSString *SVAccount(NSString *configPath) {
    return configPath.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent.lastPathComponent;
}

BOOL SVSteamRunning(void) {
    if (NSProcessInfo.processInfo.environment[@"POE2_STEAM_DIR"].length)  // tests
        return [NSProcessInfo.processInfo.environment[@"POE2_TEST_STEAM_RUNNING"] isEqual:@"1"];
    return [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.valvesoftware.steam"].count > 0;
}

NSMutableArray *SVLoad(NSString *path, NSString **text) {
    NSString *t = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
    NSMutableArray *tree = t ? SCParse(t) : nil;
    // Only a file that comes back the same after reading and writing is edited.
    if (!tree || ![SCParse(SCWrite(tree)) isEqual:tree]) return nil;
    if (text) *text = t;
    return tree;
}

NSArray<NSString *> *SVLaunchPath(void) {
    return @[@"UserLocalConfigStore", @"Software", @"Valve", @"Steam", @"apps", @"2694490", @"LaunchOptions"];
}

// Every key of before is in after with the same value (and nothing new), apart from the allowed ones.
static BOOL onlyAllowedChanged(NSArray *before, NSArray *after, NSArray<NSArray<NSString *> *> *allowed) {
    NSMutableDictionary *a = [NSMutableDictionary dictionary], *b = [NSMutableDictionary dictionary];
    flatten(before, @"", a);
    flatten(after, @"", b);
    for (NSArray *path in allowed) { NSString *k = flatKey(path); [a removeObjectForKey:k]; [b removeObjectForKey:k]; }
    return [a isEqualToDictionary:b];
}

BOOL SVSave(NSString *path, NSArray *before, NSArray *after, NSArray<NSArray<NSString *> *> *allowed, NSString **why) {
    if (!onlyAllowedChanged(before, after, allowed)) { if (why) *why = @"the edit would change other settings; nothing written"; return NO; }
    NSString *text = SCWrite(after);
    if (![SCParse(text) isEqual:after]) { if (why) *why = @"the edited settings don't read back; nothing written"; return NO; }
    NSString *bak = [path stringByAppendingString:@".poe2-mac.bak"], *tmp = [path stringByAppendingString:@".poe2-mac.new"];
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
