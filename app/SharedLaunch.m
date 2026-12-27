// The launch option shared by poe2-mac-controller and poe2-mac-boost: see SharedLaunch.h.
#import "SharedLaunch.h"
#import "SteamVDF.h"

// ---------- The two projects ----------

static SLProject Peer(SLProject p) { return p == SLController ? SLBoost : SLController; }
NSString *SLName(SLProject p) { return p == SLController ? @"PoE2 Mac Controller" : @"PoE2 Mac Boost"; }
static NSString *MinVersion(SLProject p) { return p == SLController ? @"0.1.3" : @"0.1.0"; }  // the first following these rules
NSString *SLFolder(SLProject p) {
    return [NSHomeDirectory() stringByAppendingPathComponent:
        p == SLController ? @"Library/Application Support/poe2-mac-controller" : @"Library/Application Support/poe2-mac-boost"];
}
NSString *SLLauncher(SLProject p) { return [SLFolder(p) stringByAppendingPathComponent:@"launch.sh"]; }
NSString *SLLibrary(SLProject p) {
    return [SLFolder(p) stringByAppendingPathComponent:p == SLController ? @"libpoe2controller.dylib" : @"libpoe2boost.dylib"];
}
static NSString *PeerFile(SLProject p) { return [SLFolder(p) stringByAppendingPathComponent:@"peer"]; }
static NSString *PreviousFile(SLProject p) { return [SLFolder(p) stringByAppendingPathComponent:@"launch-previous.json"]; }
static BOOL exists(NSString *path) { return [NSFileManager.defaultManager fileExistsAtPath:path]; }
// A launcher from before launch.sh became an Apple Silicon program (controller 0.1.4, boost 0.1.0 and older): a script.
// Steam runs a script's shell under Rosetta, which macOS 27 doesn't install by default, so the game won't start.
static BOOL oldScript(NSString *path) {
    NSFileHandle *h = [NSFileHandle fileHandleForReadingAtPath:path];
    NSData *d = [h readDataUpToLength:2 error:NULL];
    [h closeFile];
    return d.length == 2 && !memcmp(d.bytes, "#!", 2);
}

BOOL SLWritePeerFile(SLProject me, NSString **why) {
    [NSFileManager.defaultManager createDirectoryAtPath:SLFolder(me) withIntermediateDirectories:YES attributes:nil error:NULL];
    NSError *e = nil;
    if ([[NSString stringWithFormat:@"%d\n", SL_PROTOCOL] writeToFile:PeerFile(me) atomically:YES encoding:NSUTF8StringEncoding error:&e]) return YES;
    if (why) *why = e.localizedDescription ?: @"can't write the peer file";
    return NO;
}

static NSInteger protocolOf(SLProject p) {  // the peer file's number; 0 if none or not a number
    NSString *t = [[NSString stringWithContentsOfFile:PeerFile(p) encoding:NSUTF8StringEncoding error:NULL]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSScanner *sc = t ? [NSScanner scannerWithString:t] : nil;
    NSInteger n = 0;
    return [sc scanInteger:&n] && sc.atEnd && n > 0 ? n : 0;
}
static BOOL installed(SLProject p) { return protocolOf(p) >= 1 && exists(SLLibrary(p)); }
static BOOL canHost(SLProject p) { return installed(p) && exists(SLLauncher(p)); }

NSString *SLGate(SLProject me) {
    SLProject peer = Peer(me);
    if (!exists(SLLibrary(peer)) || protocolOf(peer) >= 1) return nil;
    return [NSString stringWithFormat:@"Update %@ to %@ or later first, then install %@.", SLName(peer), MinVersion(peer), SLName(me)];
}

// ---------- The line ----------

// Any launcher of ours (old name included) with the settings after it: 1 its path, 2 the settings, 3 the space after.
static NSRegularExpression *OurLauncher(void) {
    static NSRegularExpression *re;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        re = [NSRegularExpression regularExpressionWithPattern:@"\"([^\"]*poe2-mac-(?:controller|gamepad|boost)[^\"]*/launch\\.sh)\"((?:\\s+POE2_[A-Z_]+=\\S*)*)(\\s*)"
                                                       options:0 error:NULL];
    });
    return re;
}
static NSString *trim(NSString *s) { return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; }
static NSArray<NSTextCheckingResult *> *ours(NSString *line) {
    return line ? [OurLauncher() matchesInString:line options:0 range:NSMakeRange(0, line.length)] : @[];
}
static NSString *hostPath(NSString *line) {
    NSTextCheckingResult *m = ours(line).firstObject;
    return m ? [line substringWithRange:[m rangeAtIndex:1]] : nil;
}

static SLHost hostOf(NSString *line, SLProject me) {
    NSString *path = hostPath(line);
    if (!path) return SLHostNone;
    if (!exists(path)) return SLHostMissing;
    if ([path isEqual:SLLauncher(me)]) return SLHostSelf;
    // The peer's launcher from an older version (a script): replaced in place like none, so updating either project
    // fixes the launch; that version takes over the line again by the same rules.
    if ([path isEqual:SLLauncher(Peer(me))]) return oldScript(path) ? SLHostNone : SLHostPeer;
    return SLHostNone;  // an older install's launcher, still on disk: replaced like none
}

// Each launcher of ours without its settings (collected into `settings`). With `launcher`, the first becomes it, in
// place, and any others go.
static NSString *rewrite(NSString *line, NSString *launcher, NSMutableDictionary *settings) {
    NSMutableString *out = [line mutableCopy];
    NSArray<NSTextCheckingResult *> *all = ours(line);
    for (NSTextCheckingResult *m in all.reverseObjectEnumerator) {
        NSString *set = [line substringWithRange:[m rangeAtIndex:2]];
        for (NSString *tok in [set componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]) {
            NSRange eq = [tok rangeOfString:@"="];
            if (eq.location != NSNotFound) settings[[tok substringToIndex:eq.location]] = [tok substringFromIndex:eq.location + 1];
        }
        if (launcher && m != all.firstObject) { [out deleteCharactersInRange:m.range]; continue; }
        [out replaceCharactersInRange:m.range withString:[NSString stringWithFormat:@"\"%@\"%@",
            launcher ?: [line substringWithRange:[m rangeAtIndex:1]], [line substringWithRange:[m rangeAtIndex:3]]]];
    }
    return out;
}
static NSString *withoutOurs(NSString *line) {
    return trim([OurLauncher() stringByReplacingMatchesInString:line ?: @"" options:0 range:NSMakeRange(0, line.length) withTemplate:@""]);
}
// A launcher of ours already there becomes this one, in place. Else it goes immediately before %command%, everything
// else in place; with no %command%, "<launcher>" %command% <line>.
static NSString *withLauncher(NSString *line, NSString *launcher) {
    if (ours(line).count) return trim(rewrite(line, launcher, nil));
    NSString *prev = withoutOurs(line), *l = [NSString stringWithFormat:@"\"%@\" %%command%%", launcher];
    NSRange cmd = [prev rangeOfString:@"%command%"];
    if (cmd.location != NSNotFound) return [prev stringByReplacingCharactersInRange:cmd withString:l];
    return trim([NSString stringWithFormat:@"%@ %@", l, prev]);
}

static NSString *lineIn(NSArray *tree) {
    id lo = SVGet(tree, SVLaunchPath());
    return [lo isKindOfClass:[NSString class]] ? SVUnescape(lo) : nil;
}

// ---------- Reading and changing it ----------

SLState SLRead(NSString *configPath, SLProject me) {
    SLState s = {0};
    s.peerInstalled = installed(Peer(me));
    s.peerTooOld = SLGate(me) != nil;
    NSMutableArray *tree = configPath ? SVLoad(configPath, NULL) : nil;
    if (!tree) return s;
    s.found = YES;
    s.host = hostOf(lineIn(tree), me);
    return s;
}

static BOOL steamOpen(NSString **why) {
    if (!SVSteamRunning()) return NO;
    if (why) *why = @"Steam is open";
    return YES;
}

// The line from before either project, kept once: an earlier record (in either folder) wins, and is copied into mine
// (the peer's copy goes once the line is mine, so a failed write loses nothing).
static BOOL savePrevious(SLProject me, NSString *line, NSString **why) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *mine = PreviousFile(me), *theirs = PreviousFile(Peer(me));
    if (exists(mine)) return YES;
    [fm createDirectoryAtPath:SLFolder(me) withIntermediateDirectories:YES attributes:nil error:NULL];
    if (exists(theirs) && [fm copyItemAtPath:theirs toPath:mine error:NULL]) return YES;
    NSString *kept = withoutOurs(line);
    BOOL none = !kept.length || [kept isEqual:@"%command%"];  // only %command% left: the same as none
    NSData *d = [NSJSONSerialization dataWithJSONObject:@{@"launch_options": none ? NSNull.null : kept} options:0 error:NULL];
    if ([d writeToFile:mine atomically:YES]) return YES;
    if (why) *why = @"can't save the current launch options for uninstall";
    return NO;
}

BOOL SLInstall(NSString *configPath, SLProject me, NSDictionary<NSString *, NSString *> **settings, NSString **why) {
    if (steamOpen(why)) return NO;
    NSMutableArray *tree = configPath ? SVLoad(configPath, NULL) : nil;
    if (!tree) { if (why) *why = configPath ? @"can't read Steam's settings safely" : @"no Steam account found (start Steam once)"; return NO; }
    NSArray *before = SCParse(SCWrite(tree));
    NSString *line = lineIn(tree);
    NSMutableDictionary *found = [NSMutableDictionary dictionary];
    // Settings off, launchers where they are; only for a caller that keeps them (else they stay for their owner).
    NSString *next = settings ? rewrite(line, nil, found) : line;
    SLHost host = hostOf(line, me);
    BOOL becomeHost = host != SLHostSelf && host != SLHostPeer;
    if (becomeHost) {
        if (!savePrevious(me, line, why)) return NO;
        next = withLauncher(line, SLLauncher(me));
    }
    if (![next isEqual:line]) {
        SVPut(tree, SVLaunchPath(), SVEscape(next));
        if (!SVSave(configPath, before, tree, @[SVLaunchPath()], why)) return NO;
    }
    if (becomeHost) [NSFileManager.defaultManager removeItemAtPath:PreviousFile(Peer(me)) error:NULL];  // only the host keeps one
    if (settings) *settings = found;
    return YES;
}

BOOL SLUninstall(NSString *configPath, SLProject me, NSString **why) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *mine = PreviousFile(me);
    if (!configPath) { [fm removeItemAtPath:mine error:NULL]; return YES; }  // no Steam account: nothing there to undo
    if (steamOpen(why)) return NO;
    NSMutableArray *tree = SVLoad(configPath, NULL);
    if (!tree) { if (why) *why = @"can't read Steam's settings safely"; return NO; }
    NSArray *before = SCParse(SCWrite(tree));
    NSString *line = lineIn(tree);
    SLProject peer = Peer(me);
    // My launcher, even with its launch.sh already gone, or any launcher of ours that's gone (its folder deleted by
    // hand, its record with it): hand over or restore rather than leave a dead launcher.
    if ([hostPath(line) isEqual:SLLauncher(me)] || hostOf(line, me) == SLHostMissing) {
        BOOL handOver = canHost(peer);
        if (handOver) {
            SVPut(tree, SVLaunchPath(), SVEscape(rewrite(line, SLLauncher(peer), nil)));
        } else {
            NSData *d = [NSData dataWithContentsOfFile:mine];
            NSDictionary *state = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
            id prev = [state isKindOfClass:[NSDictionary class]] ? state[@"launch_options"] : withoutOurs(line);  // no record: the line without us
            if ([prev isKindOfClass:[NSString class]] && [prev length] && ![prev isEqual:@"%command%"]) SVPut(tree, SVLaunchPath(), SVEscape(prev));
            else SVRemove(tree, SVLaunchPath());
        }
        if (!SVSave(configPath, before, tree, @[SVLaunchPath()], why)) return NO;
        if (handOver && exists(mine)) [fm removeItemAtPath:PreviousFile(peer) error:NULL];
    }
    // The record stays with the projects: to the peer, if it has none (also after a hand-over that stopped short).
    if (exists(mine) && canHost(peer) && !exists(PreviousFile(peer)) && ![fm moveItemAtPath:mine toPath:PreviousFile(peer) error:NULL]) {
        if (why) *why = @"can't hand the saved launch options over"; return NO;
    }
    [fm removeItemAtPath:mine error:NULL];
    return YES;
}
