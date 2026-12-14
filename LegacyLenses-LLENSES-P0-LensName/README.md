# LegacyLenses: separate capture register (P0)

## Basis and compatibility

`LegacyLenses-LLENSES-P0-with-LensName.patch` is **incremental** to the previously supplied and tested `LegacyLenses-native-lens-drive-mode.patch` (branch `feature/better-exiftool`). It was generated from the user-uploaded `LegacyLenses-current.zip` plus that tested patch. It changes only `MainActivity.java` and `Logger.java`, leaving the profile cache, UI, and build config unchanged.

```bash
git apply --check LegacyLenses-LLENSES-P0-with-LensName.patch
git apply LegacyLenses-LLENSES-P0-with-LensName.patch
./gradlew --no-daemon assembleDebug
```

If you work instead on an unpatched copy of `LegacyLenses-current.zip`, first apply the previous `LegacyLenses-native-lens-drive-mode.patch`.

## Data stored by the camera

- `LLEGACY/LOG.TXT`: existing diagnostic INFO/WARN/ERROR behavior only, no new `[IMAGE]` records.
- `LLEGACY/LLENSES.CSV`: UTF-8, semicolon-delimited, header written once, quoted CSV fields where necessary:

```
LastPhoto;Timestamp;Mode;DriveMode;LensType;LensModel;FocalLength;FNumber;Accessories
101-4595;2026-10-27T01:42:12;A;HI;MANUAL;HANIMEX 135mm f2.8;135;2.8;TC 2.0x
101-4597;2026-10-27T01:43:12;M;SINGLE;NATIVE;FE 55mm F1.8 ZA;;;Meike 16mm
```

- `LastPhoto`: last shot number reported by Sony PictureReview (`101-4595`); RAW+JPEG is one shot.
- `Timestamp`: camera-local time at shutter notification (no time-zone offset in the old API).
- `Mode`: M / A, or S / OTHER if supported by the camera; preserves accuracy.
- `DriveMode`: SINGLE/LO/HI, or BURST/OTHER/UNKNOWN when Sony API does not report a known value.
- `LensType`: MANUAL if `getLensInfo()==null`, otherwise NATIVE.
- `LensModel`: for MANUAL, the selected legacy profile; for NATIVE, the Sony `CameraEx.LensInfo.LensName` (or `LensID 0x...` when `LensName` is empty and `LensId` is nonzero). This field is for human-readable capture records only; NATIVE EXIF will NOT be overwritten. `FocalLength` and `FNumber` remain empty for NATIVE.
- `FocalLength`, `FNumber`: values selected in the app for MANUAL.
- `Accessories`: the currently selected Special option, for both manual and native. An empty accessory means no comment is generated.

The spelling `Accessories` corrects the typo `Accessiories` in the proposed layout.

## Generate ExifTool CSV (read-only)

Put `tools/legacy-to-csv.ps1` or `.sh` in your tools folder. Requires the `exiftool` executable available in PATH. Run from a **copy** of the SD card that contains `DCIM` and `LLEGACY/LLENSES.CSV`:

Windows PowerShell 5.1:

```powershell
.\tools\legacy-to-csv.ps1 -Root 'E:\Photos'
```

Linux, Bash 4+:

```bash
bash tools/legacy-to-csv.sh /home/user/Photos
```

Both create `EXIFTOOL.generated.csv`, without changing images. Manual rows include `LensModel`, `FocalLength`, `FNumber`, `Sony:LensMount=E-mount` and possibly `UserComment`. Native rows have ONLY `UserComment` populated with the human-readable prefix `Accessories: ...`. Existing UserComment is preserved by appending it, and rows with an existing Accessories field are skipped to avoid duplicates. Native rows without accessories are omitted from the generated import CSV (but remain in LLENSES.CSV).

To import on **copies** only, change working directory to card copy root and run:

```bash
exiftool -csv=EXIFTOOL.generated.csv -r -ext arw -ext jpg -ext jpeg DCIM
```

Do **not** use a global `-if '$LensModel eq "----"'` condition: that would also skip NATIVE rows where LensModel is already correctly populated and only UserComment must be updated. The generator itself makes the distinction.

### Safeguards and current limitations

- A complete burst is exported only when `Sony:SequenceNumber` forms a verified `1..N` sequence ending at `LastPhoto`, otherwise only the last shot is exported with a warning.
- Native lens name is read from the confirmed public `CameraEx.LensInfo.LensName` field. A nonzero `LensId` is used as fallback. The importer continues to retain the camera’s original EXIF name for NATIVE images.
- Multiple ARW/JPEG files with the same DCF ID but different DCIM folders are considered ambiguous and skipped.
- Existing non-placeholder LensModel in any copy prevents an erroneous MANUAL import for that shot.
- No on-camera SD scan; existing capture/drive callback behavior retained.
- Sequence rollover and midnight changes require dedicated real/synthetic tests. Indexing works with Standard and Date folder formats only when IDs are unambiguous.
- The camera patch was not built with Sony SDK in this environment and was not tested on hardware. The Java Logger compiled and the semicolon CSV passed a parsing test. Bash was syntax-checked and tested with simulated ExifTool output; PowerShell needs a Windows 5.1 test.

## If you have already applied the earlier LLENSES P0 patch

Apply **only** `LegacyLenses-native-LensName-after-P0.patch` instead of the full updated P0 patch. The two patch paths are alternatives; **do not apply both**.

```bash
git apply --check LegacyLenses-native-LensName-after-P0.patch
git apply LegacyLenses-native-LensName-after-P0.patch
./gradlew --no-daemon assembleDebug
```

The fallback `LensID 0x...` is diagnostic, not a conversion to Sony SEL product codes. Only a hardware test can verify the content of `LensName` on a given camera/lens.
