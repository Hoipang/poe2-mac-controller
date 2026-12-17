// Logging to ~/Library/Logs/poe2-mac-controller.log. Never call from a breakpoint handler: the thread it stopped may hold
// the malloc or stdio lock.
#pragma once
void pg_log(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
