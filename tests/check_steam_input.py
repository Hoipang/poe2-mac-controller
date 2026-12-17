#!/usr/bin/env python3
"""Checks the generated Steam Input files: they parse as KeyValues, every binding names a declared action, every
action the library reads is declared and bound, and every controller type has its layout file."""
import os
import re
import sys

d = sys.argv[1]
fails = 0


def check(ok, msg):
    global fails
    print(("  ok   " if ok else "  FAIL ") + msg)
    fails += not ok


def parse(text):  # minimal KeyValues: returns nested list of (key, value-or-list)
    toks = re.findall(r'"((?:[^"\\]|\\.)*)"|([{}])', text)
    pos = 0

    def block():
        nonlocal pos
        out = []
        while pos < len(toks):
            s, br = toks[pos]
            if br == "}":
                pos += 1
                return out
            pos += 1
            ns, nbr = toks[pos]
            if nbr == "{":
                pos += 1
                out.append((s, block()))
            else:
                pos += 1
                out.append((s, ns))
        return out
    return block()


def find(kv, key):
    return [v for k, v in kv if k == key]


src = open(os.path.join(os.path.dirname(__file__), "..", "src", "steam_input.c")).read()
read_buttons = set(re.findall(r'\{"(\w+)", [01], 0x', src))
read_analogs = set(re.findall(r'"(left_stick|right_stick|left_trigger|right_trigger)"', src))
print("steam input files")
text = open(os.path.join(d, "manifest.vdf")).read()
check(text.count("{") == text.count("}"), "manifest braces balance")
m = parse(text)
root = find(m, "Action Manifest")[0]
sets = dict(find(root, "actions")[0])
gp = sets.get("Gamepad")
check(gp is not None, "action set Gamepad declared")
buttons = {k for k, _ in find(gp, "Button")[0]}
analogs = {k for k, _ in find(gp, "StickPadGyro")[0]} | {k for k, _ in find(gp, "AnalogTrigger")[0]}
check(read_buttons <= buttons, "every button the library reads is declared (%d)" % len(read_buttons))
check(read_analogs <= analogs, "every analog action the library reads is declared (%d)" % len(read_analogs))
configs = find(root, "configurations")[0]
for ctype, entries in configs:
    path = find(entries, "0")[0]
    fname = find(path, "path")[0]
    full = os.path.join(d, fname)
    if not os.path.exists(full):
        check(False, "%s: %s exists" % (ctype, fname))
        continue
    lt = open(full).read()
    lay = find(parse(lt), "controller_mappings")[0]
    bound = set(re.findall(r'game_action Gamepad (\w+),', lt))
    ga = set(re.findall(r'"Gamepad"\t\t"(\w+)"', lt))
    ok = (lt.count("{") == lt.count("}") and find(lay, "controller_type") == [ctype] and bound <= buttons
          and bound == buttons and ga == analogs and find(find(lay, "preset")[0], "name") == ["Gamepad"])
    check(ok, "%s: layout parses, binds all %d buttons and %d analog actions" % (ctype, len(bound), len(ga)))
print(("%d FAILED" % fails) if fails else "all passed")
sys.exit(fails != 0)
