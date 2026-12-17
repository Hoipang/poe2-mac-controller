"""x64 PE: find RIP-relative references (lea/mov/call/jmp disp32) to given strings or addresses.
usage: pe_xref.py <exe> <"text" | 0xVA>...   (text is searched as ASCII and UTF-16LE, NUL-terminated)"""
import struct, sys, re
exe = sys.argv[1]; d = open(exe, "rb").read()
pe = struct.unpack_from("<I", d, 0x3C)[0]
nsec = struct.unpack_from("<H", d, pe + 6)[0]; optsz = struct.unpack_from("<H", d, pe + 20)[0]
base = struct.unpack_from("<Q", d, pe + 24 + 24)[0]
secs = []
for i in range(nsec):
    o = pe + 24 + optsz + 40 * i
    name = d[o:o+8].rstrip(b"\0").decode(); vs, va, rs, ro = struct.unpack_from("<IIII", d, o + 8)
    secs.append((name, base + va, vs, ro, rs))
def off2va(off):
    for n, va, vs, ro, rs in secs:
        if ro <= off < ro + rs: return va + off - ro
def va2off(v):
    for n, va, vs, ro, rs in secs:
        if va <= v < va + rs: return ro + v - va
text = next(s for s in secs if s[0] == ".text")
targets = {}
for a in sys.argv[2:]:
    if a.startswith("0x"): targets[int(a, 16)] = a; continue
    for enc in (a.encode() + b"\0", a.encode("utf-16-le") + b"\0\0"):
        for m in re.finditer(re.escape(enc), d): targets[off2va(m.start())] = repr(a)[:50] + ("/16" if len(enc) > len(a) + 1 else "")
t0, tsz = text[3], text[4]; tva = text[1]
code = d[t0:t0 + tsz]
for i in range(len(code) - 6):
    disp = struct.unpack_from("<i", code, i)[0]
    tgt = tva + i + 4 + disp            # disp32 as the last 4 bytes of the instruction
    if tgt in targets:
        b = code[i-3:i]                 # opcode bytes before disp (lea/mov r64 = REX 8D/8B modrm)
        if (b[1] in (0x8D, 0x8B) and (b[2] & 0xC7) == 0x05) or code[i-1] in (0xE8, 0xE9):
            print("%s  %#x" % (targets[tgt], tva + i - 3))
