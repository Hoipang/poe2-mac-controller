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
             @"menu_icon": @"Input-method icon"}[key];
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

@implementation PCSettingsView {
    NSDictionary<NSString *, NSSwitch *> *_switches;
    NSDictionary<NSString *, NSTextField *> *_labels;
    NSTextField *_footer;
    NSPopover *_popover;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.wantsLayer = YES;
    self.layer.backgroundColor = [NSColor colorWithWhite:1 alpha:0.06].CGColor;
    self.layer.cornerRadius = 10;

    NSMutableArray *views = [NSMutableArray array];
    NSMutableDictionary *switches = [NSMutableDictionary dictionary], *labels = [NSMutableDictionary dictionary];
    NSString *master = PCSettingKeys().firstObject;  // the heading: everything else only applies while it's on
    for (NSString *k in PCSettingKeys()) {
        NSSwitch *s = [NSSwitch new];
        s.controlSize = NSControlSizeSmall;
        s.target = self;
        s.action = @selector(changed:);
        s.identifier = k;
        switches[k] = s;
        NSTextField *l = [k isEqual:master] ? Label(Title(k), 14, YES) : Label(Title(k), 13, NO);
        labels[k] = l;
        [l setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        NSButton *info = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"info.circle" accessibilityDescription:@"About this setting"]
                                            target:self action:@selector(explain:)];
        info.bordered = NO;
        info.contentTintColor = NSColor.secondaryLabelColor;
        info.identifier = k;
        info.toolTip = Tip(k);
        NSStackView *row = [NSStackView new];
        row.spacing = 6;
        row.alignment = NSLayoutAttributeCenterY;
        [row addView:l inGravity:NSStackViewGravityLeading];
        [row addView:info inGravity:NSStackViewGravityLeading];
        [row addView:s inGravity:NSStackViewGravityTrailing];
        [views addObject:row];
        if ([k isEqual:master]) {
            NSBox *line = [NSBox new];
            line.boxType = NSBoxSeparator;
            [views addObject:line];
        }
    }
    _switches = switches;
    _labels = labels;
    _footer = Label(@"Changes apply the next time the game starts.", 11, NO);
    _footer.textColor = NSColor.secondaryLabelColor;
    [views addObject:_footer];

    NSStackView *all = [NSStackView stackViewWithViews:views];
    all.orientation = NSUserInterfaceLayoutOrientationVertical;
    all.alignment = NSLayoutAttributeLeading;
    all.spacing = 10;
    all.edgeInsets = NSEdgeInsetsMake(14, 16, 12, 16);
    [all setCustomSpacing:14 afterView:views[views.count - 2]];
    all.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:all];
    NSMutableArray *c = [NSMutableArray arrayWithArray:@[
        [all.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [all.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [all.topAnchor constraintEqualToAnchor:self.topAnchor],
        [all.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
    ]];
    for (NSView *v in views) [c addObject:[v.widthAnchor constraintEqualToAnchor:all.widthAnchor constant:-32]];
    [NSLayoutConstraint activateConstraints:c];
    [self load];
    return self;
}

- (void)load {
    NSDictionary *v = PCSettingsRead();
    for (NSString *k in PCSettingKeys()) _switches[k].state = [v[k] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
    _footer.stringValue = @"Changes apply the next time the game starts.";
    _footer.textColor = NSColor.secondaryLabelColor;
    [self updateDependents];
}

// While the heading's switch is off, the others keep their values but are greyed out: they don't apply.
- (void)updateDependents {
    NSString *master = PCSettingKeys().firstObject;
    const BOOL on = _switches[master].state == NSControlStateValueOn;
    for (NSString *k in PCSettingKeys()) {
        if ([k isEqual:master]) continue;
        _switches[k].enabled = on;
        _labels[k].textColor = on ? NSColor.labelColor : NSColor.tertiaryLabelColor;
    }
}

// The ⓘ: the setting's explanation in a popover next to it.
- (void)explain:(NSButton *)sender {
    BOOL same = _popover.shown && [_popover.contentViewController.representedObject isEqual:sender.identifier];
    [_popover close];
    if (same) return;
    NSTextField *t = [NSTextField wrappingLabelWithString:Tip(sender.identifier)];
    t.font = [NSFont systemFontOfSize:12];
    t.selectable = NO;
    t.translatesAutoresizingMaskIntoConstraints = NO;
    NSViewController *vc = [NSViewController new];
    vc.representedObject = sender.identifier;
    vc.view = [NSView new];
    [vc.view addSubview:t];
    [NSLayoutConstraint activateConstraints:@[
        [t.leadingAnchor constraintEqualToAnchor:vc.view.leadingAnchor constant:12],
        [t.trailingAnchor constraintEqualToAnchor:vc.view.trailingAnchor constant:-12],
        [t.topAnchor constraintEqualToAnchor:vc.view.topAnchor constant:10],
        [t.bottomAnchor constraintEqualToAnchor:vc.view.bottomAnchor constant:-10],
        [t.widthAnchor constraintEqualToConstant:260],
    ]];
    _popover = [NSPopover new];
    _popover.behavior = NSPopoverBehaviorTransient;
    _popover.contentViewController = vc;
    [_popover showRelativeToRect:sender.bounds ofView:sender preferredEdge:NSRectEdgeMaxY];
}

- (void)changed:(NSSwitch *)sender {
    NSMutableDictionary *v = [PCSettingsRead() mutableCopy];
    v[sender.identifier] = @(sender.state == NSControlStateValueOn);
    NSString *why = nil;
    if (PCSettingsWrite(v, &why)) { [self updateDependents]; return; }
    _footer.stringValue = [NSString stringWithFormat:@"Couldn't save the settings: %@", why];
    _footer.textColor = NSColor.systemRedColor;
    sender.state = sender.state == NSControlStateValueOn ? NSControlStateValueOff : NSControlStateValueOn;
}

@end
