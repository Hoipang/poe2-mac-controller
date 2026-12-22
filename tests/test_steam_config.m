// Steam settings (app/SteamConfig.m) on a stand-in Steam folder: Steam Input set and restored exactly, the account in
// use, controller layouts chosen in Steam, and files it can't read safely refused. (The launch option: test_shared_launch.)
#import <Foundation/Foundation.h>

#import "SteamConfig.h"

static int fails;
#define CHECK(c, ...) do { if (c) { printf("  ok   "); } else { printf("  FAIL "); fails++; } printf(__VA_ARGS__); printf("\n"); } while (0)

static NSString *config(NSString *launchOptions, NSString *steamInput) {
    NSMutableString *s = [NSMutableString stringWithString:@"\"UserLocalConfigStore\"\n{\n\t\"friends\"\n\t{\n\t\t\"name\"\t\t\"someone\"\n\t}\n"
                                                           @"\t\"Software\"\n\t{\n\t\t\"Valve\"\n\t\t{\n\t\t\t\"Steam\"\n\t\t\t{\n\t\t\t\t\"apps\"\n\t\t\t\t{\n"
                                                           @"\t\t\t\t\t\"730\"\n\t\t\t\t\t{\n\t\t\t\t\t\t\"LaunchOptions\"\t\t\"-novid\"\n\t\t\t\t\t}\n"];
    [s appendString:@"\t\t\t\t\t\"2694490\"\n\t\t\t\t\t{\n\t\t\t\t\t\t\"LastPlayed\"\t\t\"1765000000\"\n"];
    if (launchOptions) [s appendFormat:@"\t\t\t\t\t\t\"LaunchOptions\"\t\t\"%@\"\n", launchOptions];
    [s appendString:@"\t\t\t\t\t}\n\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n\t\"apps\"\n\t{\n\t\t\"2694490\"\n\t\t{\n"];
    if (steamInput) [s appendFormat:@"\t\t\t\"UseSteamControllerConfig\"\t\t\"%@\"\n", steamInput];
    [s appendString:@"\t\t}\n\t}\n}\n"];
    return s;
}

int main(void) {
    @autoreleasepool {
        printf("steam settings\n");
        NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
        NSString *dir = [root stringByAppendingPathComponent:@"userdata/12345/config"], *cfg = [dir stringByAppendingPathComponent:@"localconfig.vdf"];
        NSString *state = [root stringByAppendingPathComponent:@"state.json"];
        [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
        setenv("POE2_STEAM_DIR", root.fileSystemRepresentation, 1);

        // Steam Input, with the player's own launch options (escaped quotes) left as they are.
        NSString *original = config(@"%command% --nologo \\\"-x\\\"", nil);
        [original writeToFile:cfg atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        CHECK([SCConfigPath() isEqual:cfg], "finds the account's localconfig.vdf");
        SCState st = SCRead(cfg);
        CHECK(st.found && !st.steamInputOn, "before: Steam Input off");
        NSString *why = nil;
        CHECK(SCSetInput(cfg, state, &why), "set Steam Input (%s)", why.UTF8String ?: "");
        CHECK(SCRead(cfg).steamInputOn, "after: Steam Input on");
        NSString *after = [NSString stringWithContentsOfFile:cfg encoding:NSUTF8StringEncoding error:NULL];
        CHECK([after containsString:@"\"-novid\""] && [after containsString:@"\"someone\""] && [after containsString:@"1765000000"] &&
              [after containsString:@"%command% --nologo \\\"-x\\\""], "launch options, other games' and other settings unchanged");
        CHECK([NSFileManager.defaultManager fileExistsAtPath:[cfg stringByAppendingString:@".poe2-mac.bak"]], "backup made");
        CHECK([[NSString stringWithContentsOfFile:state encoding:NSUTF8StringEncoding error:NULL] isEqual:@"{\"steam_input\":null}"],
              "the previous value is recorded");
        CHECK(SCSetInput(cfg, state, &why) && [[NSString stringWithContentsOfFile:state encoding:NSUTF8StringEncoding error:NULL] isEqual:@"{\"steam_input\":null}"],
              "set twice: the first record is kept");
        CHECK(SCRestoreInput(cfg, state, &why), "restore (%s)", why.UTF8String ?: "");
        CHECK([SCParse([NSString stringWithContentsOfFile:cfg encoding:NSUTF8StringEncoding error:NULL]) isEqual:SCParse(original)],
              "restore gives back exactly the original settings");

        // Steam Input that was already on (an earlier value of 1) comes back as it was.
        [NSFileManager.defaultManager removeItemAtPath:state error:NULL];
        original = config(nil, @"1");
        [original writeToFile:cfg atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        CHECK(SCSetInput(cfg, state, &why) && SCRead(cfg).steamInputOn && SCRestoreInput(cfg, state, &why) &&
              [SCParse([NSString stringWithContentsOfFile:cfg encoding:NSUTF8StringEncoding error:NULL]) isEqual:SCParse(original)],
              "a value of its own is put back");
        [NSFileManager.defaultManager removeItemAtPath:state error:NULL];
        CHECK(SCRestoreInput(cfg, state, &why), "no record: nothing to restore");

        NSString *broken = @"\"UserLocalConfigStore\"\n{\n\t\"apps\"\n\t{\n";
        [broken writeToFile:cfg atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        CHECK(!SCSetInput(cfg, state, &why) && [[NSString stringWithContentsOfFile:cfg encoding:NSUTF8StringEncoding error:NULL] isEqual:broken],
              "a file it can't read safely is left alone (%s)", why.UTF8String ?: "");

        // Issue #4: an "anonymous" folder next to the real account, and loginusers.vdf without MostRecent.
        NSString *anon = [root stringByAppendingPathComponent:@"userdata/anonymous/config"];
        [NSFileManager.defaultManager createDirectoryAtPath:anon withIntermediateDirectories:YES attributes:nil error:NULL];
        [config(nil, nil) writeToFile:[anon stringByAppendingPathComponent:@"localconfig.vdf"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [config(nil, nil) writeToFile:cfg atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        NSString *cfgdir = [root stringByAppendingPathComponent:@"config"], *logins = [cfgdir stringByAppendingPathComponent:@"loginusers.vdf"];
        [NSFileManager.defaultManager createDirectoryAtPath:cfgdir withIntermediateDirectories:YES attributes:nil error:NULL];
        CHECK([SCConfigPath() isEqual:cfg], "a non-numeric folder (anonymous) is not an account");
        NSString *other = [root stringByAppendingPathComponent:@"userdata/99999/config/localconfig.vdf"];
        [NSFileManager.defaultManager createDirectoryAtPath:other.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
        [config(nil, nil) writeToFile:other atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        // 76561197960265728 + 12345 = 76561197960278073; + 99999 = 76561197960365727
        [@"\"users\"\n{\n\t\"76561197960278073\"\n\t{\n\t\t\"AccountName\"\t\t\"a\"\n\t\t\"timestamp\"\t\t\"1700000000\"\n\t}\n}\n"
            writeToFile:logins atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        CHECK([SCConfigPath() isEqual:cfg], "no MostRecent: the only account listed in loginusers.vdf");
        [@"\"users\"\n{\n\t\"76561197960278073\"\n\t{\n\t\t\"timestamp\"\t\t\"1700000000\"\n\t}\n"
         @"\t\"76561197960365727\"\n\t{\n\t\t\"timestamp\"\t\t\"1800000000\"\n\t\t\"AutoLogin\"\t\t\"1\"\n\t}\n}\n"
            writeToFile:logins atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        CHECK([SCConfigPath() isEqual:other], "no MostRecent, two accounts: the newest sign-in");
        [@"\"users\"\n{\n\t\"76561197960278073\"\n\t{\n\t\t\"MostRecent\"\t\t\"1\"\n\t}\n"
         @"\t\"76561197960365727\"\n\t{\n\t\t\"timestamp\"\t\t\"1800000000\"\n\t}\n}\n"
            writeToFile:logins atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        CHECK([SCConfigPath() isEqual:cfg], "MostRecent wins");
        CHECK([SCAccount(cfg) isEqual:@"12345"], "account folder name");

        // Controller layouts chosen in Steam for the game (issue #2 and #5).
        NSString *cc = [root stringByAppendingPathComponent:@"steamapps/common/Steam Controller Configs/12345/config"];
        [NSFileManager.defaultManager createDirectoryAtPath:cc withIntermediateDirectories:YES attributes:nil error:NULL];
        NSString *xbox = [cc stringByAppendingPathComponent:@"configset_controller_xboxone.vdf"];
        NSString *withOurs = @"\"controller_config\"\n{\n\t\"1250410\"\n\t{\n\t\t\"workshop\"\t\t\"2201724116\"\n\t}\n"
                             @"\t\"2694490\"\n\t{\n\t\t\"workshop\"\t\t\"3000000001\"\n\t}\n}\n";
        [@"\"controller_config\"\n{\n}\n" writeToFile:[cc stringByAppendingPathComponent:@"configset_NSPe417d8c67aa1.vdf"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        CHECK(SCLayoutOverrides(cfg).count == 0, "no layout chosen for the game: nothing reported");
        [withOurs writeToFile:xbox atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        NSArray *ov = SCLayoutOverrides(cfg);
        CHECK(ov.count == 1 && [ov[0] isEqual:@"Xbox controller: a community layout"], "a community layout chosen for the game is reported: %s",
              [ov componentsJoinedByString:@", "].UTF8String);
        CHECK(SCLayoutOverrides(other).count == 0, "another account's layouts are not mixed in");
        why = nil;
        CHECK(SCClearLayoutOverrides(cfg, &why), "switch back to this tool's layout (%s)", why.UTF8String ?: "");
        NSString *cleared = [NSString stringWithContentsOfFile:xbox encoding:NSUTF8StringEncoding error:NULL];
        CHECK(![cleared containsString:@"2694490"] && [cleared containsString:@"\"1250410\""] && [cleared containsString:@"2201724116"],
              "only this game's choice is removed; other games' layouts kept");
        CHECK([[NSString stringWithContentsOfFile:[xbox stringByAppendingString:@".poe2-mac-controller.bak"] encoding:NSUTF8StringEncoding error:NULL] isEqual:withOurs],
              "the file is backed up first");
        CHECK(SCLayoutOverrides(cfg).count == 0, "after the switch: nothing reported");
        // The player's own edit of a layout: fine when it uses this tool's controls, reported when it doesn't.
        NSString *saved = [cc stringByAppendingPathComponent:@"2694490"];
        [NSFileManager.defaultManager createDirectoryAtPath:saved withIntermediateDirectories:YES attributes:nil error:NULL];
        [@"\"controller_config\"\n{\n\t\"2694490\"\n\t{\n\t\t\"autosave\"\t\t\"1\"\n\t}\n}\n" writeToFile:xbox atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [@"\"binding\"\t\t\"game_action Gamepad a, A\"\n" writeToFile:[saved stringByAppendingPathComponent:@"controller_xboxone.vdf"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        CHECK(SCLayoutOverrides(cfg).count == 0, "the player's edit of this tool's layout is not reported");
        [@"\"binding\"\t\t\"xinput_button A\"\n" writeToFile:[saved stringByAppendingPathComponent:@"controller_xboxone.vdf"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        ov = SCLayoutOverrides(cfg);
        CHECK(ov.count == 1 && [ov[0] isEqual:@"Xbox controller: a layout saved in Steam"], "a saved layout without this tool's controls is reported");

        [NSFileManager.defaultManager removeItemAtPath:root error:NULL];
        printf(fails ? "FAILED: %d\n" : "all passed\n", fails);
    }
    return fails != 0;
}
