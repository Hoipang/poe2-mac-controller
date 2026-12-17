"""x64 PE (MSVC): class name of a vtable via its complete object locator (vt[-1]). usage: pe_rtti.py <exe> <vtVA>..."""
import struct, sys
exe = sys.argv[1]; d = open(exe, "rb").read()
pe = struct.unpack_from("<I", d, 0x3C)[0]; nsec = struct.unpack_from("<H", d, pe+6)[0]; optsz = struct.unpack_from("<H", d, pe+20)[0]
base = struct.unpack_from("<Q", d, pe+24+24)[0]
secs = [struct.unpack_from("<IIII", d, pe+24+optsz+40*i+8) for i in range(nsec)]
def off(va):
    for vs, v, rs, ro in secs:
        if base+v <= va < base+v+rs: return ro + va - base - v
def name(vt):
    o = off(vt - 8)
    if o is None: return "?"
    col = struct.unpack_from("<Q", d, o)[0]; c = off(col)
    if c is None: return "(no COL)"
    sig, offs, cd, td_rva = struct.unpack_from("<IIII", d, c)
    t = off(base + td_rva)
    if t is None: return "(no TD)"
    return d[t+16:t+16+200].split(b"\0")[0].decode("ascii", "replace") + ("  (offset %d)" % offs if offs else "")
for a in sys.argv[2:]: print(a, name(int(a, 16)))
