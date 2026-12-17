// A hardened-runtime host with the game's bundle id and entitlements, for smoke-testing the library's load path
// outside the game: it must find no targets, log that, and leave the host running normally.
#include <stdio.h>
#include <stdlib.h>
int main(void) {
    const char *v = getenv("DYLD_INSERT_LIBRARIES");
    printf("host: main reached; DYLD_INSERT_LIBRARIES now: %s\n", v ? v : "(unset)");
    return 0;
}
