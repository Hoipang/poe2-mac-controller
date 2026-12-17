"""Find BL/B instructions targeting given addresses in __TEXT,__text. usage: calls.py <macho> <addr>..."""
import sys, array, subprocess, re
path = sys.argv[1]; targets = {int(t, 16) for t in sys.argv[2:]}
out = subprocess.run(['otool', '-l', path], capture_output=True, text=True).stdout
m = re.search(r'sectname __text\s+segname __TEXT\s+addr (\S+)\s+size (\S+)\s+offset (\d+)', out)
A, S, O = int(m[1], 16), int(m[2], 16), int(m[3])
w = array.array('I', open(path, 'rb').read()[O:O + S])
for i, ins in enumerate(w):
    if (ins & 0x7c000000) != 0x14000000: continue
    imm = ins & 0x3ffffff
    if imm & 0x2000000: imm -= 0x4000000
    pc = A + 4 * i; t = pc + imm * 4
    if t in targets: print(hex(t), 'BL' if ins >> 31 else 'B ', hex(pc))
