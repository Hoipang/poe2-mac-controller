#!/bin/zsh
# The app's command line (build/app-bin) on a temp home and a stand-in Steam folder: install, update from 0.1.2,
# settings, uninstall, hand-over to PoE2 Mac Boost, and the version gate. Never touches the real ~/Library or Steam:
# HOME and CFFIXED_USER_HOME (what NSHomeDirectory follows) point at a temp folder, POE2_STEAM_DIR at a stand-in Steam
# (which also counts as closed, and the game as not running), and POE2_CONTROLLER_RESOURCES at a temp copy of the app's
# resources.
set -u
root=${0:A:h:h}
bin=$root/build/app-bin
# NSHomeDirectory() drops /private from /private/var/...: use the same spelling, so paths compare equal.
tmp=${$(mktemp -d):A}; tmp=${tmp#/private}; trap 'rm -rf "$tmp"' EXIT
fail=0
check() {  # name, expected, actual
    if [[ $2 == $3 ]]; then print "  ok   $1"; else print "  FAIL $1\n       want: $2\n       got:  $3"; fail=1; fi
}

# The app's resources: the launcher and layouts from the source tree, a stand-in library.
res=$tmp/resources
mkdir -p $res
cp $root/build/launch $res/launch.sh; cp $root/scripts/launch.zsh $res/; cp -R $root/steam_input $res/
print 'stand-in library' > $res/libpoe2controller.dylib

# localconfig.vdf (the layout of tests/test_steam_config.m): another game's options, another block, and Path of Exile 2's
# launch options ($1, as written in the file: quotes escaped) and Steam Input ($2), each left out when empty.
config() {
    local lo=${1:-} si=${2:-}
    cat <<EOF
"UserLocalConfigStore"
{
	"friends"
	{
		"name"		"someone"
	}
	"Software"
	{
		"Valve"
		{
			"Steam"
			{
				"apps"
				{
					"730"
					{
						"LaunchOptions"		"-novid"
					}
					"2694490"
					{
						"LastPlayed"		"1765000000"
EOF
    [[ -n $lo ]] && print -r -- "						\"LaunchOptions\"		\"$lo\""
    cat <<EOF
					}
				}
			}
		}
	}
	"apps"
	{
		"2694490"
		{
EOF
    [[ -n $si ]] && print -r -- "			\"UseSteamControllerConfig\"		\"$si\""
    cat <<EOF
		}
	}
}
EOF
}

fresh() {  # name, launch options (<C> and <B>: the two folders), Steam Input: a new home, Steam folder (with the game), config
    home=$tmp/$1/home steam=$tmp/$1/steam
    C="$home/Library/Application Support/poe2-mac-controller" B="$home/Library/Application Support/poe2-mac-boost"
    cfg=$steam/userdata/12345/config/localconfig.vdf
    mkdir -p "$home/Library" ${cfg:h} "$steam/steamapps/common/Path of Exile 2/PathOfExileClient.app"
    local lo=${2:-}
    lo=${lo//<C>/$C}; lo=${lo//<B>/$B}
    config "$lo" "${3:-}" > $cfg
}
app() { HOME=$home CFFIXED_USER_HOME=$home POE2_STEAM_DIR=$steam POE2_CONTROLLER_RESOURCES=$res POE2_TEST_GAME_RUNNING=${POE2_TEST_GAME_RUNNING:-0} $bin "$@"; }
line() {  # the game's launch options, unescaped; (none) if absent
    local l=$(sed -n '/"2694490"/,/}/s/^[[:space:]]*"LaunchOptions"[[:space:]]*"\(.*\)"$/\1/p' $cfg)
    [[ -n $l ]] && print -r -- ${l//\\\"/\"} || print "(none)"
}
input() { local v=$(sed -n 's/^[[:space:]]*"UseSteamControllerConfig"[[:space:]]*"\(.*\)"$/\1/p' $cfg); print -r -- "${v:-(none)}"; }
fakeBoost() {  # an installed PoE2 Mac Boost (peer file unless "old"; "script": 0.1.0, whose launch.sh is the script)
    mkdir -p "$B"; cp $root/build/launch "$B/launch.sh"; cp $root/scripts/launch.zsh "$B/launch.zsh"; print 'boost' > "$B/libpoe2boost.dylib"
    [[ ${1:-} == script ]] && cp $root/scripts/launch.zsh "$B/launch.sh"
    [[ ${1:-} == old ]] || print 1 > "$B/peer"
}

print "installer"

# install_fresh
fresh fresh
out=$(app --install 2>&1); rc=$?
check "install_fresh: exit 0" 0 $rc
check "install_fresh: launch option" "\"$C/launch.sh\" %command%" "$(line)"
check "install_fresh: Steam Input on" 2 "$(input)"
check "install_fresh: peer file" 1 "$(cat "$C/peer" 2>/dev/null)"
check "install_fresh: files copied" "yes" "$([[ -x $C/launch.sh && -f $C/launch.zsh && -f $C/libpoe2controller.dylib && -d $C/steam_input ]] && print yes)"
check "install_fresh: launch.sh is the Apple Silicon launcher" "arm64" "$(lipo -archs $C/launch.sh 2>/dev/null)"
check "install_fresh: original line saved" '{"launch_options":null}' "$(cat "$C/launch-previous.json" 2>/dev/null)"
check "install_fresh: other games untouched" 1 "$(grep -c '"-novid"' $cfg)"

# install_migrates_012: a 0.1.2 install with a setting on the line and its old state file
fresh migrate '\"<C>/launch.sh\" POE2_CONTROLLER_RUMBLE=0 %command% -nologo' 2
original=$(config '-nologo' '')
mkdir -p "$C"; print 'old' > "$C/libpoe2controller.dylib"; print 'old' > "$C/launch.sh"; chmod +x "$C/launch.sh"
print -r -- '{"launch_options":"-nologo","steam_input":null}' > "$C/steam-previous.json"
out=$(app --install 2>&1); rc=$?
check "install_migrates_012: exit 0" 0 $rc
check "install_migrates_012: setting off the line" "\"$C/launch.sh\" %command% -nologo" "$(line)"
check "install_migrates_012: rumble off in settings.json" "rumble off" "$(app --settings | grep '^rumble')"
check "install_migrates_012: other settings on" "enabled on|panel_fix on|menu_icon on" "$(app --settings | grep -v '^rumble' | paste -sd'|' -)"
check "install_migrates_012: launch-previous.json from the old record" '{"launch_options":"-nologo"}' "$(cat "$C/launch-previous.json" 2>/dev/null)"
check "install_migrates_012: steam-previous.json keeps Steam Input only" '{"steam_input":null}' "$(cat "$C/steam-previous.json" 2>/dev/null)"
check "install_migrates_012: peer file" 1 "$(cat "$C/peer" 2>/dev/null)"
app --uninstall >/dev/null 2>&1
check "install_migrates_012: uninstall gives back the line from before 0.1.2" "$original" "$(cat $cfg)"

# uninstall_012_directly: a 0.1.2 install removed by 0.1.3 without installing first
fresh direct '\"<C>/launch.sh\" POE2_CONTROLLER_RUMBLE=0 %command% -nologo' 2
original=$(config '-nologo' 1)
mkdir -p "$C"; print 'old' > "$C/libpoe2controller.dylib"; print 'old' > "$C/launch.sh"; chmod +x "$C/launch.sh"
print -r -- '{"launch_options":"-nologo","steam_input":"1"}' > "$C/steam-previous.json"
app --uninstall >/dev/null 2>&1; rc=$?
check "uninstall_012_directly: original file back, folder gone" "0|$original|gone" "$rc|$(cat $cfg)|$([[ -e $C ]] || print gone)"

# install_steam_open: files and peer file now; Steam's settings wait for Steam to close (setting still on the line)
fresh open '\"<C>/launch.sh\" POE2_CONTROLLER_RUMBLE=0 %command%' 2
mkdir -p "$C"; print 'old' > "$C/libpoe2controller.dylib"; print 'old' > "$C/launch.sh"
before=$(cat $cfg)
POE2_TEST_STEAM_RUNNING=1 app --install >/dev/null 2>&1; rc=$?
check "install_steam_open: needs Steam closed (exit 2), Steam untouched" "2|$before" "$rc|$(cat $cfg)"
check "install_steam_open: files and peer file updated" "yes|1" "$(cmp -s $res/launch.sh "$C/launch.sh" && print yes)|$(cat "$C/peer" 2>/dev/null)"
check "install_steam_open: status says the settings are still on the line" "--  settings from 0.1.2 still on Steam's launch option: quit Steam and run --install to move them" "$(app --status | grep 'settings from 0.1.2')"
app --install >/dev/null 2>&1
check "install_steam_open: settings moved: no longer in status" "" "$(app --status | grep 'settings from 0.1.2')"
POE2_TEST_STEAM_RUNNING=1 app --install >/dev/null 2>&1; rc=$?
check "install_steam_open: once set up, reinstall with Steam open is done (exit 0)" 0 $rc
POE2_TEST_STEAM_RUNNING=1 app --uninstall >/dev/null 2>&1; rc=$?
check "install_steam_open: uninstall waits for Steam to close" "1|present" "$rc|$([[ -e $C ]] && print present)"

# set_and_read_settings
fresh settings
app --install >/dev/null 2>&1
check "set_and_read_settings: defaults" "enabled on|rumble on|panel_fix on|menu_icon on" "$(app --settings | paste -sd'|' -)"
app --set rumble=off >/dev/null; rc=$?
check "set_and_read_settings: --set exit 0" 0 $rc
check "set_and_read_settings: rumble off" "rumble off" "$(app --settings | grep '^rumble')"
check "set_and_read_settings: all four keys written" 4 "$(tr ',' '\n' < "$C/settings.json" | grep -cE '"(enabled|rumble|panel_fix|menu_icon)" ?: ?(true|false)')"
app --set rumble=on >/dev/null
check "set_and_read_settings: rumble on again" "rumble on" "$(app --settings | grep '^rumble')"
app --set bogus=off >/dev/null 2>&1; rc=$?
check "set_and_read_settings: unknown setting refused" 64 $rc
app --set rumble=maybe >/dev/null 2>&1; rc=$?
check "set_and_read_settings: bad value refused" 64 $rc

# uninstall_refused_while_game_runs
fresh running
app --install >/dev/null 2>&1
out=$(POE2_TEST_GAME_RUNNING=1 app --uninstall 2>&1); rc=$?
check "uninstall_refused_while_game_runs: message, nothing removed" "Quit Path of Exile 2 first.|1|present" "$out|$rc|$([[ -e $C ]] && print present)"

# uninstall_restores
fresh restore '%command% --nologo \"-x\"' 0
original=$(cat $cfg)
app --install >/dev/null 2>&1
check "uninstall_restores: installed" "\"$C/launch.sh\" %command% --nologo \"-x\"|2" "$(line)|$(input)"
out=$(app --uninstall 2>&1); rc=$?
check "uninstall_restores: exit 0" 0 $rc
check "uninstall_restores: original file back" "$original" "$(cat $cfg)"
check "uninstall_restores: folder gone" "gone" "$([[ -e $C ]] || print gone)"

# uninstall_hands_to_boost
fresh handover '-nologo'
app --install >/dev/null 2>&1
fakeBoost
out=$(app --uninstall 2>&1); rc=$?
check "uninstall_hands_to_boost: exit 0, message" "0|Uninstalled. The game's launch option is now PoE2 Mac Boost's; Steam Input is back to what it was." "$rc|$out"
check "uninstall_hands_to_boost: boost's launcher on the line" "\"$B/launch.sh\" %command% -nologo" "$(line)"
check "uninstall_hands_to_boost: controller folder gone" "gone" "$([[ -e $C ]] || print gone)"
check "uninstall_hands_to_boost: Steam Input restored" "(none)" "$(input)"
check "uninstall_hands_to_boost: boost keeps the original line" '{"launch_options":"-nologo"}' "$(cat "$B/launch-previous.json" 2>/dev/null)"

# install_next_to_boost: boost is host, the controller is added without touching the line
fresh nextto '\"<B>/launch.sh\" %command%'
fakeBoost
out=$(app --install 2>&1); rc=$?
check "install_next_to_boost: exit 0, line unchanged, Steam Input on" "0|\"$B/launch.sh\" %command%|2" "$rc|$(line)|$(input)"
check "install_next_to_boost: status" "ok  Steam launch option: PoE2 Mac Boost's (loads both)" "$(app --status | grep 'Steam launch option')"

# uninstall_next_to_boost: boost is host; the controller goes, the line stays
out=$(app --uninstall 2>&1); rc=$?
check "uninstall_next_to_boost: exit 0, message, line unchanged" "0|Uninstalled. PoE2 Mac Boost stays set up in Steam; Steam Input is back to what it was.|\"$B/launch.sh\" %command%" "$rc|$out|$(line)"

# install_next_to_boost_010: boost 0.1.0 is host with its script launcher (Steam runs it under Rosetta, which macOS 27
# doesn't install by default): the controller takes the line over, so the game starts natively
fresh oldhost '\"<B>/launch.sh\" %command% -nologo'
fakeBoost script
print '{"launch_options":"-nologo"}' > "$B/launch-previous.json"
check "install_next_to_boost_010: status before" "--  Steam launch option: not set" "$(app --status | grep 'Steam launch option')"
out=$(app --install 2>&1); rc=$?
check "install_next_to_boost_010: takes the line over, with the record" "0|\"$C/launch.sh\" %command% -nologo|{\"launch_options\":\"-nologo\"}|moved" \
    "$rc|$(line)|$(cat "$C/launch-previous.json" 2>/dev/null)|$([[ -e $B/launch-previous.json ]] && print left || print moved)"
check "install_next_to_boost_010: status after" "ok  Steam launch option" "$(app --status | grep 'Steam launch option')"
out=$(app --uninstall 2>&1); rc=$?
check "install_next_to_boost_010: uninstall hands the line back to boost" "0|\"$B/launch.sh\" %command% -nologo" "$rc|$(line)"

# uninstall_clears_missing_boost: boost was host, its folder deleted by hand; the last uninstall must not leave a
# launcher that doesn't exist (the game would no longer start from Steam)
fresh gonehost '\"<B>/launch.sh\" %command% -nologo'
fakeBoost
app --install >/dev/null 2>&1
rm -rf "$B"
check "uninstall_clears_missing_boost: status" "--  Steam launch option: points to a launcher that's gone (install again to repair)" "$(app --status | grep 'Steam launch option')"
out=$(app --uninstall 2>&1); rc=$?
check "uninstall_clears_missing_boost: exit 0, message" "0|Uninstalled. Steam's settings for the game are back to what they were." "$rc|$out"
check "uninstall_clears_missing_boost: no launcher left on the line, Steam Input back" "%command% -nologo|(none)" "$(line)|$(input)"

# install_refused_next_to_old_boost: a boost install without a peer file
fresh gate
fakeBoost old
before=$(cat $cfg)
out=$(app --install 2>&1); rc=$?
check "install_refused_next_to_old_boost: message" "Update PoE2 Mac Boost to 0.1.0 or later first, then install PoE2 Mac Controller.|1" "$(print -r -- $out | head -1)|$rc"
check "install_refused_next_to_old_boost: nothing changed" "$before|absent" "$(cat $cfg)|$([[ -e $C ]] && print present || print absent)"

# resources_override_needs_test_steam: without POE2_STEAM_DIR the app takes its own resources, not
# POE2_CONTROLLER_RESOURCES (still a temp home: Steam's folder there is the stand-in)
fresh override
steam2="$home/Library/Application Support/Steam"
mkdir -p ${steam2:h}; mv $steam $steam2
HOME=$home CFFIXED_USER_HOME=$home POE2_CONTROLLER_RESOURCES=$res $bin --install >/dev/null 2>&1
check "resources_override_needs_test_steam: stand-in library not used" "not used" "$(cmp -s $res/libpoe2controller.dylib "$C/libpoe2controller.dylib" || print 'not used')"

exit $fail
