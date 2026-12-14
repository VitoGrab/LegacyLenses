# LegacyLenses LOG.TXT → ExifTool CSV

Two native scripts (Windows PowerShell 5.1 / Linux Bash 4+) with **ExifTool as the only external requirement**. No Python, jq or external runtime. Scripts **only read photographs** and create `EXIFTOOL.generated.csv`; they do not alter any JPEG or ARW files.

## Usage

Copy the entire SD card (or at least `DCIM` and `LLEGACY/LOG.TXT`) to a working folder first. Example structure:

```
photos/
  DCIM/10161027/DSC04752.ARW
  DCIM/10161027/DSC04752.JPG
  LLEGACY/LOG.TXT
```

Windows PowerShell 5.1:

```powershell
.\legacy-to-csv.ps1 -Root "E:\photos"
# If script execution is blocked, run in a terminal with an explicit process-local policy:
# powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\legacy-to-csv.ps1 -Root "E:\photos"
```

Linux:

```bash
bash ./legacy-to-csv.sh /path/to/photos
```

Optional: specify input log and output CSV as second and third positional arguments for Bash or `-Log`, `-Out` for PowerShell.

Generated CSV contains:

```text
SourceFile,FocalLength,FNumber,LensModel,UserComment,Sony:LensMount
```

`SourceFile` values are relative to the supplied root. `Sony:LensMount` is set to `E-mount`. Teleconverter/accessory information goes into `UserComment`; focal length and aperture are **not** automatically multiplied by teleconverter values.

## Logic and safety

- Parses only the **new** log format: `[IMAGE] NNN-NNNN;SINGLE|LO|HI;date;shutter;F/number;focal;ISO;lens;accessory`.
- For `SINGLE`, uses only the logged final shot.
- For a burst, gets the numeric `Sony:SequenceNumber` from the last file and requires preceding frames to report `1, 2, ... N` in order. Both ARW/JPG map to one frame. If sequence cannot be verified, exports **only the logged last frame** and warns.
- Finds both `NNNMSDCF` and date-based `NNNMMDD` folders. Supports sequential frame IDs across a directory change, as long as folder sequence/order and Sony's sequence numbers are consistent. Ambiguous folder/file IDs are skipped.
- Excludes an entire frame if any of its copies already has a non-placeholder `ExifIFD:LensModel`. Sony's `----` placeholder and missing tags are treated as empty.
- If a log contains duplicate assignments for the same shot, only the first one is used (warning).
- Does not infer an entire burst from drive mode alone.
- Does not automatically modify photographs or erase ExifTool backups.

## After inspection: optional EXIF import

**Test on a copy**, open a terminal **inside the photo root**, and examine `EXIFTOOL.generated.csv` before writing:

PowerShell or Bash (same command):

```sh
exiftool -csv=EXIFTOOL.generated.csv -if '$ExifIFD:LensModel eq "----"' -r -ext arw -ext jpg -ext jpeg DCIM
```

The `-if` condition is a second guard against modifying images with an existing lens name. ExifTool normally retains backups with an `_original` suffix after editing; keep these until validation is complete. For images with no `ExifIFD:LensModel` at all (as opposed to `----`), review the guard before importing. See https://exiftool.org/exiftool_pod2.html.

## Validation

- Bash: syntax checked and run with synthetic ExifTool tab-separated output covering single shot, two bursts separated by native-lens frames, ARW+JPEG pairs, and an overnight DCF folder boundary. No real Sony files available in the test environment.
- PowerShell: code review only, not executed under Windows PowerShell 5.1; verify on a copied card before relying on it.

**Known limitations:** Not a general-purpose DCF scanner. The filename matcher currently supports Sony `DSC0NNNN` and `_DSCNNNN` names. It uses the first three digits of the DCIM folder name as the DCF directory number. Unusual camera folder numbering, edited EXIF with inconsistent sequence values, or mixed files from multiple cameras require manual review.


## Interactive manual lens assignment (Linux)

Use `set-lens-exif.py` when photographs were taken without LegacyLenses
logging or an electronic adapter. Requires Python 3 and ExifTool.

```bash
python3 tools/set-lens-exif.py /path/to/photos
python3 tools/set-lens-exif.py /path/to/photos --profiles /path/to/PROFILES.XML
python3 tools/set-lens-exif.py /path/to/photos --dry-run
```

The default profile source is `app/src/main/assets/profiles.xml`.
Select a lens by number, enter the actual aperture, and enter the actual
focal length for zooms (prime focal length is automatic). Range suffixes
such as `/3` are ignored for numeric input; intermediate values are allowed.
An aperture outside the profile range requires explicit confirmation.
Only ARW/JPG/JPEG with `ExifIFD:LensModel` equal to Sony's `----`
placeholder are eligible. Existing lens names and missing tags are skipped.
A preview and confirmation precede writes; the same guard is applied again
during writing. The current directory is used if no directory is supplied.
Subdirectories are skipped unless `--recursive` is given. ExifTool backups
are retained unless `--overwrite-original` is specified; file modification
times are preserved. No Sony MakerNotes are changed. Prime lens specifications
are written from the profile; zoom endpoint aperture specifications and
35 mm equivalents are not inferred. One selected focal length and aperture
apply to all eligible files in the selected directory.
