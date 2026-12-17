#!/bin/bash
# Lists the fonts of PDF files and flags the ones that cause trouble. For each font it shows the
# name (without the ABCDEF+ that marks a subset), whether it is embedded, whether its text can
# be searched, whether it is a subset and its type. A font that is not embedded is not in the
# file: the PDF looks different, or wrong, on a computer without that font, and print shops
# refuse such files. Text that cannot be searched is text that comes out as nonsense when it is
# copied or searched, which matters for Greek: the font has no ToUnicode map, and its encoding
# does not tell the letters either (a font in a plain Latin encoding is fine without one). A
# subset holds only the letters the file uses: that is normal, and good. It takes files and
# folders (the PDFs in a folder, not those in the folders inside it); several files get a banner
# each, and the Summary names the files with problems. With --tsv it prints one line for each
# font instead, separated by tabs (file, font, type, embedded, subset, searchable), with the
# titles on the first line, to open in a spreadsheet.
# Uses pdffonts (poppler-utils); when it is missing, it offers to install it (sudo apt install
# poppler-utils).
#   pdf_fonts.sh report.pdf                the fonts of one file
#   pdf_fonts.sh a.pdf folder              several files, a banner for each
#   pdf_fonts.sh --tsv *.pdf > fonts.tsv   one line for each font, to open in a spreadsheet
#   pdf_fonts.sh --strict *.pdf            text that cannot be searched is an error too
# The exit code is 1 if a font is not embedded, or a file is missing, is not a PDF or cannot be
# read. Text that cannot be searched does not make it 1 (a PDF with a symbol font of its own is
# no fault of the file), unless --strict is given.

tsv=0; strict=0; args=()
for arg in "$@"; do
  case "$arg" in
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    --tsv)     tsv=1 ;;
    --strict)  strict=1 ;;
    -?*)       echo "Unknown option: $arg (see --help)"; exit 1 ;;
    *)         args+=("$arg") ;;
  esac
done

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

if [ ${#args[@]} -eq 0 ]; then
  echo "Usage: pdf_fonts.sh [--tsv] [--strict] <pdf-file or folder> [more ...]"
  exit 1
fi

check_packages 'pdffonts:poppler-utils:reads the fonts of PDF files'
command -v pdffonts > /dev/null || exit 1

# the files to look at: a folder stands for the PDFs in it; the rest is taken as it is, also a
# missing file, which is reported when its turn comes
items=()
for arg in "${args[@]}"; do
  if [ -d "$arg" ]; then
    found=()
    while IFS= read -r name; do found+=("${arg%/}/$name"); done \
      < <(find "$arg" -maxdepth 1 -type f -iname '*.pdf' -printf '%f\n' | LC_ALL=C sort)
    if [ ${#found[@]} -gt 0 ]; then items+=("${found[@]}"); else items+=("$arg"); fi
  else
    items+=("$arg")
  fi
done

# reads the fonts of a file into the arrays font_name, font_type, font_emb, font_sub and
# font_search (yes or no); the reason into read_error when it fails
font_types=('CID Type 0C' 'CID Type 0' 'CID TrueType' 'CID OpenType' 'Type 1C' 'Type 1' 'Type 3' 'TrueType' 'OpenType' 'unknown')
read_fonts() {
  local out err line rest type encoding emb sub uni name t
  font_name=(); font_type=(); font_emb=(); font_sub=(); font_search=(); read_error=''
  err=$(mktemp)
  if ! out=$(pdffonts "$1" 2> "$err"); then
    if grep -qi 'password' "$err"; then read_error="'$1' is protected by a password."
    else read_error="'$1' cannot be read as a PDF."; fi
    rm -f "$err"
    return 1
  fi
  rm -f "$err"
  while IFS= read -r line; do
    # from the right: the object and its generation, then uni, sub, emb, the encoding and the
    # type; what is left is the name, which can hold spaces
    [[ "$line" =~ ^(.*[^[:space:]])[[:space:]]+([^[:space:]]+)[[:space:]]+(yes|no)[[:space:]]+(yes|no)[[:space:]]+(yes|no)[[:space:]]+[0-9]+[[:space:]]+[0-9]+[[:space:]]*$ ]] || continue
    rest=${BASH_REMATCH[1]}; encoding=${BASH_REMATCH[2]}; emb=${BASH_REMATCH[3]}; sub=${BASH_REMATCH[4]}; uni=${BASH_REMATCH[5]}
    type=''
    for t in "${font_types[@]}"; do
      if [[ "$rest" == *" $t" ]]; then type=$t; break; fi
    done
    [ -n "$type" ] || continue
    name=${rest% "$type"}
    name=${name%"${name##*[![:space:]]}"}
    font_emb+=("$emb"); font_sub+=("$sub")
    font_type+=("$type"); font_name+=("${name#[A-Z][A-Z][A-Z][A-Z][A-Z][A-Z]+}")
    # without a ToUnicode map, text is only right in a font of one of the plain encodings
    if [ "$uni" = yes ]; then font_search+=(yes)
    elif [[ "$type" != CID* && "$type" != 'Type 3' && "$encoding" =~ ^(WinAnsi|MacRoman|Standard|MacExpert|PDFDoc)$ ]]; then font_search+=(yes)
    else font_search+=(no); fi
  done < <(printf '%s\n' "$out" | tail -n +3)
}

# the arguments as one list, such as a, b, c
join_list() { local text='' item; for item in "$@"; do text+="${text:+, }$item"; done; printf '%s' "$text"; }

# a table cell: the text padded to the width, then in the color
cell() { printf '%s%-*s%s' "$3" "$2" "$1" "$reset"; }

failed=0; first=1; files_done=0; fonts_total=0
bad_embedded=(); bad_search=(); bad_read=()
for file in "${items[@]}"; do
  # with several files each one starts with its banner, also one that is missing, so that
  # its message is not taken for one about the file before it
  if [ "$tsv" -eq 0 ] && [ ${#items[@]} -gt 1 ]; then echo; banner "${bold}$file${reset}"; fi
  if [ -d "$file" ]; then message="Error: no PDF files in '$file'."
  elif [ ! -f "$file" ]; then message="Error: File '$file' not found."
  else message=''; fi
  if [ -z "$message" ] && ! read_fonts "$file"; then message="Error: $read_error"; fi
  if [ -n "$message" ]; then
    # in the table of --tsv an error would be a wrong line
    if [ "$tsv" -eq 1 ]; then echo "$message" >&2; else echo "${red}$message${reset}"; fi
    failed=1; bad_read+=("$file")
    continue
  fi
  files_done=$((files_done + 1)); fonts_total=$((fonts_total + ${#font_name[@]}))

  missing=(); unsearchable=()
  for i in "${!font_name[@]}"; do
    [ "${font_emb[i]}" = no ] && missing+=("${font_name[i]}")
    [ "${font_search[i]}" = no ] && unsearchable+=("${font_name[i]}")
  done
  [ ${#missing[@]} -gt 0 ] && { failed=1; bad_embedded+=("$file ($(join_list "${missing[@]}"))"); }
  [ ${#unsearchable[@]} -gt 0 ] && { [ "$strict" -eq 1 ] && failed=1; bad_search+=("$file"); }

  if [ "$tsv" -eq 1 ]; then
    [ "$first" -eq 1 ] && printf 'file\tfont\ttype\tembedded\tsubset\tsearchable\n'
    first=0
    for i in "${!font_name[@]}"; do
      printf '%s\t%s\t%s\t%s\t%s\t%s\n' "${file//[$'\t\n']/ }" "${font_name[i]}" "${font_type[i]}" \
        "${font_emb[i]}" "${font_sub[i]}" "${font_search[i]}"
    done
    continue
  fi

  if [ ${#font_name[@]} -eq 0 ]; then
    echo "No fonts in '$file'."
    continue
  fi
  [ ${#items[@]} -eq 1 ] && echo "$(count ${#font_name[@]} font) in '$file':"
  width=4
  for name in "${font_name[@]}"; do [ ${#name} -gt $width ] && width=${#name}; done
  printf '%s%-*s   %-8s   %-10s   %-6s   %s%s\n' "$grey" "$width" font embedded searchable subset type "$reset"
  for i in "${!font_name[@]}"; do
    color=''; [ "${font_emb[i]}" = no ] && color=$red
    printf '%s   %s   ' "$(cell "${font_name[i]}" "$width" "")" "$(cell "${font_emb[i]}" 8 "$color")"
    color=''; [ "${font_search[i]}" = no ] && color=$yellow
    printf '%s   %s   %s\n' "$(cell "${font_search[i]}" 10 "$color")" "$(cell "${font_sub[i]}" 6 "")" "${font_type[i]}"
  done
  if [ ${#missing[@]} -gt 0 ]; then
    echo
    echo "${red}Not embedded: $(join_list "${missing[@]}")${reset}"
    echo "  The PDF looks different, or wrong, on a computer without these fonts, and print shops refuse it."
  fi
  if [ ${#unsearchable[@]} -gt 0 ]; then
    echo
    echo "${yellow}Text cannot be searched or copied correctly: $(join_list "${unsearchable[@]}")${reset}"
    echo "  These fonts have no ToUnicode map."
  fi
done

if [ "$tsv" -eq 0 ] && [ ${#items[@]} -gt 1 ]; then
  echo; banner Summary
  echo "  $(count $files_done file) read, $(count $fonts_total font)"
  if [ ${#bad_embedded[@]} -eq 0 ] && [ ${#bad_search[@]} -eq 0 ] && [ ${#bad_read[@]} -eq 0 ]; then
    echo "  All fonts are embedded, and all text can be searched."
  fi
  [ ${#bad_embedded[@]} -gt 0 ] && echo "  ${red}Not embedded:${reset}       $(join_list "${bad_embedded[@]}")"
  [ ${#bad_search[@]} -gt 0 ] && echo "  ${yellow}Not searchable:${reset}     $(join_list "${bad_search[@]}")"
  [ ${#bad_read[@]} -gt 0 ] && echo "  ${red}Cannot be read:${reset}     $(join_list "${bad_read[@]}")"
fi
exit $failed
