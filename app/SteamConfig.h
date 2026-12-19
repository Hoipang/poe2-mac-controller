// Path of Exile 2's two Steam settings that poe2-mac-controller needs, in Steam's localconfig.vdf:
//   Launch Options   "<launcher>" %command%   (anything else already there is kept around it)
//   Steam Input      on for this game (UseSteamControllerConfig = 2)
// Steam reads that file when it starts and writes it when it quits, so it is changed only while Steam is closed.
// Before writing, the file is backed up next to it (localconfig.vdf.poe2-mac-controller.bak), and the edited text is
// parsed again and compared with the original, key by key, so nothing else can change. The previous values go to a
// state file, for uninstall.
#import <Foundation/Foundation.h>

typedef struct {
    BOOL found;             // a Steam account configuration exists
    BOOL launcherSet;       // the launch options use this launcher
    BOOL otherInstall;      // they use another poe2-mac-controller launcher (another path, or the old name)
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

SCState SCRead(NSString *configPath, NSString *launcher);
NSString *SCLaunchOptions(NSString *configPath);  // as Steam shows them; nil if none
// Sets both settings (keeping settings after an earlier launcher of ours). NO with a reason on failure.
BOOL SCSet(NSString *configPath, NSString *launcher, NSString *stateFile, NSString **why);
// Puts back what the state file recorded, if the launch options are still ours.
BOOL SCRestore(NSString *configPath, NSString *stateFile, NSString **why);

// For tests.
NSString *SCWithLauncher(NSString *previous, NSString *launcher);
NSMutableArray *SCParse(NSString *text);
NSString *SCWrite(NSArray *node);
