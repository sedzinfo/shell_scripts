#!/usr/bin/env bash
# Makes PDF files smaller, so that they can be sent by e-mail, and shows the size before and
# after for each file, such as "4.8 MB -> 1.1 MB (-77%)". The original is never touched: the
# smaller copy is written next to it as NAME_compressed.pdf, or into the folder given with
# --folder. Uses ghostscript (gs) to rewrite the file with smaller images, mutool (MuPDF) to
# count the comments and links, and pdfinfo, pdftotext and pdffonts (poppler-utils) to check
# the result.
#   pdf_compress.sh report.pdf                   makes report_compressed.pdf next to it
#   pdf_compress.sh a.pdf b.pdf folder           files and folders (the PDFs in them) together
#   pdf_compress.sh --quality screen report.pdf  smaller still, for the screen only
#   pdf_compress.sh --folder small *.pdf         the copies go into the folder small
#   pdf_compress.sh --yes report.pdf             replaces an existing copy without asking
# The quality is how much the images lose: screen (72 dpi, the smallest), ebook (150 dpi, the
# default: good on a screen and in a print for the office), printer (300 dpi) or prepress
# (300 dpi, colors kept). Text and drawings are not changed at any level. The PDFs found in a
# folder are those directly in it, without the *_compressed.pdf of an earlier run and without
# links (a link and its file would give two copies).
# Every result is checked against the original: the same number of pages, the same words (so
# the text can still be searched, in Greek too), the same number of comments, links and form
# fields, and no more fonts left out of the file. A copy that fails a check is not kept. A copy
# is kept only when it is at least 10% smaller than the original: otherwise the file counts
# as nothing done ("only 4% smaller: not kept"). When a copy exists, it asks before it
# replaces it (nothing is replaced without a terminal, unless --yes is given). With several
# files, each gets a banner and the end is a Summary with a table of how many files were made
# smaller, failed or needed nothing. The exit code is 1 if a file could not be compressed (a
# file that does not get smaller is not an error).

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

quality=ebook; folder=''; yes=0; paths=()
while [ $# -gt 0 ]; do
  case "$1" in
    --yes)          yes=1 ;;
    --quality)
      { [ $# -ge 2 ] && [[ $2 != -* ]]; } || { echo "--quality needs a level: screen, ebook, printer or prepress"; exit 1; }
      quality=$2; shift ;;
    --quality=*)    quality=${1#--quality=} ;;
    --folder)
      { [ $# -ge 2 ] && [[ $2 != -* ]]; } || { echo "--folder needs the folder for the copies"; exit 1; }
      folder=$2; shift ;;
    --folder=*)     folder=${1#--folder=} ;;
    -h|--help)      sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    -?*)            echo "Unknown option: $1 (see --help)"; exit 1 ;;
    *)              paths+=("$1") ;;
  esac
  shift
done

case "$quality" in
  screen|ebook|printer|prepress) ;;
  *) echo "Unknown quality: $quality (screen, ebook, printer or prepress)"; exit 1 ;;
esac
if [ ${#paths[@]} -eq 0 ]; then
  echo "Usage: pdf_compress.sh [--quality LEVEL] [--folder FOLDER] [--yes] file.pdf|folder ..."
  exit 1
fi
if [ -n "$folder" ] && [ -e "$folder" ] && [ ! -d "$folder" ]; then
  echo "Error: '$folder' is not a folder."; exit 1
fi

# the files to compress: the files given, and the PDFs directly in the folders given
files=()
for arg in "${paths[@]}"; do
  if [ -d "$arg" ]; then
    while IFS= read -r name; do
      [ -n "$name" ] && files+=("${arg%/}/$name")
    done < <(pdf_names "$arg" ! -type l ! -iname '*_compressed.pdf')
  elif [ -f "$arg" ]; then
    files+=("$arg")
  else
    echo "Error: '$arg' not found."; exit 1
  fi
done
if [ ${#files[@]} -eq 0 ]; then echo "No PDF file found."; exit 1; fi

# the copy of a file: NAME_compressed.pdf, next to it or in the folder given
outputs=()
for file in "${files[@]}"; do
  name=$(basename -- "$file"); name="${name%.[Pp][Dd][Ff]}_compressed.pdf"
  if [ -n "$folder" ]; then
    outputs+=("${folder%/}/$name")
  else
    dir=$(dirname -- "$file")
    if [ "$dir" = . ]; then outputs+=("$name")
    elif [ "$dir" = / ]; then outputs+=("/$name")
    else outputs+=("$dir/$name"); fi
  fi
done
# compared as full paths: x.pdf and ./x.pdf are the same file
duplicates=$(printf '%s\n' "${outputs[@]}" | while IFS= read -r out; do realpath -m -- "$out"; done | sort | uniq -d)
if [ -n "$duplicates" ]; then
  echo "Error: two files would get the same copy (give them one at a time):"
  sed 's/^/  /' <<< "$duplicates"; exit 1
fi

check_packages 'gs:ghostscript:makes the PDF smaller' 'mutool:mupdf-tools:counts links and comments' \
  'pdfinfo:poppler-utils:checks the result'
for program in gs mutool pdfinfo pdftotext pdffonts; do
  command -v "$program" > /dev/null || { echo "$program is missing: see above"; exit 1; }
done

# a copy that exists is replaced only when asked, or with --yes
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

tmp_root=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp_root"' EXIT

# The program that mutool runs, the same in pdf_compress.sh and pdf_compress.ps1. It prints
# the number of comments, links and form fields of a PDF, in this order. A popup only displays
# another comment, so it is not counted.
counter="$tmp_root/count.js"
cat > "$counter" << 'EOF'
var doc = new PDFDocument(scriptArgs[0]);
var comments = 0, links = 0, fields = 0;
for (var i = 0; i < doc.countPages(); i++) {
  var page = doc.loadPage(i);
  links += page.getLinks().length;
  var annots = page.getAnnotations();
  for (var k = 0; k < annots.length; k++) {
    var type = annots[k].getType();
    if (type === "Widget") fields++;
    else if (type !== "Popup" && type !== "Link") comments++;
  }
}
print(comments + " " + links + " " + fields);
EOF

# a size in bytes as KB or MB: 512 KB, 4.8 MB
size_text() {
  awk -v b="$1" 'BEGIN {
    if (b >= 1048576) printf "%.1f MB", b / 1048576
    else if (b >= 1024) printf "%.0f KB", b / 1024
    else printf "%d B", b
  }'
}

# the change from the first size to the second, in percent: -77%, +3%
percent_text() {
  awk -v a="$1" -v b="$2" 'BEGIN {
    p = int((b - a) / a * 100)
    if (p == 0) print "0%"
    else printf "%s%d%%\n", (p > 0 ? "+" : "-"), (p < 0 ? -p : p)
  }'
}

# the number of pages of a PDF; 0 when pdfinfo cannot read it
page_count() { pdfinfo "$1" 2> /dev/null | awk '/^Pages:/ { print $2; exit }'; }

# the words of a PDF into a file, one a line and sorted: the order they are read in can change
# when the file is written again, the words must not
words_of() {  # file, words file; returns 1 when pdftotext cannot read the file
  pdftotext -q "$1" "$2.raw" 2> /dev/null || return 1
  tr -s ' \t\r\n\f\v' '\n' < "$2.raw" | LC_ALL=C sort | awk 'NF' > "$2"
}

# the number of fonts that are not embedded in a PDF; returns 1 when pdffonts cannot read it
fonts_left_out() {
  local list
  list=$(pdffonts "$1" 2> /dev/null) || return 1
  awk 'NR > 2 && $(NF - 4) == "no" { n++ } END { print n + 0 }' <<< "$list"
}

# the numbers that mutool prints: comments, links and form fields; nothing when it cannot read
# the file
counts_of() { mutool run "$counter" "$1" 2> /dev/null | tail -n 1; }

# compresses one PDF and checks the result. It runs in a folder of its own (a subshell, so it
# leaves no trace in the script), and puts in $result whether a copy was made and the sizes
# before and after. Returns 1 when it failed
result="$tmp_root/result"
compress_one() (  # file, output
  file=$1; output=$2
  echo "0 0 0" > "$result"
  work=$(mktemp -d "$tmp_root/file.XXXXXX") || exit 1
  # the file is copied under a name of ASCII letters, so that no program sees a name with
  # Greek or other letters or a space (the file can be on another drive)
  cp -- "$file" "$work/in.pdf" 2> /dev/null || { echo "${red}Error: cannot copy '$file'.${reset}"; exit 1; }
  cd "$work" || exit 1
  export LC_ALL=C
  pages=$(page_count in.pdf)
  if [ "${pages:-0}" -lt 1 ]; then echo "${red}Error: pdfinfo cannot read '$file' as a PDF.${reset}"; exit 1; fi

  # -dAutoRotatePages=/None keeps every page as it is (ghostscript turns a page by the
  # direction of its text otherwise)
  gs -q -dNOPAUSE -dBATCH -dSAFER -sDEVICE=pdfwrite "-dPDFSETTINGS=/$quality" \
    -dAutoRotatePages=/None -sOutputFile=out.pdf in.pdf > gs.log 2>&1
  status=$?
  if [ $status -ne 0 ] || [ ! -s out.pdf ] || grep -q '\*\*\*\* Error' gs.log; then
    echo "${red}Error: ghostscript could not rewrite the file without errors:${reset}"
    grep -i 'error' gs.log | sort -u | head -n 3 | sed 's/^ */  /'
    exit 1
  fi

  before=$(stat -c %s in.pdf); after=$(stat -c %s out.pdf)
  change="$(size_text "$before") -> $(size_text "$after") ($(percent_text "$before" "$after"))"
  # a copy is kept only when it is at least 10% smaller
  if [ $((after * 10)) -gt $((before * 9)) ]; then
    echo "  Size:          $change"
    if [ "$after" -ge "$before" ]; then
      echo "  Output:        none (not smaller)"
    else
      saved=$(( (before - after) * 100 / before ))
      if [ "$saved" -lt 1 ]; then saved_text="less than 1%"; else saved_text="only $saved%"; fi
      echo "  Output:        none ($saved_text smaller: not kept)"
    fi
    echo "0 $before $after" > "$result"
    exit 0
  fi

  # the checks: what is different from the original is told, and the copy is not kept
  problems=()
  pages_after=$(page_count out.pdf)
  [ "${pages_after:-0}" = "$pages" ] || problems+=("pages: $pages before, ${pages_after:-0} after")
  if ! words_of in.pdf in.words || ! words_of out.pdf out.words; then
    problems+=("pdftotext cannot read the file, so the text was not compared")
  elif ! cmp -s in.words out.words; then
    problems+=("text: $(count "$(wc -l < in.words)" word) before, $(wc -l < out.words) after")
  fi
  counts_before=$(counts_of in.pdf); counts_after=$(counts_of out.pdf)
  if [ -z "$counts_after" ] || [ -z "$counts_before" ]; then
    problems+=("mutool cannot read the file, so comments and links were not counted")
  else
    read -r comments_before links_before fields_before <<< "$counts_before"
    read -r comments_after links_after fields_after <<< "$counts_after"
    [ "$comments_before" = "$comments_after" ] || problems+=("comments: $comments_before before, $comments_after after")
    [ "$links_before" = "$links_after" ] || problems+=("links: $links_before before, $links_after after")
    [ "$fields_before" = "$fields_after" ] || problems+=("form fields: $fields_before before, $fields_after after")
  fi
  if left_before=$(fonts_left_out in.pdf) && left_after=$(fonts_left_out out.pdf); then
    [ "$left_after" -le "$left_before" ] || problems+=("fonts: $left_before not embedded before, $left_after after")
  else
    problems+=("pdffonts cannot read the file, so the fonts were not compared")
  fi

  echo "  Size:          $change"
  if [ ${#problems[@]} -gt 0 ]; then
    for problem in "${problems[@]}"; do echo "  ${red}Failed:        $problem${reset}"; done
    echo "  Output:        none (a check failed)"
    exit 1
  fi
  checked="$(count "$pages" page)"
  [ -s in.words ] && checked+=", text"
  [ "$comments_before" -gt 0 ] && checked+=", $(count "$comments_before" comment)"
  [ "$links_before" -gt 0 ] && checked+=", $(count "$links_before" link)"
  [ "$fields_before" -gt 0 ] && checked+=", $(count "$fields_before" 'form field')"
  echo "  Checked:       $checked, same as before"
  cd - > /dev/null || exit 1
  mkdir -p -- "$(dirname -- "$output")" && mv -f -- "$work/out.pdf" "$output" 2> /dev/null || {
    echo "${red}Error: cannot write '$output'.${reset}"; exit 1; }
  echo "1 $before $after" > "$result"
  echo "  Output:        $output"
)

# one file: no banner and no Summary, the exit code is the file's
if [ ${#files[@]} -eq 1 ]; then
  compress_one "${files[0]}" "${outputs[0]}"
  exit $?
fi

made=0; failed=0; nothing=0; failed_names=(); saved_before=0; saved_after=0
for i in "${!files[@]}"; do
  [ "$i" -gt 0 ] && echo
  banner "${bold}${files[i]}${reset}"
  if compress_one "${files[i]}" "${outputs[i]}"; then
    read -r was_made size_before size_after < "$result"
    if [ "$was_made" -eq 1 ]; then
      made=$((made + 1))
      saved_before=$((saved_before + size_before)); saved_after=$((saved_after + size_after))
    else
      nothing=$((nothing + 1))
    fi
  else
    failed=$((failed + 1)); failed_names+=("${files[i]}")
  fi
done

echo
banner "${bold}Summary${reset}"
if [ $made -gt 0 ]; then
  printf '  %-9s%s\n' 'Sizes:' "$(size_text "$saved_before") -> $(size_text "$saved_after") ($(percent_text "$saved_before" "$saved_after"))"
fi
if [ $failed -gt 0 ]; then
  echo "  ${red}$(printf '%-9s%s' 'Failed:' "$(printf '%s, ' "${failed_names[@]}" | sed 's/, $//')")${reset}"
fi
if [ $made -gt 0 ] || [ $failed -gt 0 ]; then echo; fi
totals files "$made" "$failed" "$nothing"
[ $failed -eq 0 ]
