// Path of Exile 2 has one launch option in Steam, shared by poe2-mac-controller and poe2-mac-boost. Shared,
// byte-identical, with the other project: keep it free of anything specific to one of the two.
//
// Each project installs into its own folder (launch.sh, its library, and a `peer` file saying it follows these rules).
// launch.sh is an Apple Silicon program that runs launch.zsh beside it (scripts/launch.c); before controller 0.1.5 and
// boost 0.1.1 it was the script itself, which Steam runs under Rosetta. The peer's launcher still a script counts as no
// host, so installing either project takes the line over and the game starts without Rosetta.
// The line holds one launcher, the host's: "<host>/launch.sh" %command%, with anything else already there kept around
// it. Each launcher also loads the other project's library, so the second install leaves the line alone. Uninstalling
// the host hands the line over to the other project, or, if it is the last one, puts back the line from before either
// (kept in the host's folder as launch-previous.json, which moves with the host).
#import <Foundation/Foundation.h>

#define SL_VERSION 1   // this module's revision
#define SL_PROTOCOL 1  // what the peer file holds: the rules an install follows

typedef NS_ENUM(NSInteger, SLProject) { SLController, SLBoost };
typedef NS_ENUM(NSInteger, SLHost) { SLHostNone, SLHostSelf, SLHostPeer, SLHostMissing };  // Missing: a launcher of ours whose launch.sh doesn't exist
typedef struct { BOOL found, peerInstalled, peerTooOld; SLHost host; } SLState;

NSString *SLName(SLProject p);       // @"PoE2 Mac Controller" / @"PoE2 Mac Boost"
NSString *SLFolder(SLProject p);     // NSHomeDirectory()/Library/Application Support/poe2-mac-controller|poe2-mac-boost
NSString *SLLauncher(SLProject p);   // <folder>/launch.sh
NSString *SLLibrary(SLProject p);    // <folder>/libpoe2controller.dylib | libpoe2boost.dylib
BOOL SLWritePeerFile(SLProject me, NSString **why);   // <folder>/peer = "1\n"
// found: Steam's settings read. peerInstalled: the other project's library and a valid peer file. peerTooOld: its
// library without one (an install from before these rules). host: whose launcher the line holds.
SLState SLRead(NSString *configPath, SLProject me);
NSString *SLGate(SLProject me);      // nil, or "Update <peer> to <version> or later first, then install <me>."
// Steam closed. Self/peer host: no change. None/Missing: me becomes host (a launcher of ours already on the line is
// replaced in place; else mine goes before %command%); first time, the line as it was (ours removed; nil if empty or
// only %command%) is saved to <my folder>/launch-previous.json {"launch_options": …}, or the peer's record is taken
// over (removed from its folder only once the line is written).
// POE2_[A-Z_]+=value tokens right after any of our launchers are removed and returned in *settings (name → value).
// With settings NULL (a caller not collecting them) they stay where they are while the line has a host (Self/Peer).
BOOL SLInstall(NSString *configPath, SLProject me, NSDictionary<NSString *, NSString *> **settings, NSString **why);
// Steam closed. Me host + peer installed (with its launch.sh): peer's launcher replaces mine in place,
// launch-previous.json moves to the peer's folder (also on a later call, if it was left behind). Me host, no peer:
// line restored from launch-previous.json (key removed when it was nil; with no record, the line without ours).
// "Me host" includes my launcher whose launch.sh is already gone, and any launcher of ours whose launch.sh is gone (the
// other's folder deleted by hand: its record went with it, so with none of mine the line without ours comes back).
// Peer host or none: Steam untouched. Always deletes my launch-previous.json afterwards. No Steam account: YES, even with Steam open.
BOOL SLUninstall(NSString *configPath, SLProject me, NSString **why);
