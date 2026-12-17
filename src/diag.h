// Diagnostics written to the log at startup, to help with reports of a controller that does nothing: macOS and game
// versions, whether Steam started the game, and Steam's settings for the game (Steam Input override, launch option,
// controller layouts chosen in Steam). Reads files only; writes nothing. No account names or ids are logged.
#pragma once

void diag_start(void);
