// Install logic: see Installer.h.
#import "Installer.h"

#import <AppKit/AppKit.h>
#include <sys/xattr.h>

#import "SteamConfig.h"

static NSString *const kGameAppId = @"2694490";
static NSString *const kGameBundleId = @"com.GGG.PathOfExile2";

@implementation PCStatus
- (BOOL)ready { return self.gameFound && self.gameSupported && self.installed && self.upToDate && self.launcherSet && self.steamInputOn && !self.layoutOverrides.count; }
@end

@implementation PCInstaller

+ (NSString *)dataDir { return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/poe2-mac-controller"]; }
+ (NSString *)legacyDir { return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/poe2-mac-gamepad"]; }
+ (NSString *)launcher { return [self.dataDir stringByAppendingPathComponent:@"launch.sh"]; }
+ (NSString *)library { return [self.dataDir stringByAppendingPathComponent:@"libpoe2controller.dylib"]; }
+ (NSString *)stateFile { return [self.dataDir stringByAppendingPathComponent:@"steam-previous.json"]; }
+ (NSString *)logPath { return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/poe2-mac-controller.log"]; }
+ (NSString *)resource:(NSString *)name { return [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:name]; }

// The game in whichever Steam library holds it (steamapps/libraryfolders.vdf), else Steam's default library.
+ (NSString *)gameApp {
    NSString *steam = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Steam"];
    NSMutableArray *roots = [NSMutableArray array];
    NSString *text = [NSString stringWithContentsOfFile:[steam stringByAppendingPathComponent:@"steamapps/libraryfolders.vdf"] encoding:NSUTF8StringEncoding error:NULL];
    NSArray *tree = text ? SCParse(text) : nil;
    for (NSArray *top in tree ?: @[]) {
        if (![top[1] isKindOfClass:[NSArray class]]) continue;
        for (NSArray *lib in top[1]) {
            if (![lib[1] isKindOfClass:[NSArray class]]) continue;
            NSString *path = nil; BOOL has = NO;
            for (NSArray *kv in lib[1]) {
                if ([kv[0] caseInsensitiveCompare:@"path"] == NSOrderedSame && [kv[1] isKindOfClass:[NSString class]]) path = [kv[1] stringByReplacingOccurrencesOfString:@"\\\\" withString:@"\\"];
                if ([kv[0] caseInsensitiveCompare:@"apps"] == NSOrderedSame && [kv[1] isKindOfClass:[NSArray class]])
                    for (NSArray *app in kv[1]) has |= [app[0] isEqual:kGameAppId];
            }
            if (path) [roots insertObject:path atIndex:has ? 0 : roots.count];
        }
    }
    [roots addObject:steam];
    for (NSString *root in roots) {
        NSString *app = [root stringByAppendingPathComponent:@"steamapps/common/Path of Exile 2/PathOfExileClient.app"];
        if ([NSFileManager.defaultManager fileExistsAtPath:app]) return app;
    }
    return nil;
}

+ (NSString *)run:(NSString *)tool args:(NSArray *)args {
    NSTask *t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:tool];
    t.arguments = args;
    NSPipe *p = [NSPipe pipe];
    t.standardOutput = p; t.standardError = p;
    if (![t launchAndReturnError:NULL]) return nil;
    NSData *d = [p.fileHandleForReading readDataToEndOfFile];
    [t waitUntilExit];
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}

+ (BOOL)sameFile:(NSString *)a as:(NSString *)b {
    return [NSFileManager.defaultManager contentsEqualAtPath:a andPath:b];
}

+ (NSString *)lastSession {
    NSString *log = [NSString stringWithContentsOfFile:self.logPath encoding:NSUTF8StringEncoding error:NULL];
    if (!log) return nil;
    NSArray *lines = [log componentsSeparatedByString:@"\n"];
    NSInteger start = 0;
    for (NSInteger i = (NSInteger)lines.count - 1; i >= 0; i--) if ([lines[i] containsString:@"poe2-mac-controller"] && [lines[i] containsString:@" loaded"]) { start = i; break; }
    NSRegularExpression *keep = [NSRegularExpression regularExpressionWithPattern:
        @"loaded|installed:|unavailable|not installing|steam input: (ready|still|no controller)|haptic clips|rumble.*(unavailable|can't)|controller (dis)?connected|error"
        options:0 error:NULL];
    NSMutableArray *out = [NSMutableArray array];
    for (NSInteger i = start; i < (NSInteger)lines.count && out.count < 12; i++)
        if ([keep firstMatchInString:lines[i] options:0 range:NSMakeRange(0, [lines[i] length])]) [out addObject:lines[i]];
    return [out componentsJoinedByString:@"\n"];
}

+ (PCStatus *)status {
    PCStatus *s = [PCStatus new];
    NSString *app = self.gameApp;
    s.gameFound = app != nil;
    s.gamePath = app.stringByDeletingLastPathComponent;
    if (app) {
        NSString *out = [self run:[self resource:@"verify"] args:@[[app stringByAppendingPathComponent:@"Contents/MacOS/Path of Exile 2"]]];
        NSString *last = [[out stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsSeparatedByString:@"\n"].lastObject;
        s.gameSupported = [last hasPrefix:@"OK:"];
        s.gameCheck = last;
    }
    s.installed = [NSFileManager.defaultManager fileExistsAtPath:self.library] && [NSFileManager.defaultManager isExecutableFileAtPath:self.launcher];
    s.upToDate = s.installed && [self sameFile:self.library as:[self resource:@"libpoe2controller.dylib"]] &&
                 [self sameFile:self.launcher as:[self resource:@"launch.sh"]];
    NSString *cfg = SCConfigPath();
    SCState st = SCRead(cfg, self.launcher);
    s.steamFound = st.found;
    s.launcherSet = st.launcherSet;
    s.otherInstall = st.otherInstall;
    s.steamInputOn = st.steamInputOn;
    s.layoutOverrides = SCLayoutOverrides(cfg);
    s.steamRunning = SCSteamRunning();
    s.gameRunning = [NSRunningApplication runningApplicationsWithBundleIdentifier:kGameBundleId].count > 0;
    s.lastSession = self.lastSession;
    return s;
}

// Copies with a new file and a rename: a running game keeps the library it loaded.
+ (BOOL)put:(NSString *)src to:(NSString *)dst error:(NSError **)e {
    NSString *tmp = [dst stringByAppendingString:@".new"];
    [NSFileManager.defaultManager removeItemAtPath:tmp error:NULL];
    if (![NSFileManager.defaultManager copyItemAtPath:src toPath:tmp error:e]) return NO;
    return rename(tmp.fileSystemRepresentation, dst.fileSystemRepresentation) == 0;
}

// A downloaded app's files carry the quarantine flag; the game would refuse a quarantined library.
+ (void)unquarantine:(NSString *)path {
    removexattr(path.fileSystemRepresentation, "com.apple.quarantine", XATTR_NOFOLLOW);
    NSDirectoryEnumerator *en = [NSFileManager.defaultManager enumeratorAtPath:path];
    for (NSString *rel in en) removexattr([path stringByAppendingPathComponent:rel].fileSystemRepresentation, "com.apple.quarantine", XATTR_NOFOLLOW);
}

+ (PCInstallResult)install:(NSString **)message {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (!self.gameApp) { if (message) *message = @"Path of Exile 2 isn't installed in Steam on this Mac."; return PCFailed; }
    NSError *e = nil;
    if (![fm createDirectoryAtPath:self.dataDir withIntermediateDirectories:YES attributes:nil error:&e] ||
        ![self put:[self resource:@"libpoe2controller.dylib"] to:self.library error:&e] ||
        ![self put:[self resource:@"launch.sh"] to:self.launcher error:&e]) {
        if (message) *message = [NSString stringWithFormat:@"Couldn't copy the files: %@", e.localizedDescription];
        return PCFailed;
    }
    [fm setAttributes:@{NSFilePosixPermissions: @0755} ofItemAtPath:self.launcher error:NULL];
    NSString *layouts = [self.dataDir stringByAppendingPathComponent:@"steam_input"], *tmp = [layouts stringByAppendingString:@".new"];
    [fm removeItemAtPath:tmp error:NULL];
    if (![fm copyItemAtPath:[self resource:@"steam_input"] toPath:tmp error:&e]) {
        if (message) *message = [NSString stringWithFormat:@"Couldn't copy the controller layouts: %@", e.localizedDescription];
        return PCFailed;
    }
    [fm removeItemAtPath:layouts error:NULL];
    [fm moveItemAtPath:tmp toPath:layouts error:NULL];
    [fm removeItemAtPath:[self.dataDir stringByAppendingPathComponent:@"haptics"] error:NULL];  // older versions' extracted clips
    [self unquarantine:self.dataDir];
    // An install from before the rename: keep its saved original Steam settings (uninstall puts them back).
    NSString *legacyState = [self.legacyDir stringByAppendingPathComponent:@"steam-previous.json"];
    if ([fm fileExistsAtPath:legacyState] && ![fm fileExistsAtPath:self.stateFile]) [fm moveItemAtPath:legacyState toPath:self.stateFile error:NULL];
    SCState st = SCRead(SCConfigPath(), self.launcher);
    if (st.launcherSet && st.steamInputOn) { [self dropLegacy]; if (message) *message = @"Installed."; return PCInstalled; }
    if (SCSteamRunning()) {
        if (message) *message = @"Installed. Steam must be closed once to set the game's launch option and Steam Input.";
        return PCNeedsSteamClosed;
    }
    return [self applySteamSettings:message] ? PCInstalled : PCFailed;
}

+ (BOOL)applySteamSettings:(NSString **)message {
    NSString *why = nil;
    if (!SCSet(SCConfigPath(), self.launcher, self.stateFile, &why)) {
        if (message) *message = [NSString stringWithFormat:@"Couldn't set Steam's settings: %@.", why];
        return NO;
    }
    [self dropLegacy];
    if (message) *message = @"Installed. Start Path of Exile 2 from Steam and press a button on the controller.";
    return YES;
}

+ (void)dropLegacy {  // the old folder goes once Steam points to the new launcher
    if (SCRead(SCConfigPath(), self.launcher).launcherSet) [NSFileManager.defaultManager removeItemAtPath:self.legacyDir error:NULL];
}

+ (BOOL)useOurLayout:(NSString **)message {
    NSString *why = nil;
    if (!SCClearLayoutOverrides(SCConfigPath(), &why)) {
        if (message) *message = [why isEqual:@"Steam is open"] ? @"Steam must be closed to change its controller layouts."
                                                               : [NSString stringWithFormat:@"Couldn't change Steam's controller layouts: %@", why];
        return NO;
    }
    if (message) *message = @"Steam will use this tool's controller layout for Path of Exile 2. Open Steam and start the game.";
    return YES;
}

+ (BOOL)uninstall:(NSString **)message {
    if ([NSRunningApplication runningApplicationsWithBundleIdentifier:kGameBundleId].count) {
        if (message) *message = @"Quit Path of Exile 2 first."; return NO;
    }
    NSString *cfg = SCConfigPath();
    SCState st = SCRead(cfg, self.launcher);
    if (st.launcherSet || st.otherInstall || [NSFileManager.defaultManager fileExistsAtPath:self.stateFile]) {
        if (SCSteamRunning()) { if (message) *message = @"Steam must be closed to put its settings back."; return NO; }
        NSString *why = nil;
        if (!SCRestore(cfg, self.stateFile, &why)) { if (message) *message = [NSString stringWithFormat:@"Couldn't restore Steam's settings: %@.", why]; return NO; }
    }
    [NSFileManager.defaultManager removeItemAtPath:self.dataDir error:NULL];
    [NSFileManager.defaultManager removeItemAtPath:self.legacyDir error:NULL];
    if (message) *message = @"Uninstalled. Steam's settings for the game are back to what they were.";
    return YES;
}

+ (BOOL)quitSteamWaiting:(NSTimeInterval)seconds {
    for (NSRunningApplication *a in [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.valvesoftware.steam"]) [a terminate];
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (SCSteamRunning() && [until timeIntervalSinceNow] > 0) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.25]];
    // Steam writes its settings as it exits: give the file a moment to settle.
    if (!SCSteamRunning()) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.0]];
    return !SCSteamRunning();
}

@end
