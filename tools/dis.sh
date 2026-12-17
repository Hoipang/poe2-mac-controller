#!/bin/sh
# dis.sh <addr> <bytes>  - plain disassembly of the PoE2 binary
B="$HOME/Library/Application Support/Steam/steamapps/common/Path of Exile 2/PathOfExileClient.app/Contents/MacOS/Path of Exile 2"
r2 -q -e scr.color=0 -e asm.bytes=false -e asm.lines=false -e asm.comments=true -e bin.relocs.apply=true -c "s $1; pD $2" "$B" 2>/dev/null | sed -E 's/reloc\.std::__1::basic_string[^ ]*/reloc.std::.../'
