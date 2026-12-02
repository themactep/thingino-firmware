#!/bin/sh
# Wrap a buildroot CPIO initramfs into the ZRT rootfs container:
#   [u32 comp_size LE][u32 0x27051956 LE][jz_lzma stream]
#   pack_zrt_cpio.sh <rootfs.cpio> <out.jzlzma> [lzma-tool]
set -eu
CPIO=$1
OUT=$2
LZMA=${3:-${INGENIC_LZMA_TOOL:?set INGENIC_LZMA_TOOL}}
LZMA_LEVEL=${ZRT_LZMA_LEVEL:-1}
W=$(mktemp -d)
cp "$CPIO" "$W/rootfs.cpio"
(cd "$W" && "$LZMA" -z -k -f -"$LZMA_LEVEL" rootfs.cpio)
python3 - "$W/jz_lzma_out.bin" "$OUT" <<'PY'
import struct, sys
jz=open(sys.argv[1],'rb').read()
open(sys.argv[2],'wb').write(struct.pack('<I',len(jz))+struct.pack('<I',0x27051956)+jz)
print(f"container {8+len(jz)} bytes (payload {len(jz)})")
PY
rm -rf "$W"
