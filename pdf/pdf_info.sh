#!/bin/bash
# Shows the facts of PDF files, a card for each: the size of the file and the number of pages;
# the page sizes (each size with the pages that have it, named when it is a standard paper such
# as A4 or Letter, in points, inches, millimeters and centimeters), the orientation and the
# rotation; the PDF version; the title, author, subject, keywords, creator (the program that
# made it), producer and the dates it was created and modified; whether it is encrypted and
# what that forbids; whether it is tagged (made for screen readers); and whether it has form
# fields, JavaScript and attached files. A folder stands for the PDF files in it. Several files
# get a banner each. With --tsv it prints one line for each file instead, separated by tabs,
# with the titles on the first line, to open in a spreadsheet. Nothing is changed.
# Uses pdfinfo and pdfdetach (poppler-utils); when they are missing, it offers to install them
# (sudo apt install poppler-utils).
#   pdf_info.sh report.pdf              the card of one file
#   pdf_info.sh a.pdf b.pdf folder      several files, a banner for each
#   pdf_info.sh --tsv *.pdf > info.tsv  one line for each file, to open in a spreadsheet
# With several files the Summary at the end names the files that could not be read.
# The exit code is 1 if a file is missing, is not a PDF or cannot be read.

tsv=0; args=()
for arg in "$@"; do
  case "$arg" in
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    --tsv)     tsv=1 ;;
    -?*)       echo "Unknown option: $arg (see --help)"; exit 1 ;;
    *)         args+=("$arg") ;;
  esac
done

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

if [ ${#args[@]} -eq 0 ]; then
  echo "Usage: pdf_info.sh [--tsv] <pdf-file or folder> [more ...]"
  exit 1
fi

check_packages 'pdfinfo:poppler-utils:reads PDF files'
command -v pdfinfo > /dev/null || exit 1
command -v pdfdetach > /dev/null || { echo "pdfdetach is missing: sudo apt install poppler-utils"; exit 1; }

# The pages of a file by size, as awk prints them, the same in pdf_info.sh and pdf_info.ps1: one
# line for each size (the label, its four units, the pages that have it and how many they are),
# and one for each rotation. A page turned by 90 or 270 degrees counts with its sides swapped,
# as it shows on the screen. A page whose sides are within a point of the first page of a size
# is of that size.
# shellcheck disable=SC2016  # the awk program is not for the shell
sizes_awk='
function normal(r) { return ((r % 360) + 360) % 360 }
function paper(w, h,   short, long, i) {
  short = (w < h) ? w : h; long = (w < h) ? h : w
  for (i = 1; i <= count; i++)
    if (short - width[i] <= 2 && width[i] - short <= 2 && long - height[i] <= 2 && height[i] - long <= 2) return name[i]
  return ""
}
function ranges(list,   n, a, i, start, prev, out) {
  n = split(list, a, " "); start = a[1]; prev = a[1]; out = ""
  for (i = 2; i <= n + 1; i++) {
    if (i <= n && a[i] == prev + 1) { prev = a[i]; continue }
    out = out (out == "" ? "" : ", ") (start == prev ? start : start "-" prev)
    start = a[i]; prev = a[i]
  }
  return out
}
# two decimals, a tie going up (pdfinfo gives 283.465 for 283.465, which C would round down)
function two(x) { return sprintf("%.2f", x + 0.000000001) }
function units(w, h) {
  return two(w) " x " two(h) " pt, " two(w / 72) " x " two(h / 72) " in, " two(w / 72 * 25.4) " x " two(h / 72 * 25.4) " mm, " \
    two(w / 72 * 2.54) " x " two(h / 72 * 2.54) " cm"
}
BEGIN {
  count = split("A0 A1 A2 A3 A4 A5 A6 B4 B5 Letter Legal Tabloid Executive", name, " ")
  split("2383.94 1683.78 1190.55 841.89 595.28 419.53 297.64 708.66 498.90 612 612 792 522", width, " ")
  split("3370.39 2383.94 1683.78 1190.55 841.89 595.28 419.53 1000.63 708.66 792 1008 1224 756", height, " ")
}
/^Page +[0-9]+ size:/ { w[$2] = $4; h[$2] = $6 }
/^Page +[0-9]+ rot:/ { r[$2] = normal($4) }
END {
  for (p = 1; p <= pages; p++) {
    if (!(p in w)) continue
    dw = w[p]; dh = h[p]
    if (r[p] == 90 || r[p] == 270) { dw = h[p]; dh = w[p] }
    key = ""
    for (g = 1; g <= groups; g++) {
      k = order[g]
      if (dw - gw[k] <= 1 && gw[k] - dw <= 1 && dh - gh[k] <= 1 && gh[k] - dh <= 1) { key = k; break }
    }
    if (key == "") {
      key = p; order[++groups] = key; gw[key] = dw; gh[key] = dh
      orientation = (dw + 0 < dh + 0) ? "portrait" : ((dw + 0 > dh + 0) ? "landscape" : "square")
      paperName = paper(dw, dh)
      label[key] = (paperName == "") ? orientation : paperName " " orientation
      unit[key] = units(dw, dh)
    }
    pagelist[key] = pagelist[key] " " p; number[key]++
    if (r[p] != 0) { turned[r[p]] = turned[r[p]] " " p }
  }
  for (g = 1; g <= groups; g++) {
    key = order[g]
    printf "SIZE\t%s\t%s\t%s\t%d\n", label[key], unit[key], ranges(pagelist[key]), number[key]
  }
  for (angle = 90; angle <= 270; angle += 90) if (angle in turned) printf "ROT\t%d\t%s\n", angle, ranges(turned[angle])
}'

# what pdfinfo prints, with one line for each field: a title with line breaks takes several, as
# written by an older pdfinfo (a newer one writes ? for a line break). Only a line whose text
# starts in column 18, after the name of the field, is the start of one
join_lines() {
  awk '{ sub(/\r$/, ""); gsub(/\r/, " ") }
    match($0, /^[A-Z][A-Za-z ]*: */) && RLENGTH >= 17 || NR == 1 { if (NR > 1) print text; text = $0; next }
    { text = text " " $0 }
    END { print text }'
}

# the text after "Name:" in what pdfinfo printed, without the spaces around it
field() { printf '%s\n' "$info" | sed -n "s/^$1:[[:space:]]*//p" | head -n 1 | sed 's/[[:space:]]*$//'; }

# a PDF date, as pdfinfo -isodates gives it, 2026-12-10T14:30:00+02, with a space for the T
date_text() {
  if [[ $1 =~ ^([0-9]{4}-[0-9]{2}-[0-9]{2})T(.*)$ ]]; then printf '%s %s' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"; else printf '%s' "$1"; fi
}

# one line of a card: the title in grey, padded to 15 characters, and the text
line() { printf '  %s%-15s%s %s\n' "$grey" "$1" "$reset" "$2"; }

# the facts of $1, into the variables used by card and row; returns 1, after saying why, when
# the file cannot be read
read_file() {
  local file="$1" error pages
  if ! head -c 1024 "$file" 2> /dev/null | grep -aq '%PDF-'; then
    error="'$file' is not a PDF."
  # (bash warns about a null byte in a title, as ghostscript 10.02 can write, and leaves it out)
  elif ! { info=$(pdfinfo -enc UTF-8 -isodates "$file" 2> /dev/null); } 2> /dev/null || ! printf '%s\n' "$info" | grep -q '^Pages:'; then
    error=$(pdf_problem "$file" "$file")
  fi
  if [ -n "$error" ]; then
    # in the table of --tsv an error would be a wrong line
    if [ "$tsv" -eq 1 ]; then echo "Error: $error" >&2; else echo "Error: $error"; fi
    return 1
  fi
  info=$(printf '%s\n' "$info" | join_lines)
  bytes=$(field 'File size' | awk '{print $1}')
  pages=$(field 'Pages')
  n_pages=$pages
  version=$(field 'PDF version')
  title=$(field 'Title'); author=$(field 'Author'); subject=$(field 'Subject')
  keywords=$(field 'Keywords'); creator=$(field 'Creator'); producer=$(field 'Producer')
  created=$(date_text "$(field 'CreationDate')"); modified=$(date_text "$(field 'ModDate')")
  tagged=$(field 'Tagged'); javascript=$(field 'JavaScript'); form=$(field 'Form')
  if [ "$form" = none ]; then form=no; else form="yes ($form)"; fi
  # Encrypted: yes (print:yes copy:no change:no addNotes:no algorithm:AES)
  encrypted=$(field 'Encrypted'); algorithm=''; forbidden=''
  if [[ $encrypted == yes* ]]; then
    algorithm=$(printf '%s' "$encrypted" | sed -n 's/.*algorithm:\([^ )]*\).*/\1/p')
    for pair in 'print:printing' 'copy:copying' 'change:changing' 'addNotes:adding notes'; do
      if [[ $encrypted == *"${pair%%:*}:no"* ]]; then forbidden="${forbidden:+$forbidden, }${pair#*:}"; fi
    done
    encrypted=yes
  fi
  attached=$(pdfdetach -enc UTF-8 -list "$file" 2> /dev/null |
    awk '{ sub(/\r$/, "") } sub(/^[0-9]+: /, "") { printf "%s%s", separator, $0; separator = ", " }')
  if ! listing=$(pdfdetach -list "$file" 2> /dev/null); then
    # "none" would be a claim about a file that could not be asked
    if [ "$tsv" -eq 1 ]; then echo "Error: pdfdetach cannot list the attached files of '$file'." >&2; else echo "Error: pdfdetach cannot list the attached files of '$file'."; fi
    return 1
  fi
  n_attached=$(printf '%s\n' "$listing" | sed -n 's/^\([0-9]*\) embedded files\{0,1\}.*/\1/p')
  n_attached=${n_attached:-0}
  size_lines=$(pdfinfo -enc UTF-8 -f 1 -l "$pages" "$file" 2> /dev/null | LC_ALL=C awk -v pages="$pages" "$sizes_awk")
  return 0
}

# the card of one file
card() {
  local file="$1" kind label units where n angle sentence
  # with several files the banner has the name
  [ "$several" -eq 0 ] && line 'File:' "$file"
  line 'Size:' "$(size_text "$bytes") ($bytes bytes)"
  line 'Pages:' "$n_pages"
  kind='Page size:'
  [ "$(printf '%s\n' "$size_lines" | grep -c '^SIZE')" -gt 1 ] && kind='Page sizes:'
  while IFS=$'\t' read -r tag label units where n; do
    [ "$tag" = SIZE ] || continue
    if [ "$n" -eq "$n_pages" ]; then
      if [ "$n_pages" -eq 1 ]; then where=''; else where=' (all pages)'; fi
    elif [ "$n" -eq 1 ]; then where=" (page $where)"
    else where=" (pages $where)"; fi
    line "$kind" "$label$where"
    line '' "  $units"
    kind=''
  done <<< "$size_lines"
  sentence=''
  while IFS=$'\t' read -r tag angle where; do
    [ "$tag" = ROT ] || continue
    sentence="${sentence:+$sentence; }$angle degrees: pages $where"
  done <<< "$size_lines"
  line 'Rotation:' "${sentence:-none}"
  line 'PDF version:' "$version"
  line 'Title:' "${title:--}"
  line 'Author:' "${author:--}"
  line 'Subject:' "${subject:--}"
  line 'Keywords:' "${keywords:--}"
  line 'Creator:' "${creator:--}"
  line 'Producer:' "${producer:--}"
  line 'Created:' "${created:--}"
  line 'Modified:' "${modified:--}"
  if [ "$encrypted" = yes ]; then
    line 'Encrypted:' "yes${algorithm:+ ($algorithm)}"
    line 'Forbidden:' "${forbidden:-nothing}"
  else
    line 'Encrypted:' 'no'
  fi
  line 'Tagged:' "$tagged"
  line 'Form fields:' "$form"
  line 'JavaScript:' "$javascript"
  if [ "$n_attached" -gt 0 ]; then line 'Attached files:' "$n_attached ($attached)"; else line 'Attached files:' 'none'; fi
}

# the line of one file for --tsv: the same facts, tabs and line breaks in them turned into spaces
row() {
  local file="$1" sizes='' turned='' tag label units where n angle
  while IFS=$'\t' read -r tag label units where n; do
    [ "$tag" = SIZE ] && sizes="${sizes:+$sizes; }$label"
    [ "$tag" = ROT ] && turned="${turned:+$turned; }$label degrees: pages $units"
  done <<< "$size_lines"
  local cells=("$file" "$bytes" "$n_pages" "$sizes" "${turned:-none}" "$version" "$title" "$author" "$subject"
    "$keywords" "$creator" "$producer" "$created" "$modified" "$encrypted" "$forbidden" "$tagged" "$form"
    "$javascript" "$n_attached")
  local cell out=''
  for cell in "${cells[@]}"; do
    cell=${cell//$'\t'/ }; cell=${cell//$'\n'/ }
    out="${out:+$out$'\t'}$cell"
  done
  printf '%s\n' "$out"
}

# the files: a folder stands for the PDF files in it, by name
files=(); failed=0; bad=(); read_ok=0
for arg in "${args[@]}"; do
  if [ -d "$arg" ]; then
    found=()
    # as find would write the path: a folder given with a slash at its end gets no second one
    prefix=$arg/; [ "${arg%/}" != "$arg" ] && prefix=$arg
    while IFS= read -r f; do found+=("$prefix$f"); done < <(pdf_names "$arg")
    if [ ${#found[@]} -eq 0 ]; then
      if [ "$tsv" -eq 1 ]; then echo "Error: no PDF files in '$arg'." >&2; else echo "Error: no PDF files in '$arg'."; fi
      failed=1; bad+=("$arg")
    fi
    files+=("${found[@]}")
  else
    files+=("$arg")
  fi
done

first=1; several=0
[ ${#files[@]} -gt 1 ] && several=1
for file in "${files[@]}"; do
  # with several files each one starts with its banner, also one that is missing, so that
  # its message is not taken for one about the file before it
  if [ "$tsv" -eq 0 ] && [ "$several" -eq 1 ]; then echo; banner "${bold}$file${reset}"; fi
  if [ ! -f "$file" ]; then
    if [ "$tsv" -eq 1 ]; then echo "Error: File '$file' not found." >&2; else echo "Error: File '$file' not found."; fi
    failed=1; bad+=("$file")
    continue
  fi
  read_file "$file" || { failed=1; bad+=("$file"); continue; }
  read_ok=$((read_ok + 1))
  if [ "$tsv" -eq 1 ]; then
    if [ "$first" -eq 1 ]; then
      printf 'file\tbytes\tpages\tpage_sizes\trotation\tpdf_version\ttitle\tauthor\tsubject\tkeywords\tcreator\tproducer\tcreated\tmodified\tencrypted\tforbidden\ttagged\tform_fields\tjavascript\tattached_files\n'
      first=0
    fi
    row "$file"
  else
    card "$file"
  fi
done

if [ "$tsv" -eq 0 ] && [ "$several" -eq 1 ]; then
  echo; banner Summary
  echo "  $(count "$read_ok" file) read"
  if [ ${#bad[@]} -eq 0 ]; then
    echo "  All files could be read."
  else
    list=''; for f in "${bad[@]}"; do list+="${list:+, }$f"; done
    echo "  ${red}Cannot be read:${reset} $list"
  fi
fi
exit $failed
