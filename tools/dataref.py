"""Find data cells (chained-fixup rebases, DYLD_CHAINED_PTR_64_OFFSET) that point at given addresses.
usage: dataref.py <macho> <addr>..."""
import struct, subprocess, sys
exe = sys.argv[1]; want = {int(a, 16) - 0x100000000: a for a in sys.argv[2:]}
out = subprocess.run(["otool", "-l", exe], capture_output=True, text=True).stdout.split("\n")
segs = []
for i, l in enumerate(out):
    if l.strip().startswith("segname __DATA") and "cmd LC_SEGMENT_64" in out[i-2]:
        g = lambda k: int(out[i+k].split()[1], 16 if out[i+k].split()[1].startswith("0x") else 10)
        segs.append((out[i].split()[1], g(1), g(2), g(3), g(4)))  # name, vmaddr, vmsize, fileoff, filesize
data = open(exe, "rb").read()
for name, vm, vs, fo, fs in segs:
    buf = data[fo:fo+fs]
    for o in range(0, len(buf) - 7, 8):
        v = struct.unpack_from("<Q", buf, o)[0]
        if v >> 63: continue  # bind
        t = v & 0xFFFFFFFFF
        if t in want: print(want[t], "<-", name, hex(vm + o))
