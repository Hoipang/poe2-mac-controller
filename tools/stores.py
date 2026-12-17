"""Find 64-bit STR/LDR (unsigned immediate) at a given offset. usage: stores.py <macho> <str|ldr> <offset>"""
import struct, subprocess, sys
exe, kind, off = sys.argv[1], sys.argv[2], int(sys.argv[3], 16)
out = subprocess.run(["otool", "-l", exe], capture_output=True, text=True).stdout.split("\n")
for i, l in enumerate(out):
    if l.strip() == "sectname __text":
        addr = int(out[i+2].split()[1], 16); size = int(out[i+3].split()[1], 16); fo = int(out[i+4].split()[1]); break
W = struct.unpack("<%dI" % (size // 4), open(exe, "rb").read()[fo:fo+size])
base = 0xF9000000 if kind == "str" else 0xF9400000
want = base | ((off // 8) << 10)
for i, w in enumerate(W):
    if (w & 0xFFFFFC00) == want: print(hex(addr + 4*i), "x%d, [x%d, %#x]" % (w & 31, (w >> 5) & 31, off))
