#!/usr/bin/env python3
"""Pages of tools/render_vm_sheet.sh's frames: one row per variant (hip, ADS, mid-reload), labelled.
Usage: vm_sheet_pages.py <frames_dir> <out_dir> [--rows 4]"""

import argparse
import collections
import pathlib

from PIL import Image, ImageDraw

CELL = (800, 450)
KINDS = ("hip", "ads", "reload")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("frames", type=pathlib.Path)
    ap.add_argument("out", type=pathlib.Path)
    ap.add_argument("--rows", type=int, default=4)
    args = ap.parse_args()
    weapons = collections.defaultdict(set)
    for f in args.frames.glob("*__*__*.png"):
        weapon, variant, _ = f.stem.split("__")
        weapons[weapon].add(variant)
    args.out.mkdir(parents=True, exist_ok=True)
    for weapon, variants in sorted(weapons.items()):
        ordered = sorted(variants)
        for page, start in enumerate(range(0, len(ordered), args.rows)):
            rows = ordered[start : start + args.rows]
            sheet = Image.new("RGB", (CELL[0] * len(KINDS), CELL[1] * len(rows)), (40, 40, 40))
            draw = ImageDraw.Draw(sheet)
            for y, variant in enumerate(rows):
                for x, kind in enumerate(KINDS):
                    f = args.frames / f"{weapon}__{variant}__{kind}.png"
                    at = (x * CELL[0], y * CELL[1])
                    if f.exists():
                        sheet.paste(Image.open(f).convert("RGB").resize(CELL), at)
                    label = f"{weapon} {variant} {kind}" + ("" if f.exists() else " (none)")
                    box = draw.textbbox((at[0] + 6, at[1] + 6), label, font_size=20)
                    draw.rectangle((box[0] - 3, box[1] - 3, box[2] + 3, box[3] + 3), fill=(0, 0, 0))
                    draw.text((at[0] + 6, at[1] + 6), label, fill=(255, 255, 0), font_size=20)
                    draw.rectangle((at[0], at[1], at[0] + CELL[0] - 1, at[1] + CELL[1] - 1), outline=(255, 255, 255))
            sheet.save(args.out / f"{weapon}_{page + 1}.jpg", quality=88)
        print(f"{weapon}: {len(ordered)} variants")


if __name__ == "__main__":
    main()
