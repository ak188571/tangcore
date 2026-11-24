"""Generate the Console138K inverse-map ROMs or check them against the source geometry."""
import argparse
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def axis_rom(output_pixels, source_pixels, inset_step):
    entries = []
    for band in range(8):
        inset = band * inset_step
        width = output_pixels - 2 * inset
        for coordinate in range(1024):
            # Nearest source pixel at the center of this destination pixel.
            index = ((2 * (coordinate - inset) + 1) * source_pixels) // (2 * width)
            outside = not 0 <= index < source_pixels
            clamped = max(0, min(index, source_pixels - 1))
            entries.append(f"{(int(outside) << 8) | clamped:03x}")
    return ("\n".join(entries) + "\n").encode("ascii")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--write", action="store_true", help="regenerate both cores' tables")
    args = parser.parse_args()
    for name, extent, native, step in (("x", 960, 256, 2), ("y", 720, 224, 1)):
        content = axis_rom(extent, native, step)
        for core in ("nestang", "snestang"):
            file = ROOT / core / f"crt_curve_{name}.hex"
            if args.write:
                file.write_bytes(content)
            elif file.read_bytes().replace(b"\r\n", b"\n") != content:
                raise SystemExit(f"Curve map differs: {file}")
    print("Both cores' inverse-map ROMs match the geometry.")
