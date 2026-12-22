// Editing Steam's localconfig.vdf (KeyValues text) safely. Shared, byte-identical, with poe2-mac-boost: keep it free of
// anything specific to one of the two tools.
//
// A file is edited only if it reads back the same after parsing and writing (SVLoad). SVSave backs the file up next to
// it (<file>.poe2-mac.bak), and writes only if the edited text parses again and differs from the original in the
// allowed keys alone.
#import <Foundation/Foundation.h>

NSString *SVSteamDir(void);     // env POE2_STEAM_DIR (tests) else ~/Library/Application Support/Steam
NSString *SVConfigPath(void);   // the localconfig.vdf of the Steam account in use; nil if none
NSString *SVAccount(NSString *configPath);  // its account folder name (a number)
// Steam reads the file when it starts and writes it when it quits, so edit it only while this is NO. With
// POE2_STEAM_DIR set (tests) it is NO, unless POE2_TEST_STEAM_RUNNING=1.
BOOL SVSteamRunning(void);

// A tree is a list of [key, value] pairs; a value is the raw (still escaped) string or a list of pairs.
NSMutableArray *SVLoad(NSString *path, NSString **text);  // nil unless the file round-trips exactly
id SVGet(NSArray *tree, NSArray<NSString *> *path);       // string, list, or nil; keys match case-insensitively
void SVPut(NSMutableArray *tree, NSArray<NSString *> *path, NSString *value);
void SVRemove(NSMutableArray *tree, NSArray<NSString *> *path);
NSString *SVEscape(NSString *s);
NSString *SVUnescape(NSString *s);

// Backs up to <path>.poe2-mac.bak and writes atomically; refuses unless only the `allowed` keys differ.
BOOL SVSave(NSString *path, NSArray *before, NSArray *after, NSArray<NSArray<NSString *> *> *allowed, NSString **why);

// Path of Exile 2's launch options.
NSArray<NSString *> *SVLaunchPath(void);  // UserLocalConfigStore/Software/Valve/Steam/apps/2694490/LaunchOptions

NSMutableArray *SCParse(NSString *text);  // names kept: tests use them
NSString *SCWrite(NSArray *tree);
