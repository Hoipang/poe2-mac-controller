#!/bin/zsh
# Steam Launch Options launcher.
#   Launch Options:  "<this script>" %command%
#   Settings:        "<this script>" POE2_CONTROLLER_RUMBLE=0 %command%
# On macOS, Steam doesn't take NAME=value in front of the command (it tries to run "NAME=value" as the program), and
# %command% is the game's .app bundle. This starts the bundle the normal macOS way (LaunchServices, as Steam and the
# Finder do), so the game comes up as the active app and its full-screen setting applies, with the library added to
# DYLD_INSERT_LIBRARIES. Steam's own variables for the game (SteamAppId, ...) and every POE2_* setting are passed on.
# The script waits until the game quits, so Steam sees the game running for the whole session.
set -u
here=${0:A:h}
lib="$here/libpoe2controller.dylib"
while [[ ${1:-} == [A-Za-z_]*=* ]]; do export "$1"; shift; done
app=${1:-}
[[ -n $app ]] && shift
app=${app%/}
if [[ $app != *.app ]]; then  # not a bundle: start the program directly
    [[ -x $app ]] || { print -u2 "poe2-mac-controller: game not found: $app"; exit 1; }
    [[ -f $lib ]] && export DYLD_INSERT_LIBRARIES="$lib${DYLD_INSERT_LIBRARIES:+:$DYLD_INSERT_LIBRARIES}"
    exec "$app" "$@"
fi
[[ -d $app ]] || { print -u2 "poe2-mac-controller: game not found: $app"; exit 1; }
envs=()
[[ -f $lib ]] && envs+=(--env "DYLD_INSERT_LIBRARIES=$lib")
for line in ${(f)"$(/usr/bin/env)"}; do
    [[ $line == (Steam|STEAM|POE2_|SDL_)*=* ]] && envs+=(--env "$line")
done
exec /usr/bin/open -W -n -a "$app" "${envs[@]}" --args "$@"
