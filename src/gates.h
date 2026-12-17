// The two Mac-only gates in the game's input-mode code, reopened with hardware breakpoints (see hwbp.h).
//
//  SUPPORT  bool is_supported(uint8 mode): the Mac build accepts {1 mouse, 4 WASD}; the gate adds 2 (controller).
//           Breakpoint at the function entry: x0 = (mode in {1, 2, 4}), return to lr.
//  PARSER   uint8 parse(GENERAL/user_input_mode): the Mac build compares the setting with "gamepad" and discards the
//           result, so "gamepad" reads as 1 (mouse). Breakpoint on the instruction right after that compare
//           (ldrb w9, [sp, #0x1f]); the setting string, a libc++ std::wstring, is at sp+8. For "gamepad": w19 = 2 and
//           jump to the function's common return path (which frees the string and returns w19). Otherwise the
//           instruction is emulated and execution continues.
#pragma once
#include <mach/mach.h>
#include <stdbool.h>
#include <stdint.h>

void gates_init(uint64_t parser_ret);  // slid address of the parser's return path
bool gate_support(arm_thread_state64_t *s);
bool gate_parser(arm_thread_state64_t *s);
