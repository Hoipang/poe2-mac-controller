// Test helper: starts a command the way Steam starts launch options (posix_spawn preferring Intel code, then Apple
// Silicon; see steamclient.dylib), waits for it, and exits with its status.
#include <mach/machine.h>
#include <spawn.h>
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>
extern char **environ;
int main(int argc, char **argv) {
    if (argc < 2) return 2;
    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    cpu_type_t pref[2] = {CPU_TYPE_X86_64, CPU_TYPE_ARM64};
    size_t set = 0;
    posix_spawnattr_setbinpref_np(&attr, 2, pref, &set);
    pid_t pid;
    int r = posix_spawn(&pid, argv[1], NULL, &attr, argv + 1, environ);
    if (r) { printf("SPAWN=%s\n", strerror(r)); return 1; }
    int st = 0;
    waitpid(pid, &st, 0);
    return WIFEXITED(st) ? WEXITSTATUS(st) : 1;
}
