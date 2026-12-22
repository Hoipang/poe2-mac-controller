// Path of Exile 2's Steam settings that only poe2-mac-controller needs, in Steam's localconfig.vdf (the launch option
// is shared with poe2-mac-boost: see SharedLaunch.h):
//   Steam Input      on for this game (UseSteamControllerConfig = 2)
//   Controller layouts chosen in Steam for the game, which replace this tool's
// Steam reads that file when it starts and writes it when it quits, so it is changed only while Steam is closed.
// Before writing, the file is backed up next to it (localconfig.vdf.poe2-mac.bak), and the edited text is
// parsed again and compared with the original, key by key, so nothing else can change. The previous value goes to a
// state file, for uninstall.
#import <Foundation/Foundation.h>

typedef struct {
    BOOL found;             // a Steam account configuration exists
    BOOL steamInputOn;      // Steam Input on for the game
} SCState;

// The localconfig.vdf of the Steam account in use (see SteamConfig.m for how it is chosen); nil if none.
NSString *SCConfigPath(void);
NSString *SCAccount(NSString *configPath);  // its account folder name (a number)

// Controller layouts chosen in Steam for Path of Exile 2 that replace this tool's default layout, one line per controller
// type (for example "Xbox controller: a community layout"); empty if none.
NSArray<NSString *> *SCLayoutOverrides(NSString *configPath);
// Removes those choices (Steam closed), so Steam uses this tool's layout again. Backs each file up first.
BOOL SCClearLayoutOverrides(NSString *configPath, NSString **why);
BOOL SCSteamRunning(void);

SCState SCRead(NSString *configPath);
// Turns Steam Input on for the game (Steam closed); the first time, its previous value goes to the state file
// ({"steam_input": value or null}). NO with a reason on failure.
BOOL SCSetInput(NSString *configPath, NSString *stateFile, NSString **why);
// Puts back the value the state file recorded (nothing recorded: nothing to do).
BOOL SCRestoreInput(NSString *configPath, NSString *stateFile, NSString **why);

// For tests.
NSMutableArray *SCParse(NSString *text);
NSString *SCWrite(NSArray *node);
