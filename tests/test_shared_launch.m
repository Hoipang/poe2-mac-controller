// The shared launch option rules (app/SharedLaunch.m) on a stand-in Steam folder and a stand-in home: first install
// becomes host, a second install leaves the line alone, uninstalling the host hands over or restores, in every order,
// keeping other tools' options and other games' settings. Shared, byte-identical, with poe2-mac-boost.
#import <Foundation/Foundation.h>

#import "SharedLaunch.h"
#import "SteamVDF.h"

static int fails;
#define CHECK(c, ...) do { if (c) { printf("  ok   "); } else { printf("  FAIL "); fails++; } printf(__VA_ARGS__); printf("\n"); } while (0)

static NSString *cfg;
static int othersChanged, operations;

// localconfig.vdf with another game's options, another block, and (unless nil) Path of Exile 2's launch options.
static NSString *config(NSString *launchOptions) {
    NSMutableString *s = [NSMutableString stringWithString:@"\"UserLocalConfigStore\"\n{\n\t\"friends\"\n\t{\n\t\t\"name\"\t\t\"someone\"\n\t}\n"
                                                           @"\t\"Software\"\n\t{\n\t\t\"Valve\"\n\t\t{\n\t\t\t\"Steam\"\n\t\t\t{\n\t\t\t\t\"apps\"\n\t\t\t\t{\n"
                                                           @"\t\t\t\t\t\"730\"\n\t\t\t\t\t{\n\t\t\t\t\t\t\"LaunchOptions\"\t\t\"-novid\"\n\t\t\t\t\t}\n"];
    [s appendString:@"\t\t\t\t\t\"2694490\"\n\t\t\t\t\t{\n\t\t\t\t\t\t\"LastPlayed\"\t\t\"1765000000\"\n"];
    if (launchOptions) [s appendFormat:@"\t\t\t\t\t\t\"LaunchOptions\"\t\t\"%@\"\n", SVEscape(launchOptions)];
    [s appendString:@"\t\t\t\t\t}\n\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n\t\"apps\"\n\t{\n\t\t\"2694490\"\n\t\t{\n\t\t}\n\t}\n}\n"];
    return s;
}
static NSString *file(void) { return [NSString stringWithContentsOfFile:cfg encoding:NSUTF8StringEncoding error:NULL]; }
static void setLine(NSString *line) { [config(line) writeToFile:cfg atomically:YES encoding:NSUTF8StringEncoding error:NULL]; }
static NSString *line(void) {
    id lo = SVGet(SCParse(file()) ?: @[], SVLaunchPath());
    return [lo isKindOfClass:[NSString class]] ? SVUnescape(lo) : nil;
}
static const char *shown(void) {  // the line, with the stand-in home's folders shortened
    NSString *l = line();
    if (!l) return "(none)";
    l = [l stringByReplacingOccurrencesOfString:SLFolder(SLController) withString:@"<controller>"];
    return [l stringByReplacingOccurrencesOfString:SLFolder(SLBoost) withString:@"<boost>"].UTF8String;
}
static NSString *quoted(SLProject p) { return [NSString stringWithFormat:@"\"%@\"", SLLauncher(p)]; }
static NSString *hosted(NSString *pattern, SLProject p) { return [pattern stringByReplacingOccurrencesOfString:@"<L>" withString:quoted(p)]; }
static NSString *previousFile(SLProject p) { return [SLFolder(p) stringByAppendingPathComponent:@"launch-previous.json"]; }
static BOOL exists(NSString *path) { return [NSFileManager.defaultManager fileExistsAtPath:path]; }
static id previous(SLProject p) {  // launch-previous.json's value; nil if no file
    NSData *d = [NSData dataWithContentsOfFile:previousFile(p)];
    NSDictionary *j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
    return [j isKindOfClass:[NSDictionary class]] ? j[@"launch_options"] : nil;
}

// Counts operations that changed another game's options or another block (other_games_untouched).
static void checkOthers(void) {
    NSArray *t = SCParse(file()) ?: @[];
    operations++;
    if (![SVGet(t, @[@"UserLocalConfigStore", @"Software", @"Valve", @"Steam", @"apps", @"730", @"LaunchOptions"]) isEqual:@"-novid"] ||
        ![SVGet(t, @[@"UserLocalConfigStore", @"friends", @"name"]) isEqual:@"someone"] ||
        ![SVGet(t, @[@"UserLocalConfigStore", @"Software", @"Valve", @"Steam", @"apps", @"2694490", @"LastPlayed"]) isEqual:@"1765000000"])
        othersChanged++;
}

// An installed project's files: folder, launch.sh, library, and (if it follows these rules) the peer file.
static void fakeInstall(SLProject p, BOOL withPeerFile) {
    [NSFileManager.defaultManager createDirectoryAtPath:SLFolder(p) withIntermediateDirectories:YES attributes:nil error:NULL];
    static const unsigned char machO[] = {0xcf, 0xfa, 0xed, 0xfe};  // launch.sh is an Apple Silicon program (scripts/launch.c)
    [[NSData dataWithBytes:machO length:sizeof machO] writeToFile:SLLauncher(p) atomically:YES];
    [@"" writeToFile:SLLibrary(p) atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    if (withPeerFile) SLWritePeerFile(p, NULL);
}
static void removeFiles(SLProject p) { [NSFileManager.defaultManager removeItemAtPath:SLFolder(p) error:NULL]; }
static void reset(NSString *launchOptions) { removeFiles(SLController); removeFiles(SLBoost); setLine(launchOptions); }

static BOOL install(SLProject p) {
    fakeInstall(p, YES);
    NSString *why = nil;
    BOOL ok = !SLGate(p) && SLInstall(cfg, p, NULL, &why);
    if (!ok) printf("       install %s: %s\n", SLName(p).UTF8String, why.UTF8String ?: "");
    checkOthers();
    return ok;
}
static BOOL uninstall(SLProject p) {
    NSString *why = nil;
    BOOL ok = SLUninstall(cfg, p, &why);
    if (!ok) printf("       uninstall %s: %s\n", SLName(p).UTF8String, why.UTF8String ?: "");
    if (ok && exists(previousFile(p))) { printf("       uninstall %s: launch-previous.json left behind\n", SLName(p).UTF8String); ok = NO; }
    removeFiles(p);  // the caller's job
    checkOthers();
    return ok;
}

static NSUInteger launchers(NSString *l) {
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"\"[^\"]*poe2-mac-(?:controller|gamepad|boost)[^\"]*/launch\\.sh\"" options:0 error:NULL];
    return l ? [re numberOfMatchesInString:l options:0 range:NSMakeRange(0, l.length)] : 0;
}
// After a step: exactly one launcher of ours, an installed project's, and the record of the original line in its folder only.
static BOOL oneInstalledHost(void) {
    NSString *l = line();
    if (launchers(l) != 1) return NO;
    for (SLProject p = SLController; p <= SLBoost; p++)
        if (exists(SLLibrary(p)) && [l containsString:quoted(p)])
            return exists(previousFile(p)) && !exists(previousFile(p == SLController ? SLBoost : SLController));
    return NO;
}

// Install a, install b, reinstall a, uninstall first, uninstall the other. NULL if every step ends right; else the step.
static const char *sequence(NSString *original, SLProject a, SLProject b, SLProject firstOut, BOOL (^each)(void)) {
    reset(original);
    NSString *before = file();
    SLProject steps[] = {a, b, a};
    for (int i = 0; i < 3; i++)
        if (!install(steps[i]) || !oneInstalledHost() || (each && !each())) return i == 0 ? "first install" : i == 1 ? "second install" : "reinstall";
    SLProject lastOut = firstOut == a ? b : a;
    if (!uninstall(firstOut) || !oneInstalledHost() || (each && !each())) return "first uninstall";
    if (!uninstall(lastOut) || (each && !each())) return "last uninstall";
    if (![SCParse(file()) isEqual:SCParse(before)]) return "last uninstall: not the original";
    return NULL;
}

int main(void) {
    @autoreleasepool {
        printf("shared launch option\n");
        NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
        NSString *home = [root stringByAppendingPathComponent:@"home"], *steam = [root stringByAppendingPathComponent:@"steam"];
        // NSHomeDirectory() follows CFFIXED_USER_HOME, not HOME: set both before anything asks.
        setenv("HOME", home.fileSystemRepresentation, 1);
        setenv("CFFIXED_USER_HOME", home.fileSystemRepresentation, 1);
        setenv("POE2_STEAM_DIR", steam.fileSystemRepresentation, 1);
        unsetenv("POE2_TEST_STEAM_RUNNING");
        NSString *dir = [steam stringByAppendingPathComponent:@"userdata/12345/config"];
        cfg = [dir stringByAppendingPathComponent:@"localconfig.vdf"];
        [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
        NSString *why = nil;

        CHECK([SLFolder(SLController) isEqual:[home stringByAppendingPathComponent:@"Library/Application Support/poe2-mac-controller"]] &&
              [SLLibrary(SLBoost) isEqual:[home stringByAppendingPathComponent:@"Library/Application Support/poe2-mac-boost/libpoe2boost.dylib"]] &&
              [SLLauncher(SLBoost).lastPathComponent isEqual:@"launch.sh"] && [SLLibrary(SLController).lastPathComponent isEqual:@"libpoe2controller.dylib"],
              "folders, launchers and libraries in the home folder");
        fakeInstall(SLBoost, YES);
        CHECK([[NSString stringWithContentsOfFile:[SLFolder(SLBoost) stringByAppendingPathComponent:@"peer"] encoding:NSUTF8StringEncoding error:NULL] isEqual:@"1\n"],
              "peer file holds the protocol version");

        // first_install_becomes_host
        NSArray *originals = @[@"-novid %command%", @"%command% --x", NSNull.null];
        NSArray *expected = @[hosted(@"-novid <L> %command%", SLBoost), hosted(@"<L> %command% --x", SLBoost), hosted(@"<L> %command%", SLBoost)];
        for (NSUInteger i = 0; i < originals.count; i++) {
            NSString *o = originals[i] == NSNull.null ? nil : originals[i];
            reset(o);
            BOOL ok = install(SLBoost);
            CHECK(ok && [line() isEqual:expected[i]] && [previous(SLBoost) isEqual:originals[i]] && SLRead(cfg, SLBoost).host == SLHostSelf,
                  "first_install_becomes_host: '%s' -> '%s', saved %s", o.UTF8String ?: "", shown(), [previous(SLBoost) description].UTF8String);
        }

        // second_install_keeps_host
        reset(@"-novid %command%");
        install(SLController);
        NSString *unchanged = file();
        CHECK(install(SLBoost) && [file() isEqual:unchanged] && !exists(previousFile(SLBoost)) && SLRead(cfg, SLBoost).host == SLHostPeer,
              "second_install_keeps_host: line unchanged, nothing saved for the second");

        // uninstall_non_host_leaves_line
        CHECK(uninstall(SLBoost) && [file() isEqual:unchanged] && [previous(SLController) isEqual:@"-novid %command%"],
              "uninstall_non_host_leaves_line");

        // uninstall_host_hands_over
        reset(@"-a %command% -b");
        install(SLController);
        install(SLBoost);
        CHECK(uninstall(SLController) && [line() isEqual:hosted(@"-a <L> %command% -b", SLBoost)] && [previous(SLBoost) isEqual:@"-a %command% -b"] && !exists(previousFile(SLController)),
              "uninstall_host_hands_over: %s", shown());

        // uninstall_last_restores
        for (NSString *o in @[@"-nologo", @"%command% --nologo \"-x\""]) {
            reset(o);
            NSString *before = file();
            install(SLBoost);
            CHECK(uninstall(SLBoost) && [SCParse(file()) isEqual:SCParse(before)] && [line() isEqual:o], "uninstall_last_restores: '%s'", shown());
        }
        reset(nil);
        NSString *before = file();
        install(SLBoost);
        CHECK(uninstall(SLBoost) && [SCParse(file()) isEqual:SCParse(before)] && !line(), "uninstall_last_restores: none before, key removed");

        // every_order_ends_right
        for (NSString *o in @[@"", @"-novid %command%", @"-nologo"]) {
            SLProject orders[4][3] = {{SLController, SLBoost, SLController}, {SLController, SLBoost, SLBoost},
                                      {SLBoost, SLController, SLBoost}, {SLBoost, SLController, SLController}};
            for (int i = 0; i < 4; i++) {
                const char *bad = sequence(o.length ? o : nil, orders[i][0], orders[i][1], orders[i][2], nil);
                CHECK(!bad, "every_order_ends_right: '%s', %s then %s, %s out first%s%s", o.UTF8String, SLName(orders[i][0]).UTF8String,
                      SLName(orders[i][1]).UTF8String, SLName(orders[i][2]).UTF8String, bad ? ": " : "", bad ?: "");
            }
        }

        // settings_on_line_are_returned
        reset(@"\"/x/poe2-mac-controller/launch.sh\" POE2_CONTROLLER_RUMBLE=0 %command%");
        fakeInstall(SLController, YES);
        NSDictionary *s = nil, *rumble = @{@"POE2_CONTROLLER_RUMBLE": @"0"};
        CHECK(SLInstall(cfg, SLController, &s, &why) && [s isEqual:rumble] && [line() isEqual:hosted(@"<L> %command%", SLController)],
              "settings_on_line_are_returned: %s, line %s", [[s.allKeys componentsJoinedByString:@" "] stringByAppendingFormat:@"=%@", s.allValues.firstObject].UTF8String, shown());
        checkOthers();
        setLine(hosted(@"-a <L> POE2_CONTROLLER_PANEL_FIX=1 POE2_CONTROLLER_MENU_ICON=0 %command%", SLController));
        NSDictionary *two = @{@"POE2_CONTROLLER_PANEL_FIX": @"1", @"POE2_CONTROLLER_MENU_ICON": @"0"};
        CHECK(SLInstall(cfg, SLController, &s, &why) && [s isEqual:two] && [line() isEqual:hosted(@"-a <L> %command%", SLController)],
              "settings_on_line_are_returned: already host, settings taken off in place: %s", shown());
        checkOthers();
        unchanged = file();
        CHECK(SLInstall(cfg, SLController, &s, &why) && s.count == 0 && [file() isEqual:unchanged], "no settings: empty, nothing written");

        // settings_left_for_their_owner: a caller not collecting settings (settings NULL) leaves them on the line when
        // the line already has a host, so the other project still finds its own.
        reset(nil);
        fakeInstall(SLController, YES);
        setLine(hosted(@"-a <L> POE2_CONTROLLER_RUMBLE=0 %command%", SLController));
        unchanged = file();
        CHECK(install(SLBoost) && [file() isEqual:unchanged] && SLRead(cfg, SLBoost).host == SLHostPeer,
              "settings_left_for_their_owner: the other's launcher is host: line unchanged: %s", shown());
        setLine(hosted(@"-a <L> POE2_CONTROLLER_RUMBLE=0 %command%", SLBoost));
        unchanged = file();
        CHECK(install(SLBoost) && [file() isEqual:unchanged], "settings_left_for_their_owner: already host: line unchanged: %s", shown());
        CHECK(SLInstall(cfg, SLController, &s, &why) && [s isEqual:rumble] && [line() isEqual:hosted(@"-a <L> %command%", SLBoost)],
              "settings_left_for_their_owner: the owner still collects them: %s", shown());
        checkOthers();

        // old_peer_blocks_install
        reset(nil);
        fakeInstall(SLController, NO);
        SLState st = SLRead(cfg, SLBoost);
        CHECK([SLGate(SLBoost) isEqual:@"Update PoE2 Mac Controller to 0.1.3 or later first, then install PoE2 Mac Boost."] && st.peerTooOld && !st.peerInstalled,
              "old_peer_blocks_install: %s", SLGate(SLBoost).UTF8String);
        reset(nil);
        fakeInstall(SLBoost, NO);
        CHECK([SLGate(SLController) isEqual:@"Update PoE2 Mac Boost to 0.1.0 or later first, then install PoE2 Mac Controller."],
              "old_peer_blocks_install: the other way round: %s", SLGate(SLController).UTF8String);
        SLWritePeerFile(SLBoost, NULL);
        st = SLRead(cfg, SLController);
        CHECK(!SLGate(SLController) && st.peerInstalled && !st.peerTooOld && st.found && st.host == SLHostNone, "a peer with its peer file: no gate");

        // missing_host_is_repaired
        reset(@"-novid \"/gone/poe2-mac-controller/launch.sh\" %command%");
        CHECK(SLRead(cfg, SLBoost).host == SLHostMissing, "missing_host_is_repaired: reported as missing");
        CHECK(install(SLBoost) && [line() isEqual:hosted(@"-novid <L> %command%", SLBoost)] &&
              [previous(SLBoost) isEqual:@"-novid %command%"] && SLRead(cfg, SLBoost).host == SLHostSelf,
              "missing_host_is_repaired: boost is host, the line without the old launcher saved: %s", shown());
        // The controller's launch.sh deleted by hand, its record of the original line still there: the record moves.
        reset(nil);
        install(SLController);
        [NSFileManager.defaultManager removeItemAtPath:SLLauncher(SLController) error:NULL];
        CHECK(SLRead(cfg, SLBoost).host == SLHostMissing && install(SLBoost) && SLRead(cfg, SLBoost).host == SLHostSelf &&
              [previous(SLBoost) isEqual:NSNull.null] && !exists(previousFile(SLController)),
              "missing_host_is_repaired: the earlier record of the original line is kept");
        CHECK(uninstall(SLController) && SLRead(cfg, SLBoost).host == SLHostSelf, "missing_host_is_repaired: uninstalling the other leaves the host");
        CHECK(uninstall(SLBoost) && !line(), "missing_host_is_repaired: then the original comes back");

        // missing_peer_host_cleared_by_last_uninstall: the controller is host, boost installed, the controller's folder
        // deleted by hand (its record with it). Uninstalling boost must not leave a launcher that doesn't exist.
        for (NSString *o in @[@"-novid %command%", @"%command% --x", @""]) {
            reset(o.length ? o : nil);
            NSString *orig = file();
            install(SLController);
            install(SLBoost);
            removeFiles(SLController);
            BOOL missing = SLRead(cfg, SLBoost).host == SLHostMissing;
            CHECK(missing && uninstall(SLBoost) && [SCParse(file()) isEqual:SCParse(orig)] && launchers(line()) == 0,
                  "missing_peer_host_cleared_by_last_uninstall: '%s' -> '%s'", o.UTF8String, shown());
        }
        // The other project still installed: it becomes host (here, a launcher of ours from elsewhere, gone).
        reset(@"-a \"/gone/poe2-mac-gamepad/launch.sh\" %command%");
        fakeInstall(SLController, YES);
        fakeInstall(SLBoost, YES);
        CHECK(SLRead(cfg, SLBoost).host == SLHostMissing && uninstall(SLBoost) && [line() isEqual:hosted(@"-a <L> %command%", SLController)] &&
              SLRead(cfg, SLController).host == SLHostSelf, "missing_peer_host_cleared_by_last_uninstall: the other installed becomes host: %s", shown());
        CHECK(uninstall(SLController) && [line() isEqual:@"-a %command%"], "missing_peer_host_cleared_by_last_uninstall: then its uninstall restores: %s", shown());
        // Mine gone with the other installed: handed over, the record with it.
        reset(@"-a %command%");
        install(SLBoost);
        install(SLController);
        [NSFileManager.defaultManager removeItemAtPath:SLLauncher(SLBoost) error:NULL];
        CHECK(SLRead(cfg, SLBoost).host == SLHostMissing && uninstall(SLBoost) && [line() isEqual:hosted(@"-a <L> %command%", SLController)] &&
              [previous(SLController) isEqual:@"-a %command%"], "missing_peer_host_cleared_by_last_uninstall: my launch.sh gone, the other installed: handed over: %s", shown());
        CHECK(uninstall(SLController) && [line() isEqual:@"-a %command%"], "missing_peer_host_cleared_by_last_uninstall: then the original comes back");

        // An older install's launcher, still on disk (the old folder name): replaced in place, its settings returned.
        NSString *oldLauncher = [home stringByAppendingPathComponent:@"old/poe2-mac-gamepad/launch.sh"];
        [NSFileManager.defaultManager createDirectoryAtPath:oldLauncher.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
        [@"#!/bin/sh\n" writeToFile:oldLauncher atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        reset([NSString stringWithFormat:@"-a \"%@\" POE2_CONTROLLER_RUMBLE=0 %%command%%", oldLauncher]);
        fakeInstall(SLController, YES);
        CHECK(SLRead(cfg, SLController).host == SLHostNone && SLInstall(cfg, SLController, &s, &why) && [s isEqual:rumble] &&
              [line() isEqual:hosted(@"-a <L> %command%", SLController)] && [previous(SLController) isEqual:@"-a %command%"],
              "an older install's launcher is replaced in place: %s", shown());
        checkOthers();
        // My launcher with my files already gone: uninstall still restores the line.
        [NSFileManager.defaultManager removeItemAtPath:SLLauncher(SLController) error:NULL];
        CHECK(SLRead(cfg, SLController).host == SLHostMissing && uninstall(SLController) && [line() isEqual:@"-a %command%"],
              "uninstall with its own launch.sh gone: the line is restored, not left pointing at nothing: %s", shown());

        // In place: a launcher of ours already on the line (an older install's, or one whose launch.sh is gone) becomes mine
        // where it stands, even away from %command%.
        reset([NSString stringWithFormat:@"\"%@\" -a %%command%%", oldLauncher]);
        CHECK(install(SLController) && [line() isEqual:hosted(@"<L> -a %command%", SLController)] && [previous(SLController) isEqual:@"-a %command%"],
              "an older install's launcher before other options: replaced in place: %s", shown());
        reset(@"\"/gone/poe2-mac-boost/launch.sh\" -a %command%");
        CHECK(install(SLController) && [line() isEqual:hosted(@"<L> -a %command%", SLController)], "a missing launcher: replaced in place: %s", shown());

        // A hand-over that stopped short (the record still in the old host's folder): uninstalling again moves it on.
        reset(@"-a %command%");
        install(SLController);
        install(SLBoost);
        setLine(hosted(@"-a <L> %command%", SLBoost));  // the line was handed over, the record wasn't
        CHECK(uninstall(SLController) && [previous(SLBoost) isEqual:@"-a %command%"], "an unfinished hand-over: the record moves to the new host");
        CHECK(uninstall(SLBoost) && [line() isEqual:@"-a %command%"], "an unfinished hand-over: the last uninstall still restores");

        // Becoming host fails to write: the peer's record is still there, and a retry finishes the job.
        reset(@"-a %command%");
        install(SLController);
        [NSFileManager.defaultManager removeItemAtPath:SLLauncher(SLController) error:NULL];
        fakeInstall(SLBoost, YES);
        [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions: @0555} ofItemAtPath:dir error:NULL];
        BOOL failed = !SLInstall(cfg, SLBoost, NULL, &why);
        [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions: @0755} ofItemAtPath:dir error:NULL];
        CHECK(failed && [previous(SLController) isEqual:@"-a %command%"] && [line() isEqual:hosted(@"-a <L> %command%", SLController)],
              "a failed write keeps the peer's record (%s)", why.UTF8String ?: "");
        CHECK(install(SLBoost) && [previous(SLBoost) isEqual:@"-a %command%"] && !exists(previousFile(SLController)) &&
              [line() isEqual:hosted(@"-a <L> %command%", SLBoost)], "the retry: host, with the record, in its folder only");

        // A peer with its peer file and library but no launch.sh can't host: the last uninstall restores.
        reset(@"-a %command%");
        install(SLController);
        fakeInstall(SLBoost, YES);
        [NSFileManager.defaultManager removeItemAtPath:SLLauncher(SLBoost) error:NULL];
        CHECK(uninstall(SLController) && [line() isEqual:@"-a %command%"] && !exists(previousFile(SLBoost)), "a peer without launch.sh: restored, not handed over");

        // The peer's launcher from before launch.sh became an Apple Silicon program (a script Steam runs under Rosetta):
        // installing takes the line over in place, with the peer's record; the old version then gets it back by the
        // same rules, and the last uninstall still restores the original.
        reset(@"-a %command%");
        install(SLBoost);
        [@"#!/bin/zsh\n" writeToFile:SLLauncher(SLBoost) atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        CHECK(SLRead(cfg, SLController).host == SLHostNone && SLRead(cfg, SLBoost).host == SLHostSelf,
              "old_script_peer_host: seen as no host by the other project, as its own by itself");
        CHECK(install(SLController) && [line() isEqual:hosted(@"-a <L> %command%", SLController)] && oneInstalledHost() &&
              [previous(SLController) isEqual:@"-a %command%"], "old_script_peer_host: installing takes the line over, with the record: %s", shown());
        CHECK(uninstall(SLController) && [line() isEqual:hosted(@"-a <L> %command%", SLBoost)],
              "old_script_peer_host: uninstalling hands the line back: %s", shown());
        CHECK(uninstall(SLBoost) && [line() isEqual:@"-a %command%"], "old_script_peer_host: the last uninstall restores: %s", shown());
        // My own launcher still a script (the update copies the new one): still mine, nothing to change on the line.
        reset(@"-a %command%");
        install(SLController);
        [@"#!/bin/zsh\n" writeToFile:SLLauncher(SLController) atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        CHECK(SLRead(cfg, SLController).host == SLHostSelf && install(SLController) && [line() isEqual:hosted(@"-a <L> %command%", SLController)],
              "old_script_self_host: still mine: %s", shown());

        // steam_open_writes_nothing
        reset(@"-novid %command%");
        fakeInstall(SLBoost, YES);
        NSData *bytes = [NSData dataWithContentsOfFile:cfg];
        setenv("POE2_TEST_STEAM_RUNNING", "1", 1);
        NSString *why1 = nil, *why2 = nil;
        BOOL in = SLInstall(cfg, SLBoost, NULL, &why1), out = SLUninstall(cfg, SLBoost, &why2);
        unsetenv("POE2_TEST_STEAM_RUNNING");
        CHECK(!in && !out && [why1 isEqual:@"Steam is open"] && [why2 isEqual:@"Steam is open"] && [[NSData dataWithContentsOfFile:cfg] isEqual:bytes] &&
              !exists(previousFile(SLBoost)), "steam_open_writes_nothing (%s)", why1.UTF8String ?: "");

        // foreign_options_survive_every_step
        __block int steps = 0;
        const char *bad = sequence(@"gamemoderun %command% -novid", SLController, SLBoost, SLController, ^BOOL {
            steps++;
            return [line() hasPrefix:@"gamemoderun "] && [line() hasSuffix:@"%command% -novid"];
        });
        CHECK(!bad && steps == 5, "foreign_options_survive_every_step%s%s", bad ? ": " : "", bad ?: "");

        CHECK(SLUninstall(nil, SLBoost, &why), "no Steam account: uninstall has nothing to do in Steam");
        setenv("POE2_TEST_STEAM_RUNNING", "1", 1);
        CHECK(SLUninstall(nil, SLBoost, &why), "no Steam account, Steam open: still nothing to do");
        unsetenv("POE2_TEST_STEAM_RUNNING");

        // other_games_untouched
        CHECK(operations > 50 && othersChanged == 0, "other_games_untouched: %d operations, %d changed other settings", operations, othersChanged);

        [NSFileManager.defaultManager removeItemAtPath:root error:NULL];
        printf(fails ? "FAILED: %d\n" : "all passed\n", fails);
    }
    return fails != 0;
}
