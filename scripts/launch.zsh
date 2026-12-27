#!/bin/zsh
# Steam Launch Options launcher, shared by poe2-mac-controller and poe2-mac-boost (the same file in both).
#   Launch Options:  "<folder>/launch.sh" %command%
# launch.sh is scripts/launch.c, an Apple Silicon program that runs this script (installed beside it as launch.zsh).
# Steam starts launch-option commands preferring Intel code; a script there would run its shell under Rosetta, which
# macOS 27 doesn't install by default ("Failed to start process for this game: OS Error 0").
# The folder this script sits in is the host: its library is always loaded. The other project is the peer: its library
# is added when it is installed (its folder has a "peer" file and its library), so either project's launch option
# loads both. Leading NAME=value arguments (left over from older launch options) are skipped, not exported.
# On macOS, Steam doesn't take NAME=value in front of the command, and %command% is the game's .app bundle. This starts
# the bundle the normal macOS way (LaunchServices, as Steam and the Finder do), so the game comes up as the active app
# and its full-screen setting applies, with the libraries added to DYLD_INSERT_LIBRARIES. Steam's own variables for the
# game (SteamAppId, ...) and SDL_* are passed on. The script waits until the game quits, so Steam sees it running.
set -u
here=${0:A:h} base=${0:A:h:h} libs=()
for entry in poe2-mac-controller/libpoe2controller.dylib poe2-mac-boost/libpoe2boost.dylib; do
    dir=$base/${entry%%/*} lib=$base/$entry
    [[ -f $lib ]] || continue
    [[ $dir == "$here" || -f $dir/peer ]] && libs+=$lib
done
lib=${(j.:.)libs}
[[ -n $lib ]] || print -u2 "poe2-mac: no library found next to ${0:A}"
while [[ ${1:-} == [A-Za-z_]*=* ]]; do shift; done
app=${1:-}
[[ -n $app ]] && shift
app=${app%/}
if [[ $app != *.app ]]; then  # not a bundle: start the program directly
    [[ -x $app ]] || { print -u2 "poe2-mac: game not found: $app"; exit 1; }
    [[ -n $lib ]] && export DYLD_INSERT_LIBRARIES="$lib${DYLD_INSERT_LIBRARIES:+:$DYLD_INSERT_LIBRARIES}"
    exec "$app" "$@"
fi
[[ -d $app ]] || { print -u2 "poe2-mac: game not found: $app"; exit 1; }
envs=()
[[ -n $lib ]] && envs+=(--env "DYLD_INSERT_LIBRARIES=$lib")
for line in ${(f)"$(/usr/bin/env)"}; do
    [[ $line == (Steam|STEAM|SDL_)*=* ]] && envs+=(--env "$line")
done
exec /usr/bin/open -W -n -a "$app" "${envs[@]}" --args "$@"
