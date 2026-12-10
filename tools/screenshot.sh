#!/usr/bin/env bash
# Boot the OS image in QEMU without a window, wait a moment, and save a
# screenshot of the screen as a PNG. Handy to check that a change works.
#
#   tools/screenshot.sh build/os.img build/screen.png [seconds]
set -euo pipefail
IMG=${1:-build/os.img}
OUT=${2:-build/screen.png}
WAIT=${3:-2}
PPM=$(mktemp --suffix=.ppm)
{
  sleep "$WAIT"
  echo "screendump $PPM"
  sleep 0.5
  echo "quit"
} | qemu-system-i386 -drive format=raw,file="$IMG" -display none -monitor stdio >/dev/null
python3 - "$PPM" "$OUT" <<'PY'
import sys, zlib, struct
src, dst = sys.argv[1], sys.argv[2]
data = open(src, 'rb').read()
# Parse the PPM header: "P6\n<w> <h>\n<max>\n"
parts, i = [], 0
while len(parts) < 4:
    while data[i:i+1].isspace(): i += 1
    j = i
    while not data[j:j+1].isspace(): j += 1
    parts.append(data[i:j]); i = j
i += 1
w, h = int(parts[1]), int(parts[2])
pix = data[i:]
raw = b''.join(b'\x00' + pix[y*w*3:(y+1)*w*3] for y in range(h))
def chunk(t, d): return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d))
png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) \
    + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b'')
open(dst, 'wb').write(png)
PY
rm -f "$PPM"
echo "Saved $OUT"
