// The controller's on/off settings: settings.json in the install folder (read by the library when the game starts,
// see src/settings.h), and the app's Settings window that switches them.
#import <AppKit/AppKit.h>

// The keys, in the window's order: enabled, rumble, panel_fix, menu_icon.
NSArray<NSString *> *PCSettingKeys(void);
NSString *PCSettingsPath(void);  // <install folder>/settings.json
// Each key: on unless the file holds the JSON value false for it (as the library reads it).
NSDictionary<NSString *, NSNumber *> *PCSettingsRead(void);
// Writes all four keys (missing ones on) atomically; creates the folder if needed. NO with a reason on failure.
BOOL PCSettingsWrite(NSDictionary<NSString *, NSNumber *> *values, NSString **why);

// The app's palette: the icon tile's charcoal and the controller's gold.
NSColor *PCGold(void);
NSColor *PCTile(void);

// The settings inside the main window: one row per setting, each with an ⓘ that explains it (hover for a tooltip,
// click for the full text). Each change is written at once.
@interface PCSettingsView : NSView
- (void)load;  // re-read settings.json into the switches
@end
