"""Repack Rufus 4.16's pinned FAT12 ESP for 4096-byte logical sectors.

Keep first cluster numbers, directory records (including long names) and
signed EFI files unchanged. Two 2 KiB clusters fit in each 4 KiB cluster.
This is a build tool for one known layout, never a reader for user media.
"""
import hashlib
import struct
import sys
from pathlib import Path

source = Path(sys.argv[1]).read_bytes()
if hashlib.sha256(source).hexdigest() != "72683fa1250eeea772d3399277b434d4e55ba8dd0dc926e52d817e701fc2eb9e":
    raise SystemExit("Unknown EFI disk layout. Check it before repacking.")

sector = 4096
out = bytearray(512 * sector)
out[:512] = source[:512]
struct.pack_into("<HB", out, 11, sector, 1)
struct.pack_into("<H", out, 19, 512)
struct.pack_into("<H", out, 22, 1)
# One reserved sector, two copies of FAT12 and 512 root directory entries.
out[3*sector:7*sector] = source[5*512:37*512]
fat = bytearray(sector)
fat[:3] = source[512:515]

def link(index):
    return int.from_bytes(source[512+index*3//2:514+index*3//2], "little") >> (4*(index%2)) & 0xfff

def put(index, value):
    pos = index*3//2
    bits = value << (4*(index%2))
    fat[pos] |= bits & 255
    fat[pos+1] |= bits >> 8

links = {i: link(i) for i in range(2, 504) if link(i)}
seen = set()
for first in sorted(set(links) - set(links.values())):
    chain = []
    i = first
    while i < 0xff8:
        if i in seen or i not in links:
            raise ValueError("Invalid FAT12 chain")
        chain.append(i)
        seen.add(i)
        i = links[i]
    for n in range(0, len(chain), 2):
        cluster = chain[n]
        put(cluster, chain[n+2] if n+2 < len(chain) else 0xfff)
        dst = (7+cluster-2)*sector
        for old in chain[n:n+2]:
            src = 37*512 + (old-2)*2048
            out[dst:dst+2048] = source[src:src+2048]
            dst += 2048

if seen != set(links):
    raise ValueError("Unreachable FAT12 clusters")
out[sector:3*sector] = fat * 2
Path(sys.argv[2]).write_bytes(out)
