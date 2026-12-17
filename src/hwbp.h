// Hardware breakpoints as function hooks, for a hardened-runtime process whose code pages cannot be written.
//
// Each hook is an instruction address and a handler. The CPU's breakpoint registers (BVR/BCR) raise EXC_BREAKPOINT
// when any thread reaches the address; a Mach exception server thread receives it, the handler edits the thread's
// registers (for example: set x0 and return to lr), and the thread resumes. Game code is never modified.
#pragma once
#include <mach/mach.h>
#include <stdbool.h>
#include <stdint.h>

// Returns true if it handled the exception (the edited state is applied). A handler must move pc away from its
// breakpoint (return to lr, jump, or emulate the instruction and advance), or the thread will hit it again.
// Runs on the exception server thread while the faulting thread is suspended: no locks the game may hold.
typedef bool (*hwbp_handler)(arm_thread_state64_t *state);

#define HWBP_MAX 5  // Apple Silicon cores have 6 breakpoint register pairs; keep one for others

typedef void (*hwbp_log_fn)(const char *fmt, ...);

// Installs the breakpoints (slid addresses) on all current and future threads. False if anything failed (then
// nothing is left installed).
bool hwbp_install(const uint64_t *addr, const hwbp_handler *fn, int n, hwbp_log_fn log);
// Applies the breakpoints again to every thread (catches threads created while installing). Cheap; safe to repeat.
void hwbp_reapply(void);
// Turns one installed breakpoint off or on, on every thread.
void hwbp_enable(int i, bool on);
// Number of hits per breakpoint since install.
uint64_t hwbp_hits(int i);
