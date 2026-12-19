#!/usr/bin/env python3
"""Writes the Steam Input action manifest and default layouts: steam_input/manifest.vdf and one layout per controller type.

One action set, "Gamepad", mirrors a standard gamepad; the library (src/steam_input.c) reads these actions by name. The
default layouts bind every control to the matching action (face buttons by Steam's name for them: on a Nintendo
controller Steam's default makes the button printed A "A", so prompts match the printed letters); the
player can change any of it in Steam (Path of Exile 2 > Properties > Controller), including Steam's Nintendo button
layout setting. Formats: Steamworks "Action Manifest" and "In-Game Actions" docs; the layout format follows Steam's own
basicui_gamepad.vdf (controller_mappings version 3: groups with inputs/activators, "gameactions" for analog groups,
presets named after the action set). On PlayStation controllers the touchpad press is Back, as in the game."""
import os
import sys

SET = "Gamepad"
# digital actions: name -> title
BUTTONS = [("a", "A"), ("b", "B"), ("x", "X"), ("y", "Y"), ("lb", "Left bumper"), ("rb", "Right bumper"),
           ("start", "Start / Menu"), ("back", "Back / View"), ("l3", "Left stick click"), ("r3", "Right stick click"),
           ("dpad_up", "D-pad up"), ("dpad_down", "D-pad down"), ("dpad_left", "D-pad left"), ("dpad_right", "D-pad right"),
           ("lt_click", "Left trigger (full pull)"), ("rt_click", "Right trigger (full pull)")]
STICKS = [("left_stick", "Left stick"), ("right_stick", "Right stick")]
TRIGGERS = [("left_trigger", "Left trigger"), ("right_trigger", "Right trigger")]
TYPES = ["controller_xbox360", "controller_xboxone", "controller_xboxelite", "controller_ps3", "controller_ps4",
         "controller_ps5", "controller_ps5_edge", "controller_switch_pro", "controller_switch2_pro",
         "controller_switch_joycon_pair", "controller_generic", "controller_neptune", "controller_steamcontroller_gordon"]
# PlayStation controllers with a touchpad. The game's Back button is the touchpad press on these (its button table
# names Back "Touch Pad Button" for PlayStation), so a press anywhere on the touchpad is Back. Steam reports the
# touchpad as two halves, left_trackpad and right_trackpad, as in its own PlayStation gamepad templates.
TOUCHPAD = {"controller_ps4", "controller_ps5", "controller_ps5_edge"}
TITLE = "PoE2 Mac gamepad"
DESCRIPTION = "Standard gamepad layout for the poe2-mac-controller library."


def q(s):
    return '"' + s.replace('\\', '\\\\').replace('"', '\\"') + '"'


class W:
    def __init__(self):
        self.lines, self.depth = [], 0

    def kv(self, k, v):
        self.lines.append("\t" * self.depth + q(k) + "\t\t" + q(v))

    def open(self, k):
        self.lines.append("\t" * self.depth + q(k))
        self.lines.append("\t" * self.depth + "{")
        self.depth += 1

    def close(self):
        self.depth -= 1
        self.lines.append("\t" * self.depth + "}")

    def text(self):
        assert self.depth == 0
        return "\n".join(self.lines) + "\n"


def actions(w):
    w.open("actions")
    w.open(SET)
    w.kv("title", "#Set_Gamepad")
    w.kv("legacy_set", "0")
    w.open("StickPadGyro")
    for name, _ in STICKS:
        w.open(name)
        w.kv("title", "#Action_" + name)
        w.kv("input_mode", "joystick_move")
        w.close()
    w.close()
    w.open("AnalogTrigger")
    for name, _ in TRIGGERS:
        w.kv(name, "#Action_" + name)
    w.close()
    w.open("Button")
    for name, _ in BUTTONS:
        w.kv(name, "#Action_" + name)
    w.close()
    w.close()
    w.close()


def localization(w):
    w.open("localization")
    w.open("english")
    w.kv("Title", TITLE)
    w.kv("Description", DESCRIPTION)
    w.kv("Set_Gamepad", "Gamepad")
    for name, title in BUTTONS + STICKS + TRIGGERS:
        w.kv("Action_" + name, title)
    w.close()
    w.close()


def press(w, source, action):
    title = dict(BUTTONS)[action]
    w.open(source)
    w.open("activators")
    w.open("Full_Press")
    w.open("bindings")
    w.kv("binding", "game_action %s %s, %s" % (SET, action, title))
    w.close()
    w.close()
    w.close()
    w.close()


def group(w, gid, mode, inputs, gameaction=None):
    w.open("group")
    w.kv("id", str(gid))
    w.kv("mode", mode)
    w.open("inputs")
    for source, action in inputs:
        press(w, source, action)
    w.close()
    if gameaction:
        w.open("gameactions")
        w.kv(SET, gameaction)
        w.close()
    w.close()


def layout(ctype):
    w = W()
    w.open("controller_mappings")
    w.kv("version", "3")
    w.kv("revision", "2")  # raise when a default layout changes, so Steam replaces its cached copy
    w.kv("title", "#Title")
    w.kv("description", "#Description")
    w.kv("controller_type", ctype)
    actions(w)
    localization(w)
    group(w, 0, "four_buttons", [("button_a", "a"), ("button_b", "b"), ("button_x", "x"), ("button_y", "y")])
    group(w, 1, "dpad", [("dpad_north", "dpad_up"), ("dpad_south", "dpad_down"), ("dpad_west", "dpad_left"),
                         ("dpad_east", "dpad_right")])
    group(w, 2, "joystick_move", [("click", "l3")], "left_stick")
    group(w, 3, "joystick_move", [("click", "r3")], "right_stick")
    group(w, 4, "trigger", [("click", "lt_click")], "left_trigger")
    group(w, 5, "trigger", [("click", "rt_click")], "right_trigger")
    group(w, 6, "switches", [("button_escape", "start"), ("button_menu", "back"), ("left_bumper", "lb"),
                             ("right_bumper", "rb")])
    sources = ["button_diamond", "dpad", "joystick", "right_joystick", "left_trigger", "right_trigger", "switch"]
    if ctype in TOUCHPAD:
        group(w, 7, "single_button", [("click", "back")])
        group(w, 8, "single_button", [("click", "back")])
        sources += ["left_trackpad", "right_trackpad"]
    w.open("preset")
    w.kv("id", "0")
    w.kv("name", SET)
    w.open("group_source_bindings")
    for gid, source in enumerate(sources):
        w.kv(str(gid), source + " active")
    w.close()
    w.close()
    w.close()
    return w.text()


def manifest():
    w = W()
    w.open("Action Manifest")
    w.open("configurations")
    for t in TYPES:
        w.open(t)
        w.open("0")
        w.kv("path", "layout_%s.vdf" % t.removeprefix("controller_"))
        w.close()
        w.close()
    w.close()
    actions(w)
    localization(w)
    w.close()
    return w.text()


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), "..", "steam_input")
    os.makedirs(out, exist_ok=True)
    files = {"manifest.vdf": manifest()}
    for t in TYPES:
        files["layout_%s.vdf" % t.removeprefix("controller_")] = layout(t)
    for name, text in files.items():
        with open(os.path.join(out, name), "w") as f:
            f.write(text)
    print("wrote %d files to %s" % (len(files), os.path.normpath(out)))


if __name__ == "__main__":
    main()
