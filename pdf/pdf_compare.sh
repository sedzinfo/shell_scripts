#!/usr/bin/env bash
# Puts two versions of a PDF side by side, page by page, with the changed pages marked, so that
# a change can be seen at a glance. The page of the first file is on the left and the page of
# the second on the right, at the same scale, with a label above each, the file names and the
# page numbers. A changed page has a red frame and the mark "Changed". A change is found in the
# text (pdftotext) and in the look (the pages are drawn small and compared), as many changes of
# a report are only a color, a length or a legend. A page that was added or removed has an
# empty box ("no page") on the missing side: pages are lined up by their content, so that one
# inserted page does not mark all the pages after it. Uses typst (draws the output) and
# pdftotext, pdftoppm and pdfinfo (poppler-utils).
#   pdf_compare.sh before.pdf after.pdf [output.pdf]
#   pdf_compare.sh before_folder after_folder [output_folder]
#   pdf_compare.sh --changed-only before.pdf after.pdf    only the changed pages
#   pdf_compare.sh --labels "ΠΡΙΝ,ΜΕΤΑ,ΑΛΛΑΓΗ" before.pdf after.pdf
#   pdf_compare.sh --yes before.pdf after.pdf             replaces an output file without asking
#   pdf_compare.sh --text before.pdf after.pdf            also prints the text that changed
# The output of two files is next to the second one, as NAME_compare.pdf (NAME is its name
# without .pdf), or the output.pdf given (a folder there gets NAME_compare.pdf). Two folders
# are paired by file name (the PDFs of the folders, not of the folders inside them): the
# outputs go to the folder "compare" in the second folder, or to the output folder given, and
# the PDFs found on one side only are listed. When an output file exists, it asks before it
# replaces it (nothing is replaced without a terminal, unless --yes is given).
# The labels are five words, in this order: Before, After, Changed, Page, no page; the first
# ones can be given alone. --changed-only leaves the pages that are the same out of the
# output (and makes no output for a file without changes). --text prints, for each page whose
# text changed, the lines removed (-) and added (+) in reading order, up to 20 a page (it says
# how many more there are), and one line for a page that was added or removed; a page that
# changed only in look is not listed. The output PDF is the same with or without it.
# Pages are lined up by content: first those with the same text and look, then, between
# those, those with the same text (a changed look); the pages still left in the same place on
# both sides are taken as one page that changed. The exit code is 1 if a file could not be
# read or an output could not be made; changes are not an error.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

changed_only=0; yes=0; show_text=0; labels=''; paths=()
while [ $# -gt 0 ]; do
  case "$1" in
    --changed-only) changed_only=1 ;;
    --yes)          yes=1 ;;
    --text)         show_text=1 ;;
    --labels)
      if [ $# -lt 2 ] || [[ $2 == -* ]]; then
        echo "--labels needs the words, such as --labels \"Before,After,Changed\""; exit 1
      fi
      labels=$2; shift ;;
    --labels=*)     labels=${1#--labels=} ;;
    -h|--help)      sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    -?*)            echo "Unknown option: $1 (see --help)"; exit 1 ;;
    *)              paths+=("$1") ;;
  esac
  shift
done

if [ ${#paths[@]} -lt 2 ] || [ ${#paths[@]} -gt 3 ]; then
  echo "Usage: pdf_compare.sh [--changed-only] [--text] [--labels 'A,B,C,D,E'] [--yes] before after [output]"
  exit 1
fi
before_arg=${paths[0]}; after_arg=${paths[1]}; output_arg=${paths[2]:-}
for arg in "$before_arg" "$after_arg"; do
  if [ ! -e "$arg" ]; then echo "Error: '$arg' not found."; exit 1; fi
done
if [ -d "$before_arg" ] && [ -d "$after_arg" ]; then
  folders=1
  # no slash at the end of a folder (but / stays), as in the .ps1
  while [ "${#before_arg}" -gt 1 ] && [ "${before_arg%/}" != "$before_arg" ]; do before_arg=${before_arg%/}; done
  while [ "${#after_arg}" -gt 1 ] && [ "${after_arg%/}" != "$after_arg" ]; do after_arg=${after_arg%/}; done
elif [ -f "$before_arg" ] && [ -f "$after_arg" ]; then
  folders=0
else
  echo "Error: give two PDF files or two folders."; exit 1
fi

# the words of the labels; what is not given is English
IFS=, read -r label_before label_after label_changed label_page label_nopage <<< "$labels"
label_before=${label_before:-Before}; label_after=${label_after:-After}
label_changed=${label_changed:-Changed}; label_page=${label_page:-Page}
label_nopage=${label_nopage:-no page}

# typst draws the output. It is not an apt package of Linux Mint 22 (or Ubuntu 24.04)
if ! command -v typst > /dev/null; then
  echo "Missing:"
  printf '  %-14s %-26s %s\n' typst '(draws the output)' 'not an apt package'
  echo "Install it from https://github.com/typst/typst/releases (typst-x86_64-unknown-linux-musl.tar.xz:"
  echo "unpack it and put the typst file in a folder of the PATH), or with: cargo install --locked typst-cli"
fi
check_packages 'pdfinfo:poppler-utils:reads PDF files'
for program in typst pdfinfo pdftotext pdftoppm; do
  command -v "$program" > /dev/null || { echo "$program is missing: see above"; exit 1; }
done

tmp_root=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp_root"' EXIT

# The program that draws the output, the same in pdf_compare.sh and pdf_compare.ps1. It reads
# meta.txt (the labels and the file names, one a line), plan.csv (a line for each output page:
# the page of the first file, the page of the second (0 for none), their widths and heights
# in points, and what changed) and the two files, copied to before.pdf and after.pdf
typst_code="$tmp_root/compare.typ"
cat > "$typst_code" << 'EOF'
#let meta = read("meta.txt").split("\n").map(line => line.trim())
#let (lab-before, lab-after, lab-changed, lab-page, lab-nopage, name-before, name-after) = meta.slice(0, 7)
#let rows = csv("plan.csv")
#set text(font: ("Arial", "DejaVu Sans", "Libertinus Serif"), size: 11pt)

#let margin = 18pt
#let gap = 24pt
#let head = 16pt
#let label-height = 30pt
#let body-top = margin + head + label-height

// one side: the file name and page number, the label, and the page (or the empty box)
#let side(x, width, height, file, label, n, source) = {
  let said = if n == none { file } else { [#file, #lab-page #n] }
  place(top + left, dx: x, dy: margin,
    box(width: width, height: head, clip: true, text(fill: rgb("#555555"), said)))
  place(top + left, dx: x, dy: margin + head,
    box(width: width, height: label-height, text(size: 18pt, weight: "bold", label)))
  if n == none {
    place(top + left, dx: x, dy: body-top,
      rect(width: width, height: height, fill: rgb("#f6f6f6"),
        stroke: (paint: rgb("#999999"), thickness: 1pt, dash: "dashed")))
    place(top + left, dx: x, dy: body-top,
      box(width: width, height: height, align(center + horizon,
        text(size: 18pt, fill: rgb("#999999"), lab-nopage))))
  } else {
    place(top + left, dx: x, dy: body-top,
      rect(width: width, height: height, fill: white, stroke: 0.5pt + rgb("#999999")))
    place(top + left, dx: x, dy: body-top,
      image(source, page: n, width: width, height: height))
  }
}

#for row in rows {
  let i = int(row.at(0))
  let j = int(row.at(1))
  let (wb, hb, wa, ha) = row.slice(2, 6).map(value => float(value) * 1pt)
  let kind = row.at(6)
  let tall = calc.max(hb, ha)
  let wide = calc.max(2 * margin + wb + gap + wa, 380pt)
  let total = body-top + tall + margin
  page(width: wide, height: total, margin: 0pt, fill: rgb("#ececec"), {
    side(margin, wb, hb, name-before, lab-before, if i == 0 { none } else { i }, "before.pdf")
    side(margin + wb + gap, wa, ha, name-after, lab-after, if j == 0 { none } else { j }, "after.pdf")
    if kind != "same" {
      place(top + left, dx: 3pt, dy: 3pt,
        rect(width: wide - 6pt, height: total - 6pt, stroke: 6pt + red))
      place(top + right, dx: -margin - 6pt, dy: margin + head + 2pt,
        box(fill: red, radius: 3pt, inset: (x: 8pt, y: 4pt),
          text(fill: white, weight: "bold", size: 13pt, lab-changed)))
    }
  })
}
EOF

# The lining up of the pages, the same in pdf_compare.sh and pdf_compare.ps1. Reads the sizes
# of the pages, their texts (a line each) and the hashes of their drawings, of both files, and
# writes the plan.csv lines. The pages are lined up three times: a longest common subsequence
# of the pages that have the same text and look; in each gap between those, one of the pages
# with the same text; in each gap that is left, the pages by their places. With -v mode=text
# it reads plan_all.csv and the lines of each page (blines.txt and alines.txt: the page
# number, a tab and the line) instead, and prints what --text shows: for each page whose text
# changed, the lines removed and added. It takes the same longest common subsequence of the
# lines (the lines that are the same at the start and at the end of a page are left out of it
# first), so that the twin pdf_compare.ps1 prints the same where there are ties
align_code="$tmp_root/align.awk"
cat > "$align_code" << 'EOF'
function lcs(k1, k2, lo1, hi1, lo2, hi2,    i, j, n) {
  for (i = hi1 + 1; i >= lo1; i--) L[i, hi2 + 1] = 0
  for (j = hi2 + 1; j >= lo2; j--) L[hi1 + 1, j] = 0
  for (i = hi1; i >= lo1; i--)
    for (j = hi2; j >= lo2; j--)
      if (k1[i] == k2[j]) L[i, j] = L[i + 1, j + 1] + 1
      else L[i, j] = (L[i + 1, j] >= L[i, j + 1]) ? L[i + 1, j] : L[i, j + 1]
  i = lo1; j = lo2; n = 0
  while (i <= hi1 && j <= hi2) {
    if (k1[i] == k2[j]) { n++; OI[n] = i; OJ[n] = j; i++; j++ }
    else if (L[i + 1, j] >= L[i, j + 1]) i++
    else j++
  }
  return n
}
function emit(i, j,    kind, t, l, wb, hb, wa, ha) {
  if (i == 0) kind = "added"
  else if (j == 0) kind = "removed"
  else {
    t = (T1[i] != T2[j]); l = (H1[i] != H2[j])
    kind = (t && l) ? "both" : t ? "text" : l ? "look" : "same"
  }
  wb = i ? BW[i] : AW[j]; hb = i ? BH[i] : AH[j]
  wa = j ? AW[j] : BW[i]; ha = j ? AH[j] : BH[i]
  print i "," j "," wb "," hb "," wa "," ha "," kind
}
function gap(lo1, hi1, lo2, hi2,    m, k, a, b, x, y) {
  if (lo1 > hi1 && lo2 > hi2) return
  m = (lo1 <= hi1 && lo2 <= hi2) ? lcs(T1, T2, lo1, hi1, lo2, hi2) : 0
  for (k = 1; k <= m; k++) { G1[k] = OI[k]; G2[k] = OJ[k] }
  x = lo1; y = lo2
  for (k = 1; k <= m + 1; k++) {
    a = (k <= m) ? G1[k] : hi1 + 1
    b = (k <= m) ? G2[k] : hi2 + 1
    while (x < a && y < b) { emit(x, y); x++; y++ }
    while (x < a) { emit(x, 0); x++ }
    while (y < b) { emit(0, y); y++ }
    if (k <= m) { emit(a, b); x = a + 1; y = b + 1 }
  }
}
FILENAME == "bsize.txt" { BW[FNR] = $1; BH[FNR] = $2 }
FILENAME == "asize.txt" { AW[FNR] = $1; AH[FNR] = $2 }
# the texts and hashes are stored as strings (the "" at the end): a page whose text is only
# a number would be compared as a number otherwise, and 10 would be the same as 10.0
FILENAME == "btext.txt" { T1[FNR] = $0 "" }
FILENAME == "atext.txt" { T2[FNR] = $0 "" }
FILENAME == "bhash.txt" { H1[FNR] = $1 "" }
FILENAME == "ahash.txt" { H2[FNR] = $1 "" }
FILENAME == "plan_all.csv" { P[FNR] = $0; np = FNR }
FILENAME == "blines.txt" { k = index($0, "\t"); r = substr($0, 1, k - 1); BN[r]++; BL[r, BN[r]] = substr($0, k + 1) }
FILENAME == "alines.txt" { k = index($0, "\t"); r = substr($0, 1, k - 1); AN[r]++; AL[r, AN[r]] = substr($0, k + 1) }
function show(sign, text) {
  total++
  if (total <= cap) print "    " sign " " text
}
function diff_page(i, j,    n1, n2, k, lo, h1, h2, m, x, y, a, b) {
  n1 = BN[i] + 0; n2 = AN[j] + 0
  for (k = 1; k <= n1; k++) X[k] = BL[i, k]
  for (k = 1; k <= n2; k++) Y[k] = AL[j, k]
  lo = 1
  while (lo <= n1 && lo <= n2 && X[lo] == Y[lo]) lo++
  h1 = n1; h2 = n2
  while (h1 >= lo && h2 >= lo && X[h1] == Y[h2]) { h1--; h2-- }
  # the table of the lines is (lines before) x (lines after) cells: a block above the limit is
  # not lined up, all its lines are shown as removed and added (the same limit in the .ps1)
  m = (lo <= h1 && lo <= h2 && (h1 - lo + 1) * (h2 - lo + 1) <= 1000000) ? lcs(X, Y, lo, h1, lo, h2) : 0
  total = 0; x = lo; y = lo
  for (k = 1; k <= m + 1; k++) {
    a = (k <= m) ? OI[k] : h1 + 1
    b = (k <= m) ? OJ[k] : h2 + 1
    while (x < a) { show("-", X[x]); x++ }
    while (y < b) { show("+", Y[y]); y++ }
    x = a + 1; y = b + 1
  }
  if (total > cap) print "    ... and " total - cap " more " ((total - cap == 1) ? "line" : "lines")
}
function show_text(    r, f, i, j, kind, head, started) {
  for (r = 1; r <= np; r++) {
    split(P[r], f, ","); i = f[1]; j = f[2]; kind = f[7]
    if (kind != "text" && kind != "both" && kind != "added" && kind != "removed") continue
    if (!started) { print ""; started = 1 }
    if (kind == "added") { print "  Page " j ": added"; continue }
    if (kind == "removed") { print "  Before page " i ": removed"; continue }
    head = "  Page " j
    if (i != j) head = head " (before " i ")"
    print head ":"
    diff_page(i, j)
  }
}
END {
  if (mode == "text") { show_text(); exit }
  for (i = 1; i <= nb; i++) F1[i] = T1[i] SUBSEP H1[i]
  for (j = 1; j <= na; j++) F2[j] = T2[j] SUBSEP H2[j]
  n = lcs(F1, F2, 1, nb, 1, na)
  for (k = 1; k <= n; k++) { A1[k] = OI[k]; A2[k] = OJ[k] }
  A1[n + 1] = nb + 1; A2[n + 1] = na + 1
  p = 1; q = 1
  for (k = 1; k <= n + 1; k++) {
    gap(p, A1[k] - 1, q, A2[k] - 1)
    if (k <= n) emit(A1[k], A2[k])
    p = A1[k] + 1; q = A2[k] + 1
  }
}
EOF

# the text of each page of a PDF, one line a page, spaces squeezed, so that only words count
page_texts() {  # file, number of pages
  pdftotext -layout "$1" - 2> /dev/null | awk -v RS='\f' -v n="$2" '
    NR <= n { gsub(/[ \t\r\n]+/, " "); sub(/^ /, ""); sub(/ $/, ""); print }'
}

# the lines of each page of a PDF, for --text: the page number, a tab and the line, spaces
# squeezed as in page_texts; lines with nothing in them are left out
page_lines() {  # file, number of pages
  pdftotext -layout "$1" - 2> /dev/null | awk -v RS='\f' -v n="$2" '
    NR <= n {
      m = split($0, row, "\n")
      for (k = 1; k <= m; k++) {
        gsub(/[ \t\r]+/, " ", row[k]); sub(/^ /, "", row[k]); sub(/ $/, "", row[k])
        if (row[k] != "") print NR "\t" row[k]
      }
    }'
}

# what the summary of a pair says: the pages of each kind of change, from plan_all.csv
# (a page that moved is i>j: its number before and after)
summarize() {
  awk -F, '
    function add(kind, text) { list[kind] = list[kind] (list[kind] == "" ? "" : ", ") text }
    $7 == "same" { same++; next }
    $7 == "added" { add("added", $2); next }
    $7 == "removed" { add("removed", $1); next }
    { add($7, ($1 == $2) ? $1 : $1 ">" $2) }
    END {
      print NR "," same + 0
      split("text look both added removed", kinds, " ")
      for (k = 1; k <= 5; k++) if (kinds[k] in list) print kinds[k] "," list[kinds[k]]
    }' "$1"
}

# the md5 of each page drawn in a folder: pdftoppm numbers the files to the width of the last
# page number
hash_pages() {  # folder, number of pages
  local i names=()
  for ((i = 1; i <= $2; i++)); do names+=("$(printf 'p-%0*d.ppm' "${#2}" "$i")"); done
  (cd "$1" && md5sum -- "${names[@]}") 2> /dev/null
}

# compares two PDFs and writes the output. It runs in a folder of its own (a subshell, so it
# leaves no trace in the script), and puts how many pages changed and whether an output file
# was made in $result. Returns 1 when it failed
result="$tmp_root/result"
compare_pair() (  # before, after, output
  before=$1; after=$2; output=$3
  echo "0 0" > "$result"
  work=$(mktemp -d "$tmp_root/pair.XXXXXX") || exit 1
  # the files are copied under names of ASCII letters, as typst reads only files inside its
  # root folder, which is this one (the files can be on other drives, or have any name)
  cp -- "$before" "$work/before.pdf" && cp -- "$after" "$work/after.pdf" || {
    echo "${red}Error: cannot copy the files to $work${reset}"; exit 1; }
  cp "$typst_code" "$work/compare.typ"
  cd "$work" || exit 1
  export LC_ALL=C
  nb=$(pdfinfo before.pdf 2> /dev/null | awk '/^Pages:/ { print $2 }')
  na=$(pdfinfo after.pdf 2> /dev/null | awk '/^Pages:/ { print $2 }')
  if [ "${nb:-0}" -lt 1 ]; then echo "${red}Error: pdfinfo cannot read '$before' as a PDF.${reset}"; exit 1; fi
  if [ "${na:-0}" -lt 1 ]; then echo "${red}Error: pdfinfo cannot read '$after' as a PDF.${reset}"; exit 1; fi

  # the texts and the drawings (60 dots to the inch: a thin line and a color still show), of
  # both files at once
  mkdir b a
  page_texts before.pdf "$nb" > btext.txt &
  page_texts after.pdf "$na" > atext.txt &
  pdftoppm -r 60 before.pdf b/p 2> /dev/null &
  pdftoppm -r 60 after.pdf a/p 2> /dev/null &
  if [ "$show_text" -eq 1 ]; then
    page_lines before.pdf "$nb" > blines.txt &
    page_lines after.pdf "$na" > alines.txt &
  fi
  wait
  hash_pages b "$nb" > bhash.txt || { echo "${red}Error: poppler cannot draw all the pages of '$before'.${reset}"; exit 1; }
  hash_pages a "$na" > ahash.txt || { echo "${red}Error: poppler cannot draw all the pages of '$after'.${reset}"; exit 1; }
  pdfinfo -f 1 -l "$nb" before.pdf 2> /dev/null | awk '/^Page +[0-9]+ size:/ { print $4, $6 }' > bsize.txt
  pdfinfo -f 1 -l "$na" after.pdf 2> /dev/null | awk '/^Page +[0-9]+ size:/ { print $4, $6 }' > asize.txt

  awk -v nb="$nb" -v na="$na" -f "$align_code" bsize.txt asize.txt btext.txt atext.txt bhash.txt ahash.txt > plan_all.csv
  summary=$(summarize plan_all.csv)
  IFS=, read -r sheets same <<< "$(head -n 1 <<< "$summary")"
  changed=$((sheets - same))
  echo "  Pages:         $nb before, $na after"
  if [ $changed -eq 0 ]; then
    echo "  Compared:      $(count "$sheets" page), none changed"
  else
    echo "  Compared:      $(count "$sheets" page), $changed changed"
    while IFS=, read -r kind text; do
      case "$kind" in
        text) title='Text' ;; look) title='Look' ;; both) title='Text and look' ;;
        added) title='Added' ;; removed) title='Removed' ;;
      esac
      printf '  %-15s%s\n' "$title:" "$text"
    done < <(tail -n +2 <<< "$summary")
  fi

  if [ "$changed_only" -eq 1 ]; then
    grep -v ',same$' plan_all.csv > plan.csv
    if [ ! -s plan.csv ]; then echo "  Output:        none (no changes)"; exit 0; fi
  else
    cp plan_all.csv plan.csv
  fi
  printf '%s\n' "$label_before" "$label_after" "$label_changed" "$label_page" "$label_nopage" \
    "$(basename -- "$before")" "$(basename -- "$after")" > meta.txt
  if ! typst compile --root . compare.typ out.pdf 2> typst.log; then
    echo "${red}Error: typst could not make the output:${reset}"
    sed 's/^/  /' typst.log
    exit 1
  fi
  cd - > /dev/null || exit 1
  mkdir -p -- "$(dirname -- "$output")" && mv -f -- "$work/out.pdf" "$output" 2> /dev/null || {
    echo "${red}Error: cannot write '$output'.${reset}"; exit 1; }
  echo "$changed 1" > "$result"
  echo "  Output:        $output"
  if [ "$show_text" -eq 1 ]; then
    cd "$work" || exit 1
    awk -v mode=text -v cap=20 -f "$align_code" plan_all.csv blines.txt alines.txt
  fi
)

# the output file of a pair, from the name of the second file: NAME_compare.pdf
output_name() { local name; name=$(basename -- "$1"); printf '%s_compare.pdf' "${name%.[Pp][Dd][Ff]}"; }

# what is compared: the files of each pair, how they are called, and the output of each
befores=(); afters=(); outputs=(); titles=(); only_before=(); only_after=()
if [ $folders -eq 1 ]; then
  # a link to a file counts, a link to a folder does not, as in the .ps1
  names_before=$(pdf_names "$before_arg" ! -xtype d); names_after=$(pdf_names "$after_arg" ! -xtype d)
  outdir=${output_arg:-"$after_arg/compare"}
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    if grep -qxF -- "$name" <<< "$names_after"; then
      befores+=("$before_arg/$name"); afters+=("$after_arg/$name")
      outputs+=("$outdir/$(output_name "$name")"); titles+=("$name")
    else
      only_before+=("$name")
    fi
  done <<< "$names_before"
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    grep -qxF -- "$name" <<< "$names_before" || only_after+=("$name")
  done <<< "$names_after"
  if [ ${#befores[@]} -eq 0 ]; then
    echo "No PDF has the same name in both folders."
    [ ${#only_before[@]} -gt 0 ] && echo "Only in $before_arg: ${only_before[*]}"
    [ ${#only_after[@]} -gt 0 ] && echo "Only in $after_arg: ${only_after[*]}"
    exit 1
  fi
else
  befores=("$before_arg"); afters=("$after_arg")
  if [ -z "$output_arg" ]; then
    after_dir=$(dirname -- "$after_arg")
    if [ "$after_dir" = . ]; then
      outputs=("$(output_name "$after_arg")")
    elif [ "$after_dir" = / ]; then
      outputs=("/$(output_name "$after_arg")")
    else
      outputs=("$after_dir/$(output_name "$after_arg")")
    fi
  elif [ -d "$output_arg" ]; then
    outputs=("$output_arg/$(output_name "$after_arg")")
  else
    outputs=("$output_arg")
  fi
  if [ "$(basename -- "$before_arg")" = "$(basename -- "$after_arg")" ]; then
    titles=("$(basename -- "$after_arg")")
  else
    titles=("$(basename -- "$before_arg") -> $(basename -- "$after_arg")")
  fi
fi

# an output file is never one of the files that are compared
for i in "${!outputs[@]}"; do
  if [ "${outputs[i]}" -ef "${befores[i]}" ] || [ "${outputs[i]}" -ef "${afters[i]}" ]; then
    echo "Error: the output '${outputs[i]}' is one of the files that are compared."; exit 1
  fi
done

# an output file that exists is replaced only when asked, or with --yes
exists=()
for out in "${outputs[@]}"; do
  [ -e "$out" ] && exists+=("$out")
done
if [ ${#exists[@]} -gt 0 ] && [ $yes -eq 0 ]; then
  echo "Already there:"
  printf '  %s\n' "${exists[@]}"
  if [ ! -t 0 ]; then
    echo "Not a terminal, so nothing can be asked: add --yes to replace them"; exit 1
  fi
  yes_no "Replace $(count "${#exists[@]}" file)?" || { echo "Nothing was changed"; exit 0; }
fi

made=0; failed=0; nothing=0
with_changes=(); without_changes=(); failed_names=()
for i in "${!befores[@]}"; do
  [ "$i" -gt 0 ] && echo
  banner "${bold}${titles[i]}${reset}"
  if compare_pair "${befores[i]}" "${afters[i]}" "${outputs[i]}"; then
    read -r changed was_made < "$result"
    [ "$was_made" -eq 1 ] && made=$((made + 1)) || nothing=$((nothing + 1))
    if [ "$changed" -gt 0 ]; then with_changes+=("${titles[i]}"); else without_changes+=("${titles[i]}"); fi
  else
    failed=$((failed + 1)); failed_names+=("${titles[i]}")
  fi
done

if [ $folders -eq 1 ]; then
  echo
  banner "${bold}Summary${reset}"
  list_line() {  # title, names
    local title=$1; shift
    [ $# -gt 0 ] && printf '  %-18s%s\n' "$title:" "$(printf '%s, ' "$@" | sed 's/, $//')"
  }
  list_line "With changes" "${with_changes[@]}"
  list_line "Without changes" "${without_changes[@]}"
  list_line "Only in before" "${only_before[@]}"
  list_line "Only in after" "${only_after[@]}"
  [ ${#failed_names[@]} -gt 0 ] && echo "  ${red}$(printf '%-18s%s' 'Failed:' "$(printf '%s, ' "${failed_names[@]}" | sed 's/, $//')")${reset}"
  echo
  totals pairs "$made" "$failed" "$nothing"
fi
[ $failed -eq 0 ]
