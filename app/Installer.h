// Install, check and uninstall: shared by the app's window and its command line (--install, --status, --uninstall).
// The library, launcher and Steam Input layouts are copied from the app into
// ~/Library/Application Support/poe2-mac-controller, so the game keeps working wherever the app is moved; no game file
// is changed. Steam's launch option is shared with PoE2 Mac Boost (SharedLaunch.h); Steam Input and the layouts are
// this tool's alone (SteamConfig.h).
#import <Foundation/Foundation.h>

#import "SharedLaunch.h"

typedef NS_ENUM(NSInteger, PCInstallResult) {
    PCInstalled,        // files and Steam settings done
    PCNeedsSteamClosed, // files done; Steam must be closed to set its settings
    PCFailed,
};

@interface PCStatus : NSObject
@property(nonatomic) BOOL gameFound, gameSupported, installed, upToDate, steamFound, steamInputOn, steamRunning, gameRunning;
@property(nonatomic) SLHost host;                      // whose launcher Steam's launch option holds
@property(nonatomic) BOOL peerInstalled, peerTooOld;   // PoE2 Mac Boost: installed / installed but too old (see SLGate)
@property(nonatomic, readonly) BOOL launcherSet;       // the launch option loads this tool: its launcher or boost's
@property(nonatomic) BOOL settingsPending;             // 0.1.2's settings still on the launch option (Install moves them)
@property(nonatomic, copy) NSString *gamePath, *gameCheck, *lastSession;
@property(nonatomic, copy) NSArray<NSString *> *layoutOverrides;  // layouts chosen in Steam that replace ours
@property(nonatomic, readonly) BOOL ready;  // everything set: start the game from Steam
@end

@interface PCInstaller : NSObject
+ (NSString *)dataDir;
+ (NSString *)launcher;
+ (NSString *)launcherScript;   // launch.zsh, which launch.sh runs
+ (NSString *)logPath;
+ (PCStatus *)status;
+ (PCInstallResult)install:(NSString **)message;
+ (BOOL)applySteamSettings:(NSString **)message;  // Steam closed: launch option (settings on it move to settings.json), Steam Input
+ (BOOL)uninstall:(NSString **)message;
+ (BOOL)useOurLayout:(NSString **)message;  // Steam closed: removes layouts chosen in Steam for the game
+ (BOOL)quitSteamWaiting:(NSTimeInterval)seconds;  // asks Steam to quit, as Steam > Quit Steam does
@end
