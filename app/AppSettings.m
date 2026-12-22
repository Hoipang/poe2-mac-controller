// settings.json and the Settings window: see AppSettings.h.
#import "AppSettings.h"

#import "SharedLaunch.h"

NSArray<NSString *> *PCSettingKeys(void) { return @[@"enabled", @"rumble", @"panel_fix", @"menu_icon"]; }
NSString *PCSettingsPath(void) { return [SLFolder(SLController) stringByAppendingPathComponent:@"settings.json"]; }

static BOOL isBool(id v) { return [v isKindOfClass:[NSNumber class]] && CFGetTypeID((__bridge CFTypeRef)v) == CFBooleanGetTypeID(); }

NSDictionary<NSString *, NSNumber *> *PCSettingsRead(void) {
    NSData *d = [NSData dataWithContentsOfFile:PCSettingsPath()];
    id root = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *k in PCSettingKeys()) {
        id v = [root isKindOfClass:[NSDictionary class]] ? root[k] : nil;
        out[k] = @(isBool(v) ? [v boolValue] : YES);
    }
    return out;
}

BOOL PCSettingsWrite(NSDictionary<NSString *, NSNumber *> *values, NSString **why) {
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    for (NSString *k in PCSettingKeys()) all[k] = values[k] ? @([values[k] boolValue]) : @YES;
    NSError *e = nil;
    NSData *d = [NSJSONSerialization dataWithJSONObject:all options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:&e];
    if (d && [NSFileManager.defaultManager createDirectoryAtPath:PCSettingsPath().stringByDeletingLastPathComponent
                                     withIntermediateDirectories:YES attributes:nil error:&e] &&
        [d writeToFile:PCSettingsPath() options:NSDataWritingAtomic error:&e]) return YES;
    if (why) *why = e.localizedDescription ?: @"can't write the settings";
    return NO;
}

NSColor *PCGold(void) { return [NSColor colorWithSRGBRed:0.886 green:0.745 blue:0.416 alpha:1]; }
NSColor *PCTile(void) { return [NSColor colorWithSRGBRed:0.157 green:0.157 blue:0.161 alpha:1]; }

// ---------- The window ----------

static NSString *Title(NSString *key) {
    return @{@"enabled": @"Controller support", @"rumble": @"Rumble", @"panel_fix": @"Area panel fix",
             @"menu_icon": @"Input-method icon in the options menu"}[key];
}

static NSString *Tip(NSString *key) {
    return @{
        @"enabled": @"Turns the whole controller library on or off. Off: the game starts as if this tool weren't "
                    @"installed, with keyboard and mouse only.",
        @"rumble": @"Plays the game's own rumble effects on your controller: hits, skills, menus and the low-life "
                   @"heartbeat.",
        @"panel_fix": @"Fixes a game bug that controller mode runs into: opening the inventory after an area change can "
                      @"crash the game. Best left on.",
        @"menu_icon": @"Shows the controller icon next to \"Controller\" in Options → Input → Input Method.",
    }[key];
}

static NSTextField *Label(NSString *s, CGFloat size, BOOL bold) {
    NSTextField *t = [NSTextField wrappingLabelWithString:s];
    t.font = bold ? [NSFont boldSystemFontOfSize:size] : [NSFont systemFontOfSize:size];
    t.selectable = NO;
    return t;
}

@implementation PCSettingsWindow {
    NSDictionary<NSString *, NSSwitch *> *_switches;
    NSTextField *_footer;
}

- (instancetype)init {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 380, 10)
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskFullSizeContentView
                                                backing:NSBackingStoreBuffered defer:YES];
    w.title = @"Settings";
    w.titleVisibility = NSWindowTitleHidden;
    w.titlebarAppearsTransparent = YES;
    w.movableByWindowBackground = YES;
    w.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    w.backgroundColor = PCTile();
    w.releasedWhenClosed = NO;
    if (!(self = [super initWithWindow:w])) return nil;

    NSMutableArray *views = [NSMutableArray arrayWithObject:Label(@"Settings", 17, YES)];
    NSMutableDictionary *switches = [NSMutableDictionary dictionary];
    for (NSString *k in PCSettingKeys()) {
        NSSwitch *s = [NSSwitch new];
        s.target = self;
        s.action = @selector(changed:);
        s.identifier = k;
        switches[k] = s;
        NSTextField *l = Label(Title(k), 13, NO);
        [l setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        [l setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        NSStackView *row = [NSStackView stackViewWithViews:@[l, s]];
        row.distribution = NSStackViewDistributionFill;
        row.alignment = NSLayoutAttributeCenterY;
        l.toolTip = s.toolTip = row.toolTip = Tip(k);
        [views addObject:row];
    }
    _switches = switches;
    _footer = Label(@"Changes apply the next time the game starts.", 11, NO);
    _footer.textColor = NSColor.secondaryLabelColor;
    [views addObject:_footer];

    NSStackView *all = [NSStackView stackViewWithViews:views];
    all.orientation = NSUserInterfaceLayoutOrientationVertical;
    all.alignment = NSLayoutAttributeLeading;
    all.spacing = 14;
    all.edgeInsets = NSEdgeInsetsMake(40, 28, 22, 28);
    [all setCustomSpacing:18 afterView:views[0]];
    [all setCustomSpacing:20 afterView:views[views.count - 2]];
    all.translatesAutoresizingMaskIntoConstraints = NO;
    [w.contentView addSubview:all];
    NSMutableArray *c = [NSMutableArray arrayWithArray:@[
        [all.leadingAnchor constraintEqualToAnchor:w.contentView.leadingAnchor],
        [all.trailingAnchor constraintEqualToAnchor:w.contentView.trailingAnchor],
        [all.topAnchor constraintEqualToAnchor:w.contentView.topAnchor],
        [all.bottomAnchor constraintEqualToAnchor:w.contentView.bottomAnchor],
        [all.widthAnchor constraintEqualToConstant:380],
        [_footer.widthAnchor constraintEqualToAnchor:all.widthAnchor constant:-56],
    ]];
    for (NSUInteger i = 1; i + 1 < views.count; i++) [c addObject:[[views[i] widthAnchor] constraintEqualToAnchor:all.widthAnchor constant:-56]];
    [NSLayoutConstraint activateConstraints:c];
    return self;
}

- (void)load {
    NSDictionary *v = PCSettingsRead();
    for (NSString *k in PCSettingKeys()) _switches[k].state = [v[k] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
    _footer.stringValue = @"Changes apply the next time the game starts.";
    _footer.textColor = NSColor.secondaryLabelColor;
}

- (void)changed:(NSSwitch *)sender {
    NSMutableDictionary *v = [PCSettingsRead() mutableCopy];
    v[sender.identifier] = @(sender.state == NSControlStateValueOn);
    NSString *why = nil;
    if (PCSettingsWrite(v, &why)) return;
    _footer.stringValue = [NSString stringWithFormat:@"Couldn't save the settings: %@", why];
    _footer.textColor = NSColor.systemRedColor;
    sender.state = sender.state == NSControlStateValueOn ? NSControlStateValueOff : NSControlStateValueOn;
}

- (void)show {
    [self load];
    if (!self.window.isVisible) [self.window center];
    [self.window makeKeyAndOrderFront:nil];
}

@end
