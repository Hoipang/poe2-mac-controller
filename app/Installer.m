// Install logic: see Installer.h.
#import "Installer.h"

#import <AppKit/AppKit.h>
#include <sys/xattr.h>

#import "AppSettings.h"
#import "SteamConfig.h"
#import "SteamVDF.h"

static NSString *const kGameAppId = @"2694490";
static NSString *const kGameBundleId = @"com.GGG.PathOfExile2";

// The test hooks below count only with a stand-in Steam (POE2_STEAM_DIR): a stray variable can't change a real install.
static BOOL testing(void) { return [NSProcessInfo.processInfo.environment[@"POE2_STEAM_DIR"] length] > 0; }

// With a stand-in Steam the game counts as running only if POE2_TEST_GAME_RUNNING=1.
static BOOL gameRunning(void) {
    if (testing()) return [NSProcessInfo.processInfo.environment[@"POE2_TEST_GAME_RUNNING"] isEqual:@"1"];
    return [NSRunningApplication runningApplicationsWithBundleIdentifier:kGameBundleId].count > 0;
}

@implementation PCStatus
- (BOOL)launcherSet { return self.host == SLHostSelf || self.host == SLHostPeer; }
- (BOOL)ready { return self.gameFound && self.gameSupported && self.installed && self.upToDate && self.launcherSet && !self.settingsPending && self.steamInputOn && !self.layoutOverrides.count; }
@end

@implementation PCInstaller

+ (NSString *)dataDir { return SLFolder(SLController); }
+ (NSString *)legacyDir { return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/poe2-mac-gamepad"]; }
+ (NSString *)launcher { return SLLauncher(SLController); }
// What launch.sh (an Apple Silicon program, scripts/launch.c) runs: the launcher script itself.
+ (NSString *)launcherScript { return [self.dataDir stringByAppendingPathComponent:@"launch.zsh"]; }
+ (NSString *)library { return SLLibrary(SLController); }
+ (NSString *)stateFile { return [self.dataDir stringByAppendingPathComponent:@"steam-previous.json"]; }  // Steam Input's previous value
+ (NSString *)launchRecord { return [self.dataDir stringByAppendingPathComponent:@"launch-previous.json"]; }  // SharedLaunch's
+ (NSString *)logPath { return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/poe2-mac-controller.log"]; }
+ (NSString *)resource:(NSString *)name {
    NSString *dir = testing() ? NSProcessInfo.processInfo.environment[@"POE2_CONTROLLER_RESOURCES"] : nil;  // tests: the app's files without the .app
    return [(dir.length ? dir : NSBundle.mainBundle.resourcePath) stringByAppendingPathComponent:name];
}

// The game in whichever Steam library holds it (steamapps/libraryfolders.vdf), else Steam's default library.
+ (NSString *)gameApp {
    NSString *steam = SVSteamDir();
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
                 [self sameFile:self.launcher as:[self resource:@"launch.sh"]] &&
                 [self sameFile:self.launcherScript as:[self resource:@"launch.zsh"]] &&
                 [NSFileManager.defaultManager fileExistsAtPath:[self.dataDir stringByAppendingPathComponent:@"peer"]];
    NSString *cfg = SCConfigPath();
    SLState sl = SLRead(cfg, SLController);
    s.steamFound = sl.found;
    s.host = sl.host;
    s.peerInstalled = sl.peerInstalled;
    s.peerTooOld = sl.peerTooOld;
    s.settingsPending = [self settingsOnLine:cfg];
    s.steamInputOn = SCRead(cfg).steamInputOn;
    s.layoutOverrides = SCLayoutOverrides(cfg);
    s.steamRunning = SCSteamRunning();
    s.gameRunning = gameRunning();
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
    NSString *gate = SLGate(SLController);  // PoE2 Mac Boost from before the shared launch rules
    if (gate) { if (message) *message = gate; return PCFailed; }
    NSError *e = nil;
    if (![fm createDirectoryAtPath:self.dataDir withIntermediateDirectories:YES attributes:nil error:&e] ||
        ![self put:[self resource:@"libpoe2controller.dylib"] to:self.library error:&e] ||
        ![self put:[self resource:@"launch.zsh"] to:self.launcherScript error:&e] ||  // before launch.sh, which runs it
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
    [self migrateState];
    NSString *why = nil;
    if (!SLWritePeerFile(SLController, &why)) {
        if (message) *message = [NSString stringWithFormat:@"Couldn't copy the files: %@", why];
        return PCFailed;
    }
    if (SCSteamRunning()) {
        NSString *cfg = SCConfigPath();
        SLHost h = SLRead(cfg, SLController).host;
        BOOL lineSet = (h == SLHostSelf || h == SLHostPeer) && ![self settingsOnLine:cfg];
        if (lineSet && SCRead(cfg).steamInputOn) { [self dropLegacy]; if (message) *message = @"Installed."; return PCInstalled; }
        if (message) *message = @"Installed. Steam must be closed once to set the game's launch option and Steam Input.";
        return PCNeedsSteamClosed;
    }
    return [self applySteamSettings:message] ? PCInstalled : PCFailed;
}

+ (BOOL)applySteamSettings:(NSString **)message {
    NSString *cfg = SCConfigPath(), *why = nil;
    NSDictionary<NSString *, NSString *> *found = nil;
    [self migrateState];
    if (!SLInstall(cfg, SLController, &found, &why) || ![self keepSettings:found why:&why] || !SCSetInput(cfg, self.stateFile, &why)) {
        if (message) *message = [NSString stringWithFormat:@"Couldn't set Steam's settings: %@.", why];
        return NO;
    }
    [self dropLegacy];
    if (message) *message = @"Installed. Start Path of Exile 2 from Steam and press a button on the controller.";
    return YES;
}

+ (void)dropLegacy {  // the old folder goes once Steam points to the new launcher
    SLHost h = SLRead(SCConfigPath(), SLController).host;
    if (h == SLHostSelf || h == SLHostPeer) [NSFileManager.defaultManager removeItemAtPath:self.legacyDir error:NULL];
}

// 0.1.2 kept the launch option from before it in steam-previous.json, next to Steam Input's. It now lives in
// launch-previous.json (SharedLaunch), which moves with whichever project's launcher is on the line.
+ (void)migrateState {
    NSData *d = [NSData dataWithContentsOfFile:self.stateFile];
    NSDictionary *state = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
    if (![state isKindOfClass:[NSDictionary class]] || !state[@"launch_options"]) return;
    if (![NSFileManager.defaultManager fileExistsAtPath:self.launchRecord] &&
        ![[NSJSONSerialization dataWithJSONObject:@{@"launch_options": state[@"launch_options"]} options:0 error:NULL] writeToFile:self.launchRecord atomically:YES])
        return;  // left as it was: tried again next time
    NSMutableDictionary *rest = [state mutableCopy];
    [rest removeObjectForKey:@"launch_options"];
    [[NSJSONSerialization dataWithJSONObject:rest options:0 error:NULL] writeToFile:self.stateFile atomically:YES];
}

// Settings 0.1.2 took from the launch option (POE2_CONTROLLER_*=value after its launcher), as it read them.
+ (BOOL)keepSettings:(NSDictionary<NSString *, NSString *> *)found why:(NSString **)why {
    NSMutableDictionary *v = [PCSettingsRead() mutableCopy];
    BOOL any = NO;
    NSString *off = found[@"POE2_CONTROLLER_DISABLE"];
    if (off.length && ![off isEqual:@"0"]) { v[@"enabled"] = @NO; any = YES; }
    NSDictionary *zeroIsOff = @{@"POE2_CONTROLLER_RUMBLE": @"rumble", @"POE2_CONTROLLER_PANEL_FIX": @"panel_fix", @"POE2_CONTROLLER_MENU_ICON": @"menu_icon"};
    for (NSString *name in zeroIsOff) if ([found[name] isEqual:@"0"]) { v[zeroIsOff[name]] = @NO; any = YES; }
    return !any || PCSettingsWrite(v, why);
}

// Settings left after a launcher of ours on the line (from 0.1.2): Install moves them to settings.json.
+ (BOOL)settingsOnLine:(NSString *)cfg {
    id lo = cfg ? SVGet(SVLoad(cfg, NULL) ?: @[], SVLaunchPath()) : nil;
    NSString *line = [lo isKindOfClass:[NSString class]] ? SVUnescape(lo) : @"";
    return [line rangeOfString:@"/launch\\.sh\"\\s+POE2_[A-Z_]+=" options:NSRegularExpressionSearch].location != NSNotFound;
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
    if (gameRunning()) {
        if (message) *message = @"Quit Path of Exile 2 first."; return NO;
    }
    [self migrateState];
    NSString *cfg = SCConfigPath(), *why = nil;
    SLHost was = SLRead(cfg, SLController).host;
    if (!SLUninstall(cfg, SLController, &why) || !SCRestoreInput(cfg, self.stateFile, &why)) {
        if (message) *message = [why isEqual:@"Steam is open"] ? @"Steam must be closed to put its settings back."
                                                               : [NSString stringWithFormat:@"Couldn't restore Steam's settings: %@.", why];
        return NO;
    }
    [NSFileManager.defaultManager removeItemAtPath:self.dataDir error:NULL];  // settings.json included
    [NSFileManager.defaultManager removeItemAtPath:self.legacyDir error:NULL];
    // From the line as it is now: boost's launcher (handed over, or it was host already) or none of ours (restored).
    BOOL peerHost = SLRead(cfg, SLController).host == SLHostPeer;
    if (message) *message = peerHost && was != SLHostPeer ? [NSString stringWithFormat:@"Uninstalled. The game's launch option is now %@'s; Steam Input is back to what it was.", SLName(SLBoost)]
                          : peerHost ? [NSString stringWithFormat:@"Uninstalled. %@ stays set up in Steam; Steam Input is back to what it was.", SLName(SLBoost)]
                          : @"Uninstalled. Steam's settings for the game are back to what they were.";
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
