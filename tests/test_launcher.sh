#!/bin/zsh
# The shared launcher (launch.sh = build/launch from scripts/launch.c, running scripts/launch.zsh): which libraries it
# loads, which leading NAME=value arguments it drops, and that Steam's way of starting it runs natively (no Rosetta).
# Temp folders only. Needs build/launch, build/test/print_env (a non-hardened host), build/test/libdummy.dylib and
# build/test/steam_spawn.
set -u
root=${0:A:h:h}
host=$root/build/test/print_env dummy=$root/build/test/libdummy.dylib
tmp=${$(mktemp -d):A}; trap 'rm -rf "$tmp"' EXIT
fail=0
check() {  # name, expected, actual
    if [[ $2 == $3 ]]; then print "  ok   $1"; else print "  FAIL $1\n       want: $2\n       got:  $3"; fail=1; fi
}
setup() {  # name: a base folder with the launcher installed in both project folders
    base=$tmp/$1; mkdir -p $base
    for d in poe2-mac-controller poe2-mac-boost; do
        mkdir -p $base/$d; cp $root/build/launch $base/$d/launch.sh; cp $root/scripts/launch.zsh $base/$d/launch.zsh
    done
}
dib() { "$@" | sed -n 's/^DYLD_INSERT_LIBRARIES=//p'; }
C=poe2-mac-controller B=poe2-mac-boost

setup a; cp $dummy $base/$C/libpoe2controller.dylib
check "only controller installed" "$base/$C/libpoe2controller.dylib" "$(dib $base/$C/launch.sh $host)"

setup b; cp $dummy $base/$B/libpoe2boost.dylib
check "only boost installed" "$base/$B/libpoe2boost.dylib" "$(dib $base/$B/launch.sh $host)"

setup c; cp $dummy $base/$C/libpoe2controller.dylib; cp $dummy $base/$B/libpoe2boost.dylib
print 1 > $base/$C/peer; print 1 > $base/$B/peer
want="$base/$C/libpoe2controller.dylib:$base/$B/libpoe2boost.dylib"
check "both, run from controller" "$want" "$(dib $base/$C/launch.sh $host)"
check "both, run from boost" "$want" "$(dib $base/$B/launch.sh $host)"

setup d; cp $dummy $base/$C/libpoe2controller.dylib; cp $dummy $base/$B/libpoe2boost.dylib
check "peer without peer file is left out (from controller)" "$base/$C/libpoe2controller.dylib" "$(dib $base/$C/launch.sh $host)"
check "peer without peer file is left out (from boost)" "$base/$B/libpoe2boost.dylib" "$(dib $base/$B/launch.sh $host)"

check "leading NAME=value is not exported" "POE2_X=(unset)" "$($base/$B/launch.sh POE2_X=1 $host | grep '^POE2_X=')"
out=$($base/$B/launch.sh /nonexistent/game 2>&1); rc=$?
check "missing game: message and status 1" "poe2-mac: game not found: /nonexistent/game 1" "$out $rc"

setup "with space"; cp $dummy $base/$C/libpoe2controller.dylib; cp $dummy $base/$B/libpoe2boost.dylib
print 1 > $base/$C/peer; print 1 > $base/$B/peer
check "base folder with a space" "$base/$C/libpoe2controller.dylib:$base/$B/libpoe2boost.dylib" "$(dib "$base/$B/launch.sh" $host)"

check "extra arguments are passed on" "ARGS=-x|two words" "$("$base/$C/launch.sh" $host -x "two words" | grep '^ARGS=')"

setup e; cp $dummy $base/$C/libpoe2controller.dylib; print 1 > $base/$B/peer
check "peer file but no peer library: own only" "$base/$C/libpoe2controller.dylib" "$(dib $base/$C/launch.sh $host)"

setup f; cp $dummy $base/$B/libpoe2boost.dylib; print 1 > $base/$B/peer
check "own library missing, peer installed: peer only" "$base/$B/libpoe2boost.dylib" "$(dib $base/$C/launch.sh $host)"

setup g
out=$($base/$C/launch.sh $host 2>&1 >/dev/null)
check "no library: warns, still starts" "poe2-mac: no library found next to $base/$C/launch.zsh|DYLD_INSERT_LIBRARIES=(unset)" "$out|$($base/$C/launch.sh $host 2>/dev/null | grep '^DYLD')"

# Steam starts launch options preferring Intel code; launch.sh has none, so it and everything it starts run natively.
check "launch.sh is Apple Silicon only" "arm64" "$(lipo -archs $base/$C/launch.sh)"
print -l '#!/bin/zsh' 'print "TRANSLATED=$(sysctl -n sysctl.proc_translated)"' > $tmp/arch.sh; chmod +x $tmp/arch.sh
check "started the way Steam does: runs natively" "TRANSLATED=0" "$($root/build/test/steam_spawn $base/$C/launch.sh $tmp/arch.sh 2>/dev/null)"
mv $base/$C/launch.zsh $base/$C/launch.zsh.away
out=$($base/$C/launch.sh $host 2>&1); rc=$?
check "launch.zsh missing: says so, status 127" "127" "$rc"
exit $fail
