#!/usr/bin/env bash
# LegacyLenses LLENSES.CSV -> verified ExifTool CSV. Requires Bash 4+ and ExifTool.
# Does not change any photographs.
set -euo pipefail

if [[ $# -lt 1 || $# -gt 3 ]]; then
  echo "Usage: $0 CARD_ROOT [LLENSES.CSV] [OUTPUT.csv]" >&2
  exit 2
fi
command -v exiftool >/dev/null || { echo 'ExifTool not found in PATH' >&2; exit 2; }
root=$(cd "$1" && pwd -P)
register=${2:-"$root/LLEGACY/LLENSES.CSV"}
out=${3:-"$root/EXIFTOOL.generated.csv"}
[[ -f $register ]] || { echo "Missing register: $register" >&2; exit 2; }
[[ -d $root/DCIM ]] || { echo "Missing DCIM: $root/DCIM" >&2; exit 2; }

# Unique shot key = (DCF folder number * 10000) + image number. RAW+JPEG share a key.
declare -A paths=() seq=() seq_source=() model=() comments=() shot_dir=() ambiguous=() idx=() emitted=()
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
# One ExifTool process to index every photograph, rather than repeatedly scanning SD.
exiftool -r -ext arw -ext jpg -ext jpeg -T -n \
  -Directory -FileName -Sony:SequenceNumber -ExifIFD:LensModel -ExifIFD:UserComment "$root/DCIM" > "$tmp"
while IFS=$'\t' read -r dir name sequence lens existing_comment || [[ -n ${dir:-} ]]; do
  [[ -n ${dir:-} && -n ${name:-} ]] || continue
  full="$dir/$name"
  [[ $full == "$root"/* ]] || continue
  relative=${full#"$root"/}
  relative=${relative//\\//}
  if [[ ! $relative =~ ^DCIM/([0-9]{3})[^/]*/(DSC0|_DSC)([0-9]{4})\.(ARW|JPG|JPEG)$ ]]; then
    continue
  fi
  folder_num=$((10#${BASH_REMATCH[1]}))
  photo_num=$((10#${BASH_REMATCH[3]}))
  ext=${BASH_REMATCH[4]}
  key=$((folder_num * 10000 + photo_num))
  folder=${relative%/*}
  if [[ -n ${shot_dir[$key]:-} && ${shot_dir[$key]} != "$folder" ]]; then
    ambiguous[$key]=1
  fi
  shot_dir[$key]=$folder
  paths[$key]+="$relative"$'\n'
  model[$relative]=$lens
  comments[$relative]=${existing_comment:-}
  if [[ -z ${seq_source[$key]:-} || $ext == JPG || $ext == JPEG ]]; then
    seq[$key]=$sequence
    seq_source[$key]=$ext
  fi
done < "$tmp"

if (( ${#paths[@]} == 0 )); then
  echo "No matching Sony DSCxxxx files found in $root/DCIM" >&2
  exit 1
fi
mapfile -t ordered < <(printf '%s\n' "${!paths[@]}" | sort -n)
for i in "${!ordered[@]}"; do idx[${ordered[$i]}]=$i; done

csv_escape() {
  local s=${1//\"/\"\"}
  printf '"%s"' "$s"
}
record() {
  local -a cols=("$@")
  local i
  for (( i=0; i<${#cols[@]}; i++ )); do
    (( i > 0 )) && printf ','
    csv_escape "${cols[$i]}"
  done
  printf '\n'
}

# Decode one semicolon-delimited CSV row (double-quote escaping per RFC 4180).
# The camera replaces embedded CR/LF with spaces, so records are one line each.
parse_row() {
  local line=$1 i c quoted=0 field='' next
  row=()
  for ((i=0; i<${#line}; i++)); do
    c=${line:i:1}
    if [[ $c == '"' ]]; then
      if (( quoted )) && (( i+1 < ${#line} )); then
        next=${line:i+1:1}
        if [[ $next == '"' ]]; then field+='"'; ((i+=1)); continue; fi
      fi
      ((quoted = 1-quoted))
    elif [[ $c == ';' && $quoted == 0 ]]; then
      row+=("$field"); field=''
    else
      field+=$c
    fi
  done
  row+=("$field")
  (( quoted == 0 ))
}

written=0
logs=0
skipped=0
{
  printf 'SourceFile,FocalLength,FNumber,LensModel,UserComment,Sony:LensMount\n'
  first=1
  while IFS= read -r line || [[ -n $line ]]; do
    line=${line%$'\r'}
    if (( first )); then
      first=0
      [[ $line == 'LastPhoto;Timestamp;Mode;DriveMode;LensType;LensModel;FocalLength;FNumber;Accessories' ]] || {
        echo "Invalid LLENSES.CSV header" >&2; exit 1;
      }
      continue
    fi
    [[ -n $line ]] || continue
    if ! parse_row "$line" || (( ${#row[@]} != 9 )); then
      echo 'WARN: malformed capture CSV row, skipping' >&2
      ((skipped+=1)); continue
    fi
    if [[ ! ${row[0]} =~ ^([0-9]{3})-([0-9]{4})$ ||           ! ${row[4]} =~ ^(MANUAL|NATIVE)$ ||           ! ${row[3]} =~ ^(SINGLE|LO|HI|BURST|OTHER|UNKNOWN)$ ]]; then
      echo "WARN: invalid capture register row: ${row[0]}" >&2
      ((skipped+=1)); continue
    fi
    ((logs+=1))
    [[ ${row[0]} =~ ^([0-9]{3})-([0-9]{4})$ ]]
    folder_num=$((10#${BASH_REMATCH[1]}))
    photo_num=$((10#${BASH_REMATCH[2]}))
    key=$((folder_num * 10000 + photo_num))
    drive=${row[3]}
    type=${row[4]}
    lens_name=${row[5]}
    focal=${row[6]}
    aperture=${row[7]}
    special=${row[8]}
    if [[ $type == MANUAL && ( ! $focal =~ ^[0-9]+([.][0-9]+)?$ || ! $aperture =~ ^[0-9]+([.][0-9]+)?$ || -z $lens_name ) ]]; then
      echo "WARN: invalid manual lens for ${row[0]}" >&2
      ((skipped+=1)); continue
    fi
    [[ $type == NATIVE && -z $special ]] && continue
    if [[ -z ${paths[$key]:-} || -n ${ambiguous[$key]:-} ]]; then
      echo "WARN: missing or ambiguous last frame ${row[0]}" >&2
      ((skipped+=1)); continue
    fi
    selected=("$key")
    if [[ $drive == LO || $drive == HI || $drive == BURST ]]; then
      count=${seq[$key]:--}
      if [[ ! $count =~ ^[0-9]+$ ]] || (( count < 1 || count > 200 )); then
        echo "WARN: ${row[0]} lacks usable SequenceNumber; last frame only" >&2
      elif (( count > 1 )); then
        last_idx=${idx[$key]}
        first_idx=$((last_idx - count + 1))
        reliable=1
        if (( first_idx < 0 )); then reliable=0; else
          for ((j=first_idx;j<=last_idx;j++)); do
            candidate=${ordered[$j]}
            expected=$((j-first_idx+1))
            if [[ -n ${ambiguous[$candidate]:-} || ${seq[$candidate]:--} != "$expected" ]]; then reliable=0; break; fi
            if (( j > first_idx )); then
              prev=${ordered[$((j-1))]}
              prev_dir=$((prev / 10000)); curr_dir=$((candidate / 10000))
              prev_num=$((prev % 10000)); curr_num=$((candidate % 10000))
              if ! { (( curr_dir == prev_dir && curr_num == prev_num + 1 )) ||                      (( curr_dir == prev_dir + 1 && (curr_num == prev_num + 1 || (prev_num == 9999 && curr_num == 1)) )); }; then
                reliable=0; break
              fi
            fi
          done
        fi
        if (( reliable == 1 )); then selected=("${ordered[@]:first_idx:count}")
        else echo "WARN: unverified burst ending at ${row[0]}; last frame only" >&2; fi
      fi
    fi
    for imagekey in "${selected[@]}"; do
      if [[ -n ${emitted[$imagekey]:-} ]]; then
        echo "WARN: duplicate match for image $imagekey; keeping first metadata" >&2
        continue
      fi
      emitted[$imagekey]=1
      if [[ $type == MANUAL ]]; then
        native=0
        while IFS= read -r imagefile; do
          [[ -n $imagefile ]] || continue
          current=${model[$imagefile]:--}
          if [[ -n $current && $current != '-' && $current != '----' ]]; then native=1; break; fi
        done <<< "${paths[$imagekey]}"
        if (( native == 1 )); then
          echo "WARN: image $imagekey already has LensModel; skipping" >&2
          continue
        fi
      fi
      while IFS= read -r imagefile; do
        [[ -n $imagefile ]] || continue
        comment=''
        if [[ -n $special ]]; then
          new_comment="Accessories: $special"
          existing=${comments[$imagefile]:-}
          [[ $existing == '-' ]] && existing=''
          if [[ $existing =~ (^|'; ')([Aa]ccessories:) ]]; then
            echo "WARN: Accessories already present in $imagefile; skip" >&2
            continue
          fi
          comment=${existing:+"$existing; "}$new_comment
        fi
        if [[ $type == MANUAL ]]; then
          record "$imagefile" "$focal" "$aperture" "$lens_name" "$comment" 'E-mount'
        else
          record "$imagefile" '' '' '' "$comment" ''
        fi
        ((written+=1))
      done <<< "${paths[$imagekey]}"
    done
  done < "$register"
} > "$out"
printf 'Parsed %d capture records; wrote %d CSV rows (%d skipped records).\n' "$logs" "$written" "$skipped"
printf 'Output: %s\n' "$out"
printf 'Dry run only: no photos modified.\n'
