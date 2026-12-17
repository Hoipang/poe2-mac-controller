"""Find ARM64 ADRP+ADD code references to given virtual addresses in __TEXT,__text.
usage: xref.py <macho> <addr> [addr...]   (addresses hex, VM addresses)"""
import sys, array, subprocess, re
path = sys.argv[1]; targets = {int(t, 16) for t in sys.argv[2:]}
out = subprocess.run(['otool', '-l', path], capture_output=True, text=True).stdout
m = re.search(r'sectname __text\s+segname __TEXT\s+addr (\S+)\s+size (\S+)\s+offset (\d+)', out)
TEXT_ADDR, TEXT_SIZE, TEXT_OFF = int(m[1], 16), int(m[2], 16), int(m[3])
d = open(path, 'rb').read()
w = array.array('I', d[TEXT_OFF:TEXT_OFF + TEXT_SIZE])
pages = {t & ~0xfff for t in targets}
for i, ins in enumerate(w):
    if (ins & 0x9f000000) != 0x90000000: continue          # ADRP
    rd = ins & 0x1f
    imm = ((((ins >> 5) & 0x7ffff) << 2) | ((ins >> 29) & 3)) << 12
    if imm & (1 << 32): imm -= (1 << 33)
    pc = TEXT_ADDR + i * 4
    page = ((pc & ~0xfff) + imm) & 0xffffffffffffffff
    if page not in pages: continue
    for j in range(i + 1, min(i + 8, len(w))):
        ins2 = w[j]
        if (ins2 & 0xffc00000) == 0x91000000 and ((ins2 >> 5) & 0x1f) == rd:  # ADD imm
            a = page + ((ins2 >> 10) & 0xfff)
            if a in targets: print(hex(a), hex(pc))
            break
