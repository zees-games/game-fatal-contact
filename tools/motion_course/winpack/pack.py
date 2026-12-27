"""The imported copy of the game (argv[1]) as one file (argv[2]) that launch.gd reads front to back.
A record per file: u32 path length, path, u32 size, u32 packed size, zlib data. (ZIPReader looks every name up from
the start, which took over three minutes for this many files.) The source of an imported asset is left out, as an
export leaves it: the .import file and .godot/imported are what gets loaded."""
import os
import re
import struct
import sys
import zlib

app, dest = sys.argv[1], sys.argv[2]


def imported(path):
    """True when [path] has an import whose every product is in the copy."""
    if not os.path.isfile(path + ".import"):
        return False
    with open(path + ".import", encoding="utf-8") as file:
        found = re.search(r"^dest_files=\[(.*)\]$", file.read(), flags=re.M)
    products = re.findall(r'"res://([^"]+)"', found.group(1)) if found else []
    return bool(products) and all(os.path.isfile(os.path.join(app, p)) for p in products)


count = size = longest = left = 0
with open(dest, "wb") as out:
    for base, dirs, files in os.walk(app):
        dirs.sort()
        for name in sorted(files):
            path = os.path.join(base, name)
            if os.path.islink(path):
                sys.exit(f"pack: a link in the package: {path}")
            if imported(path):
                left += os.path.getsize(path)
                continue
            rel = os.path.relpath(path, app)
            with open(path, "rb") as file:
                data = file.read()
            packed = zlib.compress(data, 1)
            key = rel.encode()
            out.write(struct.pack("<I", len(key)) + key + struct.pack("<II", len(data), len(packed)) + packed)
            count += 1
            size += len(data)
            longest = max(longest, len(rel))
print(f"pack: {count} files, {size >> 20} MB unpacked ({left >> 20} MB of import sources left out), "
      f"{os.path.basename(dest)} {os.path.getsize(dest) >> 20} MB, longest path {longest}")
