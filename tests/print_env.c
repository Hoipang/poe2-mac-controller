// Test host for the launcher: prints what the launcher passed on.
#include <stdio.h>
#include <stdlib.h>
static const char *v(const char *n) { const char *s = getenv(n); return s ? s : "(unset)"; }
int main(void) {
    printf("DYLD_INSERT_LIBRARIES=%s\nPOE2_X=%s\n", v("DYLD_INSERT_LIBRARIES"), v("POE2_X"));
    return 0;
}
