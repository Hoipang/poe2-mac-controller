// Install, check and uninstall: shared by the app's window and its command line (--install, --status, --uninstall).
// The library, launcher and Steam Input layouts are copied from the app into
// ~/Library/Application Support/poe2-mac-controller, so the game keeps working wherever the app is moved; no game file
// is changed.
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, PCInstallResult) {
    PCInstalled,        // files and Steam settings done
    PCNeedsSteamClosed, // files done; Steam must be closed to set its settings
    PCFailed,
};

@interface PCStatus : NSObject
@property(nonatomic) BOOL gameFound, gameSupported, installed, upToDate, steamFound, launcherSet, otherInstall, steamInputOn,
    steamRunning, gameRunning;
@property(nonatomic, copy) NSString *gamePath, *gameCheck, *lastSession;
@property(nonatomic, copy) NSArray<NSString *> *layoutOverrides;  // layouts chosen in Steam that replace ours
@property(nonatomic, readonly) BOOL ready;  // everything set: start the game from Steam
@end

@interface PCInstaller : NSObject
+ (NSString *)dataDir;
+ (NSString *)launcher;
+ (NSString *)logPath;
+ (PCStatus *)status;
+ (PCInstallResult)install:(NSString **)message;
+ (BOOL)applySteamSettings:(NSString **)message;  // Steam closed
+ (BOOL)uninstall:(NSString **)message;
+ (BOOL)useOurLayout:(NSString **)message;  // Steam closed: removes layouts chosen in Steam for the game
+ (BOOL)quitSteamWaiting:(NSTimeInterval)seconds;  // asks Steam to quit, as Steam > Quit Steam does
@end
