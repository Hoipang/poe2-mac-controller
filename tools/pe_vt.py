"""x64 PE: function containing an address (.pdata), and vtables (.rdata pointer runs) that contain functions from
given address ranges. usage: pe_vt.py <exe> <lo-hi>...  (hex VAs)"""
import struct, sys, bisect
exe = sys.argv[1]; d = open(exe, "rb").read()
pe = struct.unpack_from("<I", d, 0x3C)[0]; nsec = struct.unpack_from("<H", d, pe+6)[0]; optsz = struct.unpack_from("<H", d, pe+20)[0]
base = struct.unpack_from("<Q", d, pe+24+24)[0]
secs = {}
for i in range(nsec):
    o = pe+24+optsz+40*i; name = d[o:o+8].rstrip(b"\0").decode(); vs, va, rs, ro = struct.unpack_from("<IIII", d, o+8)
    secs[name] = (base+va, vs, ro, rs)
pv, _, po, ps = secs[".pdata"]
starts = sorted(base + struct.unpack_from("<I", d, po + 12*k)[0] for k in range(ps // 12) if struct.unpack_from("<I", d, po+12*k)[0])
ends = {}
for k in range(ps // 12):
    b, e, u = struct.unpack_from("<III", d, po+12*k)
    if b: ends[base+b] = base+e
fset = set(starts)
ranges = [tuple(int(x, 16) for x in a.split("-")) for a in sys.argv[2:]]
rv, rsz, ro, rs = secs[".rdata"]
Q = struct.unpack_from("<%dQ" % (rs // 8), d, ro)
def inr(v): return any(lo <= v < hi for lo, hi in ranges)
k = 0
while k < len(Q):
    if Q[k] in fset:
        j = k
        while j < len(Q) and Q[j] in fset: j += 1
        run = Q[k:j]
        hits = [i for i, v in enumerate(run) if inr(v)]
        if hits and len(run) >= 4:
            print("vtable %#x: %d slots, ours at %s" % (rv + 8*k, len(run), hits))
            for i, v in enumerate(run): print("   [%2d] %#x%s (%d bytes)" % (i, v, " *" if inr(v) else "", ends.get(v, v) - v))
        k = j
    else: k += 1
