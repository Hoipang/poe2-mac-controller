# poe2-mac-controller — native controller support for the Path of Exile 2 macOS client.
GAME_APP ?= $(HOME)/Library/Application Support/Steam/steamapps/common/Path of Exile 2/PathOfExileClient.app
GAME_EXE  := $(GAME_APP)/Contents/MacOS/Path of Exile 2
SDK      := $(shell xcrun --show-sdk-path)
GEN      := build/gen
ARCH     := -arch arm64 -mmacosx-version-min=13.0
VERSION  := 0.1.5
CFLAGS   := -O2 -g -Wall -Wextra -Werror $(ARCH) -I$(GEN) -Isrc -DVERSION='"$(VERSION)"'
MIGSRC   := $(GEN)/mach_excServer.c $(GEN)/mach_excUser.c
LIB_SRC  := src/main.m src/pads.m src/steam_input.c src/xdev.c src/bundles.c src/backend.c src/gates.c src/haptics.c src/options.c src/settings.m src/triggers.c src/stats.c src/panel.c src/hwbp.c src/diag.m
LIB_HDR  := src/sigs.h src/resolver.h src/hwbp.h src/pads.h src/backend.h src/gates.h src/haptics.h src/options.h src/triggers.h src/panel.h src/stats.h src/log.h src/bundles.h src/diag.h src/steam_input.h src/settings.h
FRAMEWORKS := -framework Foundation -framework AppKit -framework CoreGraphics

.PHONY: all app dmg test verify smoke launcher-test installer-test sigs clean install
all: app

$(MIGSRC) $(GEN)/mach_exc.h: | $(GEN)
	cd $(GEN) && mig -arch arm64 -server mach_excServer.c -user mach_excUser.c -header mach_exc.h \
	    -sheader mach_excServer.h "$(SDK)/usr/include/mach/mach_exc.defs"
build $(GEN) build/test:
	mkdir -p $@

# The library, loaded with DYLD_INSERT_LIBRARIES (Steam launch options): the game's files stay untouched.
build/libpoe2controller.dylib: $(LIB_SRC) $(LIB_HDR) $(MIGSRC)
	clang $(CFLAGS) -fobjc-arc -fvisibility=hidden -dynamiclib -install_name @rpath/libpoe2controller.dylib \
	    -o $@ $(LIB_SRC) $(MIGSRC) $(FRAMEWORKS)
	codesign -f -s - $@

build/verify: tools/verify.c src/resolver.h src/sigs.h | build
	clang -O2 -Wall -Wextra -Werror -o $@ tools/verify.c

# Regenerate signatures from the reference build (only when moving to a new game build; review the diff).
sigs:
	python3 -I tools/gen_sigs.py "$(GAME_EXE)" > src/sigs.h

verify: build/verify
	build/verify "$(GAME_EXE)"

# Tests run as hardened-runtime binaries, like the game.
build/test/libhwbp.dylib: src/hwbp.c src/hwbp.h $(MIGSRC) | build/test
	clang $(CFLAGS) -dynamiclib -install_name @rpath/libhwbp.dylib -o $@ src/hwbp.c $(MIGSRC)
	codesign -f -s - $@
build/test/test_hwbp: tests/test_hwbp.c build/test/libhwbp.dylib $(MIGSRC)
	clang $(CFLAGS) -O0 -o $@ tests/test_hwbp.c $(GEN)/mach_excServer.c -Lbuild/test -lhwbp -Wl,-rpath,@executable_path
	codesign -f -s - -o runtime --entitlements tests/game-entitlements.plist $@
build/test/test_haptics: tests/test_haptics.c src/haptics.c src/haptics.h build/test/libhwbp.dylib | build/test
	clang $(CFLAGS) -O1 -o $@ tests/test_haptics.c src/haptics.c src/stats.c -Lbuild/test -lhwbp -Wl,-rpath,@executable_path
	codesign -f -s - -o runtime --entitlements tests/game-entitlements.plist $@

build/test/test_panel: tests/test_panel.c src/panel.c src/panel.h build/test/libhwbp.dylib | build/test
	clang $(CFLAGS) -O1 -o $@ tests/test_panel.c src/panel.c -Lbuild/test -lhwbp -Wl,-rpath,@executable_path
	codesign -f -s - -o runtime --entitlements tests/game-entitlements.plist $@

build/test/test_backend: tests/test_backend.c src/backend.c src/backend.h src/patch.h | build/test
	clang $(CFLAGS) -o $@ tests/test_backend.c src/backend.c src/stats.c

build/test/test_options: tests/test_options.c src/options.c src/options.h | build/test
	clang $(CFLAGS) -o $@ tests/test_options.c src/options.c src/stats.c
	codesign -f -s - -o runtime --entitlements tests/game-entitlements.plist $@

build/test/test_triggers: tests/test_triggers.c src/triggers.c src/triggers.h | build/test
	clang $(CFLAGS) -o $@ tests/test_triggers.c src/triggers.c

build/test/test_steam_config: tests/test_steam_config.m app/SteamConfig.m app/SteamConfig.h app/SteamVDF.m app/SteamVDF.h | build/test
	clang $(ARCH) -O2 -Wall -Wextra -Werror -fobjc-arc -Iapp -o $@ tests/test_steam_config.m app/SteamConfig.m app/SteamVDF.m -framework AppKit

build/test/test_shared_launch: tests/test_shared_launch.m app/SharedLaunch.m app/SharedLaunch.h app/SteamVDF.m app/SteamVDF.h | build/test
	clang $(ARCH) -O2 -Wall -Wextra -Werror -fobjc-arc -Iapp -o $@ tests/test_shared_launch.m app/SharedLaunch.m app/SteamVDF.m -framework AppKit

build/test/test_game_data: tests/test_game_data.c src/xdev.c src/xdev.h src/bundles.c src/bundles.h | build/test
	clang $(CFLAGS) -o $@ tests/test_game_data.c src/xdev.c src/bundles.c

build/test/test_xdev: tests/test_xdev.c src/xdev.c src/xdev.h src/bundles.c src/bundles.h | build/test
	clang $(CFLAGS) -o $@ tests/test_xdev.c src/xdev.c src/bundles.c

build/test/test_steam_input: tests/test_steam_input.c src/steam_input.c src/steam_input.h | build/test
	clang $(CFLAGS) -o $@ tests/test_steam_input.c src/steam_input.c

# Steam Input action manifest and default layouts (generated, checked in).
steam_input/manifest.vdf: tools/gen_steam_input.py
	python3 -I tools/gen_steam_input.py steam_input

build/test/test_settings: tests/test_settings.m src/settings.m src/settings.h | build/test
	clang $(ARCH) -O2 -Wall -Wextra -Werror -fobjc-arc -Isrc -o $@ tests/test_settings.m src/settings.m -framework Foundation

build/test/test_gates: tests/test_gates.c src/gates.c src/gates.h src/log.h | build/test
	clang $(CFLAGS) -o $@ tests/test_gates.c src/gates.c
	codesign -f -s - -o runtime --entitlements tests/game-entitlements.plist $@

# Load-path smoke test: a hardened host with the game's bundle id must load the library, find no game code, log it
# and run normally; a host with another bundle id must be left alone.
build/test/host_%: tests/fake_host.c | build/test
	printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>%s</string></dict></plist>' $* > $@.plist
	clang $(ARCH) -o $@ tests/fake_host.c -Wl,-sectcreate,__TEXT,__info_plist,$@.plist
	codesign -f -s - -o runtime --entitlements tests/game-entitlements.plist $@

# The shared launcher script, run against a plain (non-hardened) host that prints its environment.
build/test/print_env: tests/print_env.c | build/test
	clang $(ARCH) -Wall -Wextra -Werror -o $@ tests/print_env.c
	codesign -f -s - $@
build/test/libdummy.dylib: | build/test
	printf 'int poe2_dummy;\n' > build/test/dummy.c
	clang $(ARCH) -dynamiclib -o $@ build/test/dummy.c
	codesign -f -s - $@
# launch.sh: Apple Silicon only, so Steam (which prefers Intel code) runs it natively (scripts/launch.c).
build/launch: scripts/launch.c | build
	clang $(ARCH) -O2 -Wall -Wextra -Werror -o $@ scripts/launch.c

build/test/steam_spawn: tests/steam_spawn.c | build/test
	clang $(ARCH) -Wall -Wextra -Werror -o $@ tests/steam_spawn.c

launcher-test: build/launch build/test/print_env build/test/libdummy.dylib build/test/steam_spawn scripts/launch.zsh tests/test_launcher.sh
	tests/test_launcher.sh

# The app's command line on a temp home and a stand-in Steam folder (never the real ones).
installer-test: build/app-bin build/launch scripts/launch.zsh tests/test_installer.sh
	tests/test_installer.sh

# A temp home for both HOME and CFFIXED_USER_HOME (what NSHomeDirectory follows, e.g. diag.m looking at Steam): never
# the real home or Steam folder.
smoke: build/libpoe2controller.dylib build/test/host_com.GGG.PathOfExile2 build/test/host_com.example.other
	@rm -rf build/test/home && mkdir -p build/test/home/Library/Logs
	@HOME=$(CURDIR)/build/test/home CFFIXED_USER_HOME=$(CURDIR)/build/test/home DYLD_INSERT_LIBRARIES=$(CURDIR)/build/libpoe2controller.dylib build/test/host_com.example.other >/dev/null
	@test ! -f build/test/home/Library/Logs/poe2-mac-controller.log && echo "  ok   other app: library inactive"
	@HOME=$(CURDIR)/build/test/home CFFIXED_USER_HOME=$(CURDIR)/build/test/home DYLD_INSERT_LIBRARIES=/usr/lib/libz.1.dylib:$(CURDIR)/build/libpoe2controller.dylib \
	    build/test/host_com.GGG.PathOfExile2 | grep -q "now: /usr/lib/libz.1.dylib$$" && echo "  ok   only its own DYLD_INSERT_LIBRARIES entry removed"
	@grep -q "not installing, the game runs unchanged" build/test/home/Library/Logs/poe2-mac-controller.log && echo "  ok   no game code: logs it, installs nothing, host runs"

test: build/test/test_backend build/test/test_hwbp build/test/test_panel build/test/test_gates build/test/test_haptics build/test/test_options build/test/test_triggers build/test/test_steam_input build/test/test_xdev build/test/test_game_data build/test/test_steam_config build/test/test_shared_launch build/test/test_settings steam_input/manifest.vdf verify smoke launcher-test installer-test
	build/test/test_steam_config
	build/test/test_shared_launch
	build/test/test_settings
	build/test/test_backend
	build/test/test_xdev
	build/test/test_game_data
	build/test/test_steam_input
	python3 -I tests/check_steam_input.py steam_input
	build/test/test_hwbp
	build/test/test_panel
	build/test/test_gates
	build/test/test_haptics
	build/test/test_options
	build/test/test_triggers

# The app (the download): the library, launcher, layouts and checker inside; it installs them and sets Steam up.
APP := build/PoE2 Mac Controller.app
APP_SRC := app/main.m app/Installer.m app/SteamConfig.m app/SteamVDF.m app/SharedLaunch.m app/AppSettings.m
build/app-bin: $(APP_SRC) app/Installer.h app/SteamConfig.h app/SteamVDF.h app/SharedLaunch.h app/AppSettings.h | build
	clang $(ARCH) -O2 -Wall -Wextra -Werror -fobjc-arc -o $@ $(APP_SRC) -framework AppKit
# The app icon, every size macOS uses, from the logo.
build/AppIcon.icns: assets/logo.png
	rm -rf build/AppIcon.iconset && mkdir -p build/AppIcon.iconset
	for s in 16 32 128 256 512; do \
	    sips -z $$s $$s assets/logo.png --out build/AppIcon.iconset/icon_$${s}x$${s}.png >/dev/null; \
	    sips -z $$((s*2)) $$((s*2)) assets/logo.png --out build/AppIcon.iconset/icon_$${s}x$${s}@2x.png >/dev/null; \
	done
	iconutil -c icns -o $@ build/AppIcon.iconset

app: build/libpoe2controller.dylib build/verify build/app-bin build/AppIcon.icns app/Info.plist build/launch scripts/launch.zsh steam_input/manifest.vdf
	rm -rf "$(APP)" && mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources"
	sed 's/VERSION/$(VERSION)/g' app/Info.plist > "$(APP)/Contents/Info.plist"
	cp build/app-bin "$(APP)/Contents/MacOS/PoE2 Mac Controller"
	cp build/libpoe2controller.dylib build/verify scripts/launch.zsh build/AppIcon.icns "$(APP)/Contents/Resources/"
	cp build/launch "$(APP)/Contents/Resources/launch.sh"
	cp -R steam_input "$(APP)/Contents/Resources/"
	strip -S "$(APP)/Contents/Resources/libpoe2controller.dylib"  # the shipped copy: no debug symbols (they carry this machine's paths)
	codesign -f -s - "$(APP)/Contents/Resources/verify" "$(APP)/Contents/Resources/libpoe2controller.dylib"
	codesign -f -s - "$(APP)"

# The download: a disk image with the app and a link to Applications.
dmg: app
	rm -rf build/dmg && mkdir -p build/dmg && cp -R "$(APP)" build/dmg/ && ln -s /Applications build/dmg/Applications
	hdiutil create -quiet -volname "PoE2 Mac Controller" -srcfolder build/dmg -ov -format UDZO build/PoE2-Mac-Controller-$(VERSION).dmg
	@echo "disk image: build/PoE2-Mac-Controller-$(VERSION).dmg"

# From source: install with the app's own installer (same as clicking Install).
install: app
	"$(APP)/Contents/MacOS/PoE2 Mac Controller" --install

clean:
	rm -rf build
