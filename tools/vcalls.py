"""Find virtual calls through the input system's controller manager (object at +0x108): ldr xA,[xB,#0x108] followed
within a few instructions by ldr xV,[xA] ; ldr xF,[xV,#off] ; blr/br xF. usage: vcalls.py <macho>"""
import struct, subprocess, sys, collections
exe = sys.argv[1]
out = subprocess.run(["otool", "-l", exe], capture_output=True, text=True).stdout.split("\n")
for i, l in enumerate(out):
    if l.strip() == "sectname __text":
        addr = int(out[i+2].split()[1], 16); size = int(out[i+3].split()[1], 16); off = int(out[i+4].split()[1])
        break
data = open(exe, "rb").read()[off:off+size]
W = struct.unpack("<%dI" % (size // 4), data)
def ldr(w):  # LDR Xt, [Xn, #imm] (unsigned offset, 64-bit)
    return (w & 0xFFC00000) == 0xF9400000 and ((w >> 10) & 0xFFF) * 8, (w >> 5) & 31, w & 31
hits = collections.defaultdict(list)
for i, w in enumerate(W):
    o, n, t = ldr(w)
    if o is not False and o == 0x108:
        obj = t; vt = None
        for j in range(i+1, min(i+10, len(W))):
            o2, n2, t2 = ldr(W[j])
            if o2 is not False and o2 == 0 and n2 == obj: vt = t2; continue
            if o2 is not False and vt is not None and n2 == vt:
                fn = t2
                for k in range(j+1, min(j+6, len(W))):
                    if (W[k] & 0xFFFFFC1F) in (0xD63F0000, 0xD61F0000) and (W[k] >> 5) & 31 == fn:
                        hits[o2].append(addr + 4*i); break
                break
for o in sorted(hits): print("slot %2d (+%#x): %s" % (o // 8, o, " ".join(hex(a) for a in hits[o][:12])))
