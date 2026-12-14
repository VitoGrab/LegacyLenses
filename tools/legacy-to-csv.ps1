<#
LegacyLenses LLENSES.CSV -> verified ExifTool CSV, Windows PowerShell 5.1+.
Requires ExifTool in PATH. Read-only for photographs.
Example: .\legacy-to-csv.ps1 -Root E:\
#>
param(
    [Parameter(Mandatory=$true)][string]$Root,
    [string]$Register,
    [string]$Out
)
$ErrorActionPreference = 'Stop'
if (-not (Get-Command exiftool -ErrorAction SilentlyContinue)) {
    throw 'ExifTool is not available in PATH.'
}
$Root = (Resolve-Path -LiteralPath $Root).ProviderPath
if ($Root.Length -gt 3) { $Root = $Root.TrimEnd('\','/') }
if (-not $Register) { $Register = Join-Path $Root 'LLEGACY\LLENSES.CSV' }
if (-not $Out) { $Out = Join-Path $Root 'EXIFTOOL.generated.csv' }
if (-not (Test-Path -LiteralPath $Register -PathType Leaf)) { throw "Missing capture register: $Register" }
$dcim = Join-Path $Root 'DCIM'
if (-not (Test-Path -LiteralPath $dcim -PathType Container)) { throw "Missing DCIM: $dcim" }

# Index all ARW/JPEG files in one ExifTool invocation. Key is DCF folder*10000+file number.
$shots = @{}
$rootNorm = $Root.Replace('\','/').TrimEnd('/')
$info = & exiftool -r -ext arw -ext jpg -ext jpeg -T -n `
   -Directory -FileName '-Sony:SequenceNumber' '-ExifIFD:LensModel' '-ExifIFD:UserComment' $dcim
if ($LASTEXITCODE -ne 0) { throw 'ExifTool failed to enumerate photographs.' }
foreach ($line in $info) {
    $p = $line -split "`t", 5
    if ($p.Count -ne 5) { continue }
    $absolute = ($p[0].Replace('\','/') + '/' + $p[1])
    if (-not $absolute.StartsWith($rootNorm + '/', [StringComparison]::OrdinalIgnoreCase)) { continue }
    $relative = $absolute.Substring($rootNorm.Length + 1)
    if ($relative -notmatch '^DCIM/([0-9]{3})[^/]*/(?:DSC0|_DSC)([0-9]{4})\.(ARW|JPG|JPEG)$') {
        continue
    }
    $dirNo = [int]$Matches[1]
    $frame = [int]$Matches[2]
    $ext = $Matches[3].ToUpperInvariant()
    $id = $dirNo * 10000 + $frame
    $folderName = $relative.Substring(0, $relative.LastIndexOf('/'))
    if (-not $shots.ContainsKey($id)) {
        $shots[$id] = [pscustomobject]@{
            Id=$id; Folder=$folderName; Ambiguous=$false; Sequence='-'; Preferred=''; Files=(New-Object 'System.Collections.Generic.List[object]')
        }
    }
    $shot = $shots[$id]
    if ($shot.Folder -ne $folderName) { $shot.Ambiguous = $true }
    $shot.Files.Add([pscustomobject]@{ Path=$relative; LensModel=$p[3]; UserComment=$p[4] })
    if ($shot.Preferred -eq '' -or $ext -eq 'JPG' -or $ext -eq 'JPEG') {
        $shot.Sequence = $p[2]
        $shot.Preferred = $ext
    }
}
if ($shots.Count -eq 0) { throw 'No matching Sony DSCxxxx photographs were found.' }
$ids = @($shots.Keys | Sort-Object { [int]$_ })
$positions = @{}
for ($i=0; $i -lt $ids.Count; $i++) { $positions[[int]$ids[$i]] = $i }

function CsvQuote([string]$Value) { return '"' + $Value.Replace('"','""') + '"' }
function IsAdjacent([int]$Old, [int]$New) {
    $od = [math]::Floor($Old / 10000); $nd = [math]::Floor($New / 10000)
    $of = $Old % 10000; $nf = $New % 10000
    return (($od -eq $nd -and $nf -eq ($of+1)) -or
        ($nd -eq ($od+1) -and ($nf -eq ($of+1) -or ($of -eq 9999 -and $nf -eq 1))))
}

$csv = New-Object 'System.Collections.Generic.List[string]'
$csv.Add('SourceFile,FocalLength,FNumber,LensModel,UserComment,Sony:LensMount')
$countLogs=0; $skipped=0; $written=0
$emitted=@{}
# Powershell's Import-Csv handles quoted semicolons, escaped quotes and UTF-8.
foreach ($row in (Import-Csv -LiteralPath $Register -Delimiter ';' -Encoding UTF8)) {
    $lastPhoto = [string]$row.LastPhoto
    $lensType = ([string]$row.LensType).Trim().ToUpperInvariant()
    $driveMode = ([string]$row.DriveMode).Trim().ToUpperInvariant()
    if ($lastPhoto -notmatch '^([0-9]{3})-([0-9]{4})$' -or
        $lensType -notin @('MANUAL','NATIVE') -or
        $driveMode -notin @('SINGLE','LO','HI','BURST','OTHER','UNKNOWN')) {
        Write-Warning "Unsupported capture record: $lastPhoto"; $skipped++; continue
    }
    $null = $lastPhoto -match '^([0-9]{3})-([0-9]{4})$'
    $dirNo=[int]$Matches[1]; $frame=[int]$Matches[2]
    $id=$dirNo*10000+$frame
    $focal=([string]$row.FocalLength).Trim()
    $aperture=([string]$row.FNumber).Trim()
    $lensName=([string]$row.LensModel).Trim()
    $accessory=([string]$row.Accessories).Trim()
    if ($lensType -eq 'MANUAL' -and
        ($focal -notmatch '^\d+(\.\d+)?$' -or
         $aperture -notmatch '^\d+(\.\d+)?$' -or !$lensName)) {
        Write-Warning "Invalid MANUAL capture metadata for $lastPhoto"; $skipped++; continue
    }
    $countLogs++
    # A native lens with no accessory does not need any EXIF update.
    if ($lensType -eq 'NATIVE' -and !$accessory) { continue }
    if (-not $shots.ContainsKey($id) -or $shots[$id].Ambiguous) {
        Write-Warning "Missing or ambiguous last frame $lastPhoto"; $skipped++; continue
    }
    $selection=@($id)
    if ($driveMode -in @('LO','HI','BURST')) {
        $lastSeq=$shots[$id].Sequence
        $number=0
        if (-not [int]::TryParse($lastSeq, [ref]$number) -or $number -lt 1 -or $number -gt 200) {
            Write-Warning "Unusable SequenceNumber for $lastPhoto; last frame only"
        } elseif ($number -gt 1) {
            $end=[int]$positions[$id]; $begin=$end-$number+1
            $verified=($begin -ge 0)
            if ($verified) {
                for ($j=$begin; $j -le $end; $j++) {
                    $checkId=[int]$ids[$j]
                    if ($shots[$checkId].Ambiguous -or $shots[$checkId].Sequence -ne [string]($j-$begin+1)) {
                        $verified=$false; break
                    }
                    if ($j -gt $begin -and -not (IsAdjacent ([int]$ids[$j-1]) $checkId)) {
                        $verified=$false; break
                    }
                }
            }
            if ($verified) { $selection=@($ids[$begin..$end]) }
            else { Write-Warning "Unverified burst ending at $lastPhoto; last frame only" }
        }
    }
    foreach ($shotId in $selection) {
        if ($emitted.ContainsKey([int]$shotId)) {
            Write-Warning "Duplicate match for image $shotId; keeping first metadata"; continue
        }
        $emitted[[int]$shotId]=$true
        $shot=$shots[[int]$shotId]
        if ($lensType -eq 'MANUAL') {
            # Do not accidentally replace a real lens model (including Sony).
            $known=$false
            foreach ($file in $shot.Files) {
                if ($file.LensModel -and $file.LensModel -ne '-' -and $file.LensModel -ne '----') {
                    $known=$true; break
                }
            }
            if ($known) { Write-Warning "Image $shotId already has LensModel; skipped"; continue }
        }
        foreach ($file in $shot.Files) {
            $comment = ''
            if ($accessory) {
                $newComment = 'Accessories: ' + $accessory
                $existing = ([string]$file.UserComment).Trim()
                if ($existing -eq '-') { $existing = '' }
                if ($existing -match '(?i)(^|;\s*)Accessories:\s*') {
                    Write-Warning "Existing Accessories comment in $($file.Path); skipping this copy"
                    continue
                }
                $comment = if ($existing) { $existing + '; ' + $newComment } else { $newComment }
            }
            if ($lensType -eq 'MANUAL') {
                $columns=@($file.Path,$focal,$aperture,$lensName,$comment,'E-mount')
            } else {
                $columns=@($file.Path,'','','',$comment,'')
            }
            $csv.Add((($columns | ForEach-Object { CsvQuote ([string]$_) }) -join ','))
            $written++
        }
    }
}
$utf8NoBom=New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllLines($Out, [string[]]$csv.ToArray(), $utf8NoBom)
Write-Host "Parsed $countLogs capture records; wrote $written CSV rows ($skipped skipped records)."
Write-Host "Output: $Out"
Write-Host 'Dry run only: no photographs modified.'
