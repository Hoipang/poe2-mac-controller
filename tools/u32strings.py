"""Extract UTF-32LE (wchar_t on macOS) strings from a binary: prints file offset + text."""
import re, sys
d = open(sys.argv[1], 'rb').read()
for m in re.finditer(rb'(?:[\x20-\x7e]\x00\x00\x00){4,}', d):
    print(hex(m.start()), m.group().decode('utf-32-le'))
