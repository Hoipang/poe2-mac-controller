// PoE2 Mac Controller: a window to install, check and uninstall, and the same from the command line:
//   "PoE2 Mac Controller.app/Contents/MacOS/PoE2 Mac Controller" --install | --status | --uninstall | --settings |
//   --set <setting>=on|off
#import <AppKit/AppKit.h>

#import "AppSettings.h"
#import "Installer.h"

// ---------- Command line ----------

static void print_line(NSString *s) { printf("%s\n", s.UTF8String); }
static NSString *mark(BOOL ok) { return ok ? @"ok " : @"-- "; }

static void printStatus(PCStatus *s) {
    print_line([NSString stringWithFormat:@"%@ Path of Exile 2 %@", mark(s.gameFound), s.gameFound ? s.gamePath : @"not found"]);
    if (s.gameFound) print_line([NSString stringWithFormat:@"%@ game version %@ (%@)", mark(s.gameSupported), s.gameSupported ? @"supported" : @"NOT supported yet", s.gameCheck ?: @""]);
    print_line([NSString stringWithFormat:@"%@ installed%@", mark(s.installed && s.upToDate), !s.installed ? @": no" : s.upToDate ? @"" : @": older version (install again)"]);
    NSString *host = s.host == SLHostSelf ? @"" : s.host == SLHostPeer ? [NSString stringWithFormat:@": %@'s (loads both)", SLName(SLBoost)]
                   : s.host == SLHostMissing ? @": points to a launcher that's gone (install again to repair)" : @": not set";
    print_line([NSString stringWithFormat:@"%@ Steam launch option%@", mark(s.launcherSet), host]);
    if (s.peerTooOld) print_line([NSString stringWithFormat:@"%@ %@", mark(NO), SLGate(SLController)]);
    if (s.settingsPending) print_line([NSString stringWithFormat:@"%@ settings from 0.1.2 still on Steam's launch option: quit Steam and run --install to move them", mark(NO)]);
    print_line([NSString stringWithFormat:@"%@ Steam Input for the game", mark(s.steamInputOn)]);
    print_line([NSString stringWithFormat:@"%@ Steam controller layout%@", mark(!s.layoutOverrides.count),
                s.layoutOverrides.count ? [@": Steam has its own layout saved for the game, which replaces this tool's ("
                                           stringByAppendingFormat:@"%@). Fix: --use-our-layout with Steam closed", [s.layoutOverrides componentsJoinedByString:@"; "]] : @""]);
    if (s.lastSession.length) print_line([@"\nlast session:\n" stringByAppendingString:s.lastSession]);
}

static int setSetting(NSString *arg) {  // name=on|off
    NSArray *kv = [arg componentsSeparatedByString:@"="];
    if (kv.count != 2 || ![PCSettingKeys() containsObject:kv[0]] || !([kv[1] isEqual:@"on"] || [kv[1] isEqual:@"off"])) {
        print_line([NSString stringWithFormat:@"usage: --set <%@>=on|off", [PCSettingKeys() componentsJoinedByString:@"|"]]);
        return 64;
    }
    NSMutableDictionary *v = [PCSettingsRead() mutableCopy];
    v[kv[0]] = @([kv[1] isEqual:@"on"]);
    NSString *why = nil;
    if (!PCSettingsWrite(v, &why)) { print_line([NSString stringWithFormat:@"Couldn't save the settings: %@", why]); return 1; }
    return 0;
}

static int commandLine(NSString *cmd, NSString *arg) {
    NSString *msg = nil;
    if ([cmd isEqual:@"--status"]) { printStatus([PCInstaller status]); return 0; }
    if ([cmd isEqual:@"--settings"]) {
        NSDictionary *v = PCSettingsRead();
        for (NSString *k in PCSettingKeys()) print_line([NSString stringWithFormat:@"%@ %@", k, [v[k] boolValue] ? @"on" : @"off"]);
        return 0;
    }
    if ([cmd isEqual:@"--set"]) return setSetting(arg ?: @"");
    if ([cmd isEqual:@"--use-our-layout"]) { BOOL ok = [PCInstaller useOurLayout:&msg]; print_line(msg); return ok ? 0 : 1; }
    if ([cmd isEqual:@"--uninstall"]) { BOOL ok = [PCInstaller uninstall:&msg]; print_line(msg); return ok ? 0 : 1; }
    if ([cmd isEqual:@"--install"]) {
        PCInstallResult r = [PCInstaller install:&msg];
        print_line(msg);
        if (r == PCNeedsSteamClosed) print_line(@"Quit Steam (Steam > Quit Steam) and run --install again.");
        if (r != PCFailed) { print_line(@""); printStatus([PCInstaller status]); }
        return r == PCInstalled ? 0 : r == PCNeedsSteamClosed ? 2 : 1;
    }
    print_line(@"usage: PoE2 Mac Controller [--install | --status | --use-our-layout | --uninstall | --settings | --set <setting>=on|off]");
    return 64;
}

// ---------- Window ----------

@interface AppDelegate : NSObject <NSApplicationDelegate>
@property NSWindow *window;
@property NSStackView *rows;
@property NSTextField *message;
@property NSButton *installButton, *uninstallButton, *layoutButton;
@property PCSettingsView *settingsView;
@property NSButton *settingsButton;
@property NSStackView *content;  // everything in the window but the version
@end

@implementation AppDelegate

- (NSTextField *)label:(NSString *)s size:(CGFloat)size bold:(BOOL)bold {
    NSTextField *t = [NSTextField wrappingLabelWithString:s];
    t.font = bold ? [NSFont boldSystemFontOfSize:size] : [NSFont systemFontOfSize:size];
    t.selectable = NO;
    return t;
}

- (NSView *)row:(BOOL)ok text:(NSString *)text {
    NSImageView *icon = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:ok ? @"checkmark.circle.fill" : @"circle"
                                                                accessibilityDescription:ok ? @"done" : @"not done"]];
    icon.contentTintColor = ok ? PCGold() : NSColor.tertiaryLabelColor;
    NSStackView *r = [NSStackView stackViewWithViews:@[icon, [self label:text size:13 bold:NO]]];
    r.alignment = NSLayoutAttributeFirstBaseline;
    return r;
}

- (void)refresh {
    [self refreshContent];
    [self fitWindow:self.window.visible];
}

- (void)refreshContent {
    PCStatus *s = [PCInstaller status];
    for (NSView *v in self.rows.arrangedSubviews.copy) [self.rows removeView:v];
    [self.rows addArrangedSubview:[self row:s.gameFound text:s.gameFound ? @"Path of Exile 2 found" : @"Path of Exile 2 not found in Steam"]];
    if (s.gameFound)
        [self.rows addArrangedSubview:[self row:s.gameSupported text:s.gameSupported ? @"This game version is supported"
                                                                          : @"This game version isn't supported yet: wait for an update of this app"]];
    [self.rows addArrangedSubview:[self row:s.installed && s.upToDate text:!s.installed ? @"Not installed" : s.upToDate ? @"Installed" : @"An older version is installed"]];
    [self.rows addArrangedSubview:[self row:s.launcherSet && s.steamInputOn
                                       text:!(s.launcherSet && s.steamInputOn) ? @"Steam isn't set up yet"
                                          : s.host == SLHostPeer ? [NSString stringWithFormat:@"Steam is set up (%@'s launch option loads both, Steam Input)", SLName(SLBoost)]
                                          : @"Steam is set up (launch option, Steam Input)"]];
    if (s.peerTooOld) [self.rows addArrangedSubview:[self row:NO text:SLGate(SLController)]];
    if (s.settingsPending)
        [self.rows addArrangedSubview:[self row:NO text:@"Settings from version 0.1.2 are still in Steam's launch option: quit Steam and click Install to move them to Settings"]];
    if (s.layoutOverrides.count) {
        [self.rows addArrangedSubview:[self row:NO text:[NSString stringWithFormat:
            @"Steam has its own layout saved for Path of Exile 2, which replaces this tool's layout (%@). "
            @"Controllers connect, but their buttons do nothing in game.", [s.layoutOverrides componentsJoinedByString:@"; "]]]];
        if (!self.layoutButton) self.layoutButton = [NSButton buttonWithTitle:@"Use This Tool's Layout" target:self action:@selector(useOurLayout:)];
        [self.rows addArrangedSubview:self.layoutButton];
    }
    self.installButton.title = s.installed && !s.upToDate ? @"Update" : s.ready ? @"Reinstall" : @"Install";
    self.installButton.enabled = s.gameFound;
    self.uninstallButton.enabled = s.installed || s.host == SLHostSelf || s.host == SLHostMissing;
    if (!self.message.stringValue.length || s.ready)
        self.message.stringValue = s.ready ? @"Ready. Start Path of Exile 2 from Steam and press a button on the controller."
                                 : s.layoutOverrides.count && s.launcherSet && s.steamInputOn
                                     ? @"Click Use This Tool's Layout. To change the layout later, open Steam's Controller Configurator only while the game is running."
                                     : @"Click Install to set it up.";
}

- (void)install:(id)sender {
    (void)sender;
    NSString *msg = nil;
    PCInstallResult r = [PCInstaller install:&msg];
    if (r == PCNeedsSteamClosed) {
        NSAlert *a = [NSAlert new];
        a.messageText = @"Quit Steam to finish?";
        a.informativeText = @"Steam keeps its settings while it's open. To set Path of Exile 2's launch option and turn on Steam Input, "
                            @"Steam needs to quit once. You can open it again right after.";
        [a addButtonWithTitle:@"Quit Steam and Finish"];
        [a addButtonWithTitle:@"Cancel"];
        if ([a runModal] == NSAlertFirstButtonReturn) {
            if ([PCInstaller quitSteamWaiting:30]) [PCInstaller applySteamSettings:&msg];
            else msg = @"Steam didn't quit. Quit it yourself (Steam > Quit Steam), then click Install again.";
        } else {
            msg = @"Not finished: Steam still needs to be set up. Click Install again when Steam can quit.";
        }
    }
    self.message.stringValue = msg ?: @"";
    [self refresh];
}

- (void)uninstall:(id)sender {
    (void)sender;
    NSString *msg = nil;
    if (![PCInstaller uninstall:&msg] && [msg containsString:@"Steam must be closed"]) {
        NSAlert *a = [NSAlert new];
        a.messageText = @"Quit Steam to uninstall?";
        a.informativeText = @"Steam needs to quit once to put Path of Exile 2's settings back as they were.";
        [a addButtonWithTitle:@"Quit Steam and Uninstall"];
        [a addButtonWithTitle:@"Cancel"];
        if ([a runModal] == NSAlertFirstButtonReturn) {
            if ([PCInstaller quitSteamWaiting:30]) [PCInstaller uninstall:&msg];
            else msg = @"Steam didn't quit. Quit it yourself, then click Uninstall again.";
        } else {
            msg = @"";
        }
    }
    self.message.stringValue = msg ?: @"";
    [self refresh];
}

- (void)useOurLayout:(id)sender {
    (void)sender;
    NSString *msg = nil;
    if (![PCInstaller useOurLayout:&msg] && [msg containsString:@"Steam must be closed"]) {
        NSAlert *a = [NSAlert new];
        a.messageText = @"Quit Steam to switch the layout?";
        a.informativeText = @"Steam keeps its controller settings while it's open. To make it use this tool's layout for Path of Exile 2, "
                            @"Steam needs to quit once. Your layouts for other games aren't changed.";
        [a addButtonWithTitle:@"Quit Steam and Switch"];
        [a addButtonWithTitle:@"Cancel"];
        if ([a runModal] == NSAlertFirstButtonReturn) {
            if ([PCInstaller quitSteamWaiting:30]) [PCInstaller useOurLayout:&msg];
            else msg = @"Steam didn't quit. Quit it yourself (Steam > Quit Steam), then click the button again.";
        } else {
            msg = @"";
        }
    }
    self.message.stringValue = msg ?: @"";
    [self refresh];
}

// The window always fits its content: the top edge stays put and the bottom moves, kept on screen.
- (void)fitWindow:(BOOL)animated {
    [self.content layoutSubtreeIfNeeded];
    const NSSize fit = self.content.fittingSize;
    const NSRect f = self.window.frame;
    NSRect want = [self.window frameRectForContentRect:NSMakeRect(0, 0, fit.width, fit.height)];
    want.origin.x = f.origin.x;
    want.origin.y = NSMaxY(f) - want.size.height;
    const NSRect screen = (self.window.screen ?: NSScreen.mainScreen).visibleFrame;
    if (NSMinY(want) < NSMinY(screen)) want.origin.y = NSMinY(screen);
    if (NSMaxY(want) > NSMaxY(screen)) want.origin.y = NSMaxY(screen) - want.size.height;
    if (NSEqualRects(NSIntegralRect(want), NSIntegralRect(f))) return;
    if (!animated) { [self.window setFrame:want display:YES]; return; }
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *c) {
        c.duration = 0.2;
        [self.window.animator setFrame:want display:YES];
    }];
}

// The settings open and close in place under the status: the window grows or shrinks to fit, and the section fades.
- (void)setSettingsOpen:(BOOL)open animated:(BOOL)animated {
    if (open == !self.settingsView.hidden) return;
    [NSUserDefaults.standardUserDefaults setBool:open forKey:@"SettingsOpen"];  // stays as left, next time too
    self.settingsButton.image = [NSImage imageWithSystemSymbolName:open ? @"chevron.up" : @"chevron.down" accessibilityDescription:nil];
    if (open) [self.settingsView load];
    if (!animated) { self.settingsView.hidden = !open; [self fitWindow:NO]; return; }
    if (open) {
        self.settingsView.alphaValue = 0;
        self.settingsView.hidden = NO;
        [self fitWindow:YES];
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *c) { c.duration = 0.25; self.settingsView.animator.alphaValue = 1; }];
    } else {
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *c) { c.duration = 0.12; self.settingsView.animator.alphaValue = 0; }
            completionHandler:^{
                self.settingsView.hidden = YES;
                self.settingsView.alphaValue = 1;
                [self fitWindow:YES];
            }];
    }
}

- (void)showSettings:(id)sender {
    (void)sender;
    [self setSettingsOpen:self.settingsView.hidden animated:YES];
}

- (void)showLog:(id)sender {
    (void)sender;
    NSURL *log = [NSURL fileURLWithPath:PCInstaller.logPath];
    if ([NSFileManager.defaultManager fileExistsAtPath:log.path]) [NSWorkspace.sharedWorkspace openURL:log];
    else self.message.stringValue = @"No log yet: the game hasn't run with it.";
}

- (NSButton *)link:(NSString *)title action:(SEL)action {
    NSButton *b = [NSButton buttonWithTitle:title target:self action:action];
    b.bordered = NO;
    b.attributedTitle = [[NSAttributedString alloc] initWithString:title attributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:12], NSForegroundColorAttributeName: NSColor.secondaryLabelColor}];
    return b;
}

- (void)applicationDidFinishLaunching:(NSNotification *)n {
    (void)n;
    NSMenu *bar = [NSMenu new], *appMenu = [NSMenu new];
    NSMenuItem *item = [NSMenuItem new];
    item.submenu = appMenu;
    [bar addItem:item];
    [appMenu addItemWithTitle:@"Settings" action:@selector(showSettings:) keyEquivalent:@","].target = self;
    [appMenu addItem:NSMenuItem.separatorItem];
    [appMenu addItemWithTitle:@"Quit PoE2 Mac Controller" action:@selector(terminate:) keyEquivalent:@"q"];
    NSApp.mainMenu = bar;

    // One dark, centred column: icon, name, status, one main button, quiet links, the note.
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 520)
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable |
                                                        NSWindowStyleMaskFullSizeContentView
                                                backing:NSBackingStoreBuffered defer:NO];
    self.window.title = @"PoE2 Mac Controller";
    self.window.titleVisibility = NSWindowTitleHidden;
    self.window.titlebarAppearsTransparent = YES;
    self.window.movableByWindowBackground = YES;
    self.window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    self.window.backgroundColor = PCTile();

    NSImageView *logo = [NSImageView imageViewWithImage:NSApp.applicationIconImage];
    [logo.widthAnchor constraintEqualToConstant:112].active = YES;
    [logo.heightAnchor constraintEqualToConstant:112].active = YES;
    NSTextField *title = [self label:@"PoE2 Mac Controller" size:22 bold:YES];
    NSTextField *sub = [self label:@"Controller support for Path of Exile 2 on Mac,\nthrough Steam Input, with rumble." size:12 bold:NO];
    sub.textColor = NSColor.secondaryLabelColor;
    sub.alignment = NSTextAlignmentCenter;
    self.rows = [NSStackView new];
    self.rows.orientation = NSUserInterfaceLayoutOrientationVertical;
    self.rows.alignment = NSLayoutAttributeLeading;
    self.rows.spacing = 8;
    NSButton *settings = [NSButton buttonWithTitle:@"Settings" target:self action:@selector(showSettings:)];
    settings.controlSize = NSControlSizeSmall;
    settings.image = [NSImage imageWithSystemSymbolName:@"chevron.down" accessibilityDescription:nil];
    settings.imagePosition = NSImageTrailing;
    self.settingsButton = settings;
    self.settingsView = [PCSettingsView new];
    self.settingsView.hidden = YES;
    self.message = [self label:@"" size:12 bold:NO];
    self.message.alignment = NSTextAlignmentCenter;
    self.message.textColor = NSColor.secondaryLabelColor;
    self.installButton = [NSButton buttonWithTitle:@"Install" target:self action:@selector(install:)];
    self.installButton.keyEquivalent = @"\r";
    self.installButton.bezelColor = PCGold();
    self.installButton.controlSize = NSControlSizeLarge;
    [self.installButton.widthAnchor constraintEqualToConstant:220].active = YES;
    self.uninstallButton = [self link:@"Uninstall" action:@selector(uninstall:)];
    NSTextField *dot = [self label:@"·" size:12 bold:NO];
    dot.textColor = NSColor.tertiaryLabelColor;
    NSStackView *links = [NSStackView stackViewWithViews:@[[self link:@"Show Log" action:@selector(showLog:)], dot, self.uninstallButton]];
    links.spacing = 6;
    NSTextField *note = [self label:@"Unofficial, not affiliated with Grinding Gear Games. Their terms forbid modifying the game client: "
                                    @"use it at your own risk." size:10 bold:NO];
    note.textColor = NSColor.tertiaryLabelColor;
    note.alignment = NSTextAlignmentCenter;

    NSStackView *all = [NSStackView stackViewWithViews:@[logo, title, sub, self.rows, settings, self.settingsView, self.message, self.installButton, links, note]];
    all.orientation = NSUserInterfaceLayoutOrientationVertical;
    all.alignment = NSLayoutAttributeCenterX;
    all.spacing = 14;
    all.edgeInsets = NSEdgeInsetsMake(44, 32, 34, 32);  // room below for the version
    [all setCustomSpacing:10 afterView:logo];
    [all setCustomSpacing:4 afterView:title];
    [all setCustomSpacing:24 afterView:sub];
    [all setCustomSpacing:12 afterView:self.rows];
    [all setCustomSpacing:12 afterView:settings];
    [all setCustomSpacing:20 afterView:self.settingsView];
    [all setCustomSpacing:8 afterView:self.installButton];
    [all setCustomSpacing:18 afterView:links];
    all.translatesAutoresizingMaskIntoConstraints = NO;
    self.content = all;
    [self.window.contentView addSubview:all];
    // The app's version, small, in the bottom-right corner.
    NSString *ver = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    NSTextField *version = [self label:[@"Version " stringByAppendingString:ver ?: @"?"] size:10 bold:NO];
    version.textColor = NSColor.tertiaryLabelColor;
    version.translatesAutoresizingMaskIntoConstraints = NO;
    [self.window.contentView addSubview:version];
    [NSLayoutConstraint activateConstraints:@[
        [version.trailingAnchor constraintEqualToAnchor:self.window.contentView.trailingAnchor constant:-12],
        [version.bottomAnchor constraintEqualToAnchor:self.window.contentView.bottomAnchor constant:-8],
    ]];
    [NSLayoutConstraint activateConstraints:@[
        [all.leadingAnchor constraintEqualToAnchor:self.window.contentView.leadingAnchor],
        [all.trailingAnchor constraintEqualToAnchor:self.window.contentView.trailingAnchor],
        [all.topAnchor constraintEqualToAnchor:self.window.contentView.topAnchor],
        [all.bottomAnchor constraintLessThanOrEqualToAnchor:self.window.contentView.bottomAnchor],  // fitWindow sizes the window
        [all.widthAnchor constraintEqualToConstant:440],
        [self.message.widthAnchor constraintEqualToAnchor:all.widthAnchor constant:-64],
        [note.widthAnchor constraintEqualToAnchor:all.widthAnchor constant:-64],
        [self.settingsView.widthAnchor constraintEqualToAnchor:all.widthAnchor constant:-64],
        [self.rows.widthAnchor constraintEqualToAnchor:all.widthAnchor constant:-64],  // a fixed left edge: rows don't shift with their text
    ]];
    [self refreshContent];
    [self setSettingsOpen:[NSUserDefaults.standardUserDefaults boolForKey:@"SettingsOpen"] animated:NO];
    [self fitWindow:NO];
    [self.window center];
    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)a { (void)a; return YES; }
- (void)applicationDidBecomeActive:(NSNotification *)n { (void)n; if (self.window) [self refresh]; }

@end

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc > 1 && argv[1][0] == '-' && argv[1][1] == '-') return commandLine(@(argv[1]), argc > 2 ? @(argv[2]) : nil);
        NSApplication *app = NSApplication.sharedApplication;
        AppDelegate *d = [AppDelegate new];
        app.delegate = d;
        app.activationPolicy = NSApplicationActivationPolicyRegular;
        [app run];
    }
    return 0;
}
