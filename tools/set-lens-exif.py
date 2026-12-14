#!/usr/bin/env python3
"""Interactively assign one manual lens to untagged Sony photographs."""
import argparse
import math
from pathlib import Path
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET

DEFAULT_PROFILES = Path(__file__).resolve().parents[1] / "app/src/main/assets/profiles.xml"
GUARD = '$ExifIFD:LensModel eq "----"'
EXTENSIONS = ["-ext", "arw", "-ext", "jpg", "-ext", "jpeg"]


def parse_range(value):
    match = re.fullmatch(r"\s*(\d+(?:\.\d+)?)(?:\s*-\s*(\d+(?:\.\d+)?))?(?:/\d+(?:\.\d+)?)?\s*", value)
    if not match:
        raise ValueError(f"Unsupported profile range: {value!r}")
    low = float(match[1])
    high = float(match[2] or match[1])
    if not 0 < low <= high or not math.isfinite(high):
        raise ValueError(f"Invalid profile range: {value!r}")
    return low, high


def number(value):
    return format(value, ".12g")


def ask_value(label, low, high, allow_override=False):
    while True:
        raw = input(f"{label} [{number(low)}-{number(high)}]: ").strip()
        try:
            value = float(raw.replace(",", "."))
        except ValueError:
            print("Enter a number.")
            continue
        if not math.isfinite(value) or value <= 0:
            print("Enter a positive finite number.")
            continue
        if low <= value <= high:
            return value
        if allow_override and input("Outside profile range. Use anyway? [y/N]: ").lower().strip() == "y":
            return value
        print("Value outside profile range.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", nargs="?", type=Path, default=Path.cwd())
    parser.add_argument("--profiles", type=Path, default=DEFAULT_PROFILES)
    parser.add_argument("--recursive", action="store_true")
    parser.add_argument("--overwrite-original", action="store_true",
                        help="Do not retain ExifTool backup files")
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    directory = args.directory.expanduser().resolve()
    if not directory.is_dir():
        parser.error(f"Not a directory: {directory}")
    if not shutil.which("exiftool"):
        parser.error("ExifTool not found in PATH")
    lenses = []
    for element in ET.parse(args.profiles.expanduser()).getroot().findall("./LENSES/Lens"):
        name = (element.findtext("name") or "").strip()
        mount = (element.findtext("mount") or "").strip()
        focal = parse_range(element.findtext("focal") or "")
        aperture = parse_range(element.findtext("apertures") or "")
        if not name or any(ord(c) < 32 for c in name):
            raise ValueError("Invalid lens name")
        lenses.append((name, mount, focal, aperture))
    if not lenses:
        parser.error("No lens profiles found")
    for index, (name, mount, _, _) in enumerate(lenses, 1):
        print(f"{index:3}. {name} [{mount}]")
    while True:
        choice = input("Select lens (q to quit): ").strip()
        if choice.lower() == "q":
            return 0
        if choice.isdecimal() and 1 <= int(choice) <= len(lenses):
            break
        print("Invalid selection.")
    name, mount, (fmin, fmax), (amin, amax) = lenses[int(choice)-1]
    focal = fmin if fmin == fmax else ask_value("Focal length (mm)", fmin, fmax)
    aperture = ask_value("Aperture (f-number)", amin, amax, allow_override=True)
    common = ["exiftool", "-if", GUARD, *EXTENSIONS]
    if args.recursive:
        common.append("-r")
    preview = subprocess.run([*common, "-p", "$Directory/$FileName", str(directory)],
                             stdout=subprocess.PIPE, text=True)
    files = preview.stdout.splitlines()
    if preview.returncode not in (0, 2):
        return preview.returncode
    if not files:
        print("No matching photographs. Nothing changed.")
        return 0
    print(preview.stdout, end="")
    print(f"\n{len(files)} files: {name}, {number(focal)} mm, f/{number(aperture)}")
    if args.dry_run:
        return 0
    print("Backups: " + ("disabled" if args.overwrite_original else "enabled (_original)"))
    if input("Apply metadata? [y/N]: ").strip().lower() != "y":
        return 0
    # LensInfo stores maximum aperture at the shortest and longest focal lengths.
    # The profile does not encode variable maximum aperture, so omit LensInfo
    # for zooms instead of inventing endpoint specifications.
    tags = [f"-EXIF:LensModel={name}",
            f"-EXIF:FocalLength={number(focal)}",
            f"-EXIF:FNumber={number(aperture)}",
            f"-EXIF:ApertureValue={number(aperture)}"]
    if fmin == fmax:
        tags.extend([f"-EXIF:LensInfo={number(fmin)} {number(fmax)} {number(amin)} {number(amin)}",
                     f"-EXIF:MaxApertureValue={number(amin)}"])
    command = [*common, "-P", *tags]
    if args.overwrite_original:
        command.append("-overwrite_original")
    return subprocess.run([*command, str(directory)]).returncode


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, ET.ParseError, EOFError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        sys.exit(1)
    except KeyboardInterrupt:
        sys.exit(130)
