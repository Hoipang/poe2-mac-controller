// Steam Launch Options entry point, shared by poe2-mac-controller and poe2-mac-boost (the same file in both).
// Installed as <folder>/launch.sh, so the launch option keeps the name every version knows: "<folder>/launch.sh" %command%.
// Steam starts launch-option commands with posix_spawn preferring Intel code (binpref x86_64, then arm64). A script
// there runs its shell (/bin/zsh, which has both) under Rosetta, and macOS 27 doesn't install Rosetta by default:
// Steam then says "Failed to start process for this game: OS Error 0". This program is built for Apple Silicon only,
// so it runs natively, and it runs launch.zsh beside it (the launcher itself) with /bin/zsh, natively too.
#include <mach-o/dyld.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char **argv) {
    char exe[4096], real[4096], script[4200];
    uint32_t size = sizeof exe;
    if (_NSGetExecutablePath(exe, &size) != 0 || !realpath(exe, real)) {
        fprintf(stderr, "poe2-mac: can't find where launch.sh is\n");
        return 127;
    }
    char *slash = strrchr(real, '/');
    snprintf(script, sizeof script, "%.*s/launch.zsh", slash ? (int)(slash - real) : 0, real);
    char **args = calloc((size_t)argc + 2, sizeof *args);
    if (!args) return 127;
    args[0] = "/bin/zsh";
    args[1] = script;
    for (int i = 1; i < argc; i++) args[i + 1] = argv[i];
    execv("/bin/zsh", args);
    fprintf(stderr, "poe2-mac: can't run %s: ", script);
    perror("/bin/zsh");
    return 127;
}
