#!/usr/bin/env bash
# Checks that the scripts of this repository follow its own rules, by reading them: none is
# run. The scripts are the .sh, .ps1 and .py files outside lib/ and .github/: those that git
# tracks, and new ones that it does not ignore. The rules:
# - twins: a .sh has a .ps1 of the same name next to it, unless its row in the README says it
#   has none (Windows column "no" or "with ..."), and a .ps1 has its .sh; a .py runs on both
#   systems, so it has neither
# - README row: each script has one row, in the table of its folder, and its Windows column
#   agrees with the files
# - README section: each script has one "## name.sh" section ("## name.py" for a .py), which its
#   row links to, and every link of the README to a heading (#name) finds one
# - README intro: the lists at the top (the scripts without a .ps1, those in setup/ and those in
#   monitor/) name exactly those scripts
# - help: a .sh starts with #!, its header (line 2 to the first blank line, which --help prints)
#   is comments with text, and it has a -h|--help case; a .ps1 starts with comment help that has
#   .SYNOPSIS, no line of it starts with a dot and a word that is no help keyword (".xlsx
#   report" turns the help off), and a function right after it has two blank lines before it; a
#   .py starts with #! and a docstring, and hands it to argparse, so that --help prints it
# - names: the scripts in git/, r/ and pdf/ start with git_, r_ and pdf_, and only
#   they do; no two scripts share a name; setup/path_add puts every folder with scripts on the
#   PATH, but setup/
# The lint workflow runs it on GitHub. By hand, in the folder of the repository:
#   bash .github/check_scripts.sh
# The exit code is 1 when a rule is broken, and 2 when it cannot check.

set -u
cd "$(dirname "$0")/.." || exit 2
if [ ! -f README.md ] || ! git rev-parse --is-inside-work-tree > /dev/null 2>&1; then
  echo "Not the shell_scripts repository: $(pwd)"
  exit 2
fi
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
: > "$tmp/problems"
: > "$tmp/notes"

problem() {  # problem WHERE RULE MESSAGE
  printf '%s: %s: %s\n' "$1" "$2" "$3" >> "$tmp/problems"
}
note() {  # note MESSAGE: something that could not be checked
  printf 'Not checked: %s\n' "$1" >> "$tmp/notes"
}

################################################################################
# The scripts
scripts=()
while IFS= read -r f; do
  case $f in lib/* | .github/*) continue ;; esac
  if [ -f "$f" ]; then scripts+=("$f"); fi
done < <(git -c core.quotepath=off ls-files --cached --others --exclude-standard -- '*.sh' '*.ps1' '*.py' |
  tr -d '\r' | LC_ALL=C sort -u)
if [ "${#scripts[@]}" -eq 0 ]; then
  echo "No scripts found in $(pwd)"
  exit 2
fi

# has_sh, has_ps1 and has_py by folder/name; dirs_of: the folders with a script of that name
declare -A has_sh=() has_ps1=() has_py=() dirs_of=()
for f in "${scripts[@]}"; do
  dir=.
  case $f in */*) dir=${f%/*} ;; esac
  file=${f##*/}
  name=${file%.*}
  if [ -z "$name" ]; then
    problem "$f" names "no name before the extension"
    continue
  fi
  case $file in
    *.sh) has_sh[$dir/$name]=1 ;;
    *.ps1) has_ps1[$dir/$name]=1 ;;
    *.py) has_py[$dir/$name]=1 ;;
  esac
  case " ${dirs_of[$name]:-} " in
    *" $dir "*) ;;
    *) dirs_of[$name]="${dirs_of[$name]:-} $dir" ;;
  esac
done
mapfile -t keys < <(printf '%s\n' "${!has_sh[@]}" "${!has_ps1[@]}" "${!has_py[@]}" | sed '/^$/d' | LC_ALL=C sort -u)

################################################################################
# Help: what --help (sed from line 2 to the first blank line) and -? (Get-Help) would show
for f in "${scripts[@]}"; do
  if [ ! -s "$f" ]; then problem "$f" help "the file is empty"; fi
done
awk '
BEGIN {
  split("SYNOPSIS DESCRIPTION PARAMETER EXAMPLE INPUTS OUTPUTS NOTES LINK COMPONENT ROLE FUNCTIONALITY FORWARDHELPTARGETNAME FORWARDHELPCATEGORY REMOTEHELPRUNSPACE EXTERNALHELP", words, " ")
  for (i in words) known[words[i]] = 1
}
function report(message) { printf "%s: help: %s\n", file, message }
# The keyword of a line of PowerShell comment help, as PowerShell reads one: a dot and a word,
# then nothing, or a space and more text. ".SYNOPSIS" is one, and so is ".xlsx report", an
# unknown one that turns the help off; ".xlsx," is none.
function keyword(text,    word) {
  if (text !~ /^[ \t]*\.[A-Za-z0-9_]+([ \t]+[^ \t].*)?[ \t]*$/) return ""
  word = text
  sub(/^[ \t]*\./, "", word)
  sub(/[^A-Za-z0-9_].*$/, "", word)
  return word
}
function start() {
  file = FILENAME
  sh = (file ~ /\.sh$/); py = (file ~ /\.py$/)
  docstring = 0; argparse = 0
  in_header = 1; header_lines = 0; header_text = 0; header_code = 0; help_case = 0
  lead = 1; in_block = 0; block_open = 0; blocks = 0; blanks = 0
  help_block = 0; bad = ""; bad_line = 0; code = ""
}
# A comment line at the top of a .ps1, without its # (or a line of a <# #> block)
function comment(text,    word) {
  word = keyword(text)
  if (word == "") return
  if (toupper(word) == "SYNOPSIS") block_synopsis = 1
  else if (!(toupper(word) in known) && block_bad == "") { block_bad = word; block_bad_line = FNR }
}
function open_block() {
  if (block_open) return
  block_open = 1; blocks++; block_synopsis = 0; block_bad = ""; block_bad_line = 0
}
# PowerShell takes the first comment block with keywords, all of them known, as the help
function close_block() {
  if (!block_open) return
  block_open = 0; blanks = 0
  if (!block_synopsis || help_block) return
  if (block_bad == "") help_block = blocks
  else if (bad == "") { bad = block_bad; bad_line = block_bad_line }
}
function finish() {
  if (py) {
    if (!docstring) report("line 2 starts no docstring with text, which --help prints")
    if (!argparse) report("no description=__doc__ for argparse, so --help does not print the docstring")
    return
  }
  if (sh) {
    if (header_lines == 0) report("line 2 is blank, and --help prints the header from line 2 to the first blank line")
    else if (header_code) report("line " header_code " is code, yet --help prints it: the header runs from line 2 to the first blank line")
    else if (!header_text) report("the header that --help prints (line 2 to the first blank line) has no text")
    if (!help_case) report("no -h|--help case, so --help does not print the header")
    return
  }
  close_block()
  if (help_block) {
    if (help_block == blocks && tolower(code) ~ /^[ \t]*(function|filter)[ \t]/ && blanks < 2)
      report("a function follows the help after fewer than two blank lines, so -? shows the help of the function")
  } else if (bad != "") {
    report("line " bad_line " of the help starts with \"." bad "\", which PowerShell takes for an unknown help keyword, so -? shows no help")
  } else {
    report("no comment help with .SYNOPSIS at the top, so -? shows no help")
  }
}
FNR == 1 {
  if (NR > 1) finish()
  start()
}
{ sub(/\r$/, "") }
py {
  if (FNR == 1 && $0 !~ /^#!/) report("line 1 is not a #! line, so it does not run by name on Linux")
  if (FNR == 2 && $0 ~ /^"""/) docstring = ($0 ~ /^"""[ \t]*[^ \t"]/) ? 1 : 2
  if (FNR == 3 && docstring == 2 && $0 !~ /[^ \t"]/) docstring = 0
  if (index($0, "description=__doc__")) argparse = 1
  next
}
sh {
  if (FNR == 1) {
    if ($0 !~ /^#!/) report("line 1 is not a #! line, and --help prints the header from line 2")
  } else if (in_header) {
    if ($0 == "") in_header = 0
    else if ($0 ~ /^[ \t]+$/) header_lines++
    else {
      header_lines++
      if ($0 !~ /^#/) { if (!header_code) header_code = FNR }
      else if ($0 ~ /^#[ \t]*[^ \t]/) header_text = 1
    }
  }
  if ($0 !~ /^[ \t]*#/ && $0 ~ /(^|[ \t(|])-h[ \t]*[|)]/ && $0 ~ /(^|[ \t(|])--help[ \t]*[|)]/) help_case = 1
  next
}
!lead { next }
in_block {
  text = $0
  stop = index(text, "#>")
  if (stop) { text = substr(text, 1, stop - 1); in_block = 0 }
  comment(text)
  if (!in_block) close_block()
  next
}
/^[ \t]*$/ { close_block(); blanks++; next }
/^[ \t]*<#/ {
  close_block(); open_block()
  text = $0
  sub(/^[ \t]*<#/, "", text)
  stop = index(text, "#>")
  if (stop) { comment(substr(text, 1, stop - 1)); close_block() }
  else { comment(text); in_block = 1 }
  next
}
/^[ \t]*#/ {
  open_block()
  text = $0
  sub(/^[ \t]*#/, "", text)
  comment(text)
  next
}
{ close_block(); lead = 0; code = $0 }
END { if (NR > 0) finish() }
' "${scripts[@]}" >> "$tmp/problems"

################################################################################
# The README: its headings, the rows of the tables, the links to headings and the lists at the
# top, one record a line, separated by tabs (an empty field is written as -)
awk '
BEGIN {
  OFS = "\t"
  punct = "!\"#$%&\047()*+,./:;<=>?@[\\]^`{|}~"
}
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
function dash(s) { return s == "" ? "-" : s }
# The anchor GitHub gives a heading: lowercase, spaces as dashes, other punctuation left out
function slug(text,    s, i, c, out) {
  s = tolower(trim(text))
  out = ""
  for (i = 1; i <= length(s); i++) {
    c = substr(s, i, 1)
    if (c == " ") out = out "-"
    else if (!index(punct, c)) out = out c
  }
  return out
}
# Prints the targets of the links to headings, [text](#target), outside code spans
function links(text,    target) {
  gsub(/`[^`]*`/, "", text)
  while (match(text, /\]\(#[^)]*\)/)) {
    target = substr(text, RSTART + 3, RLENGTH - 4)
    print "link", NR, dash(target)
    text = substr(text, RSTART + RLENGTH)
  }
}
# The `name.sh` and `name.py` in text, separated by spaces
function names(text,    out) {
  out = ""
  while (match(text, /`[A-Za-z0-9_.-]+\.(sh|py)`/)) {
    out = out " " substr(text, RSTART + 1, RLENGTH - 2)
    text = substr(text, RSTART + RLENGTH)
  }
  return dash(substr(out, 2))
}
# The names between the text "from" and the end of the text "to" after it; ? when one is missing
function list(text, from, to,    i, j) {
  i = index(text, from)
  if (!i) return "?"
  text = substr(text, i + length(from))
  j = index(text, to)
  if (!j) return "?"
  return names(substr(text, 1, j - 1 + length(to)))
}
{ sub(/\r$/, "") }
fence != "" {
  if ($0 ~ /^[ ]*[`~]+[ \t]*$/) {
    run = $0
    gsub(/[ \t]/, "", run)
    if (substr(run, 1, 1) == substr(fence, 1, 1) && length(run) >= length(fence)) fence = ""
  }
  next
}
/^[ ]?[ ]?[ ]?(```|~~~)/ {
  fence = $0
  sub(/^[ ]*/, "", fence)
  sub(/[^`~].*$/, "", fence)
  next
}
/^#[#]?[#]?[#]?[#]?[#]?[ \t]/ {
  match($0, /^#+/)
  level = RLENGTH
  text = substr($0, level + 1)
  sub(/[ \t]+#+[ \t]*$/, "", text)
  text = trim(text)
  s = slug(text)
  if (s in used) { i = 1; while ((s "-" i) in used) i++; s = s "-" i }
  used[s] = 1
  print "heading", NR, level, dash(text), dash(s)
  if (level == 2) { table = (text == "Which script does what"); intro_done = 1 }
  next
}
!intro_done {
  intro = intro " " $0
  if (index($0, "Each one except")) linux_line = NR
  if (index($0, "](setup):")) setup_line = NR
  if (index($0, "the machine and the network")) monitor_line = NR
}
table && /^\*\*/ {
  if ($0 ~ /^\*\*\[`[^`]+\/`\]/) {
    folder = $0
    sub(/^\*\*\[`/, "", folder)
    sub(/\/`\].*$/, "", folder)
  } else if ($0 ~ /^\*\*This folder\*\*/) {
    folder = "."
  } else {
    folder = ""
    print "bad", NR, "a bold line among the tables that names no folder, as **[`git/`](git): ...** and **This folder** do"
  }
}
table && /^\|/ {
  n = split($0, cell, "|")
  last = (trim(cell[n]) == "" ? n - 1 : n)
  if (trim(cell[2]) == "Script" || $0 ~ /^\|[ \t:|-]+$/) next
  if (!match(cell[2], /\[`[^`]+`\]\(#[^)]*\)/)) {
    print "bad", NR, "a row whose first cell is no [`name`](#namesh) link"
    next
  }
  m = substr(cell[2], RSTART, RLENGTH)
  name = m
  sub(/^\[`/, "", name)
  sub(/`\].*$/, "", name)
  anchor = m
  sub(/^.*\(#/, "", anchor)
  sub(/\)$/, "", anchor)
  if (folder == "") print "bad", NR, "a row under no heading of a folder"
  else print "row", NR, folder, name, dash(anchor), dash(trim(cell[last]))
  for (i = 3; i <= last; i++) links(cell[i])
  next
}
{ links($0) }
END {
  print "intro", (linux_line ? linux_line : 1), "linux", list(intro, "Each one except", "also comes as a PowerShell")
  print "intro", (setup_line ? setup_line : 1), "setup", list(intro, "are in [`setup/`](setup):", "`. ")
  print "intro", (monitor_line ? monitor_line : 1), "monitor", list(intro, "the machine and the network (", ") in [`monitor/`](monitor)")
}
' README.md > "$tmp/readme"

declare -A row_count=() row_line=() row_lines=() row_folder=() row_anchor=() row_win=()
declare -A sec_count=() sec_line=() sec_slug=() slugs=()
links=()
intro_lists=()
while IFS=$'\t' read -r kind line a b c d; do
  case $kind in
    heading)  # a: level, b: text, c: anchor
      slugs[$c]=1
      if [ "$a" = 2 ] && [[ $b == *.sh || $b == *.py ]]; then  # by name.sh or name.py
        sec_count[$b]=$((${sec_count[$b]:-0} + 1))
        if [ -z "${sec_slug[$b]:-}" ]; then
          sec_slug[$b]=$c
          sec_line[$b]=$line
        fi
      fi
      ;;
    row)  # a: folder, b: name, c: anchor, d: Windows column
      row_count[$b]=$((${row_count[$b]:-0} + 1))
      row_lines[$b]="${row_lines[$b]:+${row_lines[$b]}, }$line"
      if [ -z "${row_line[$b]:-}" ]; then
        row_line[$b]=$line
        row_folder[$b]=$a
        row_anchor[$b]=$c
        row_win[$b]=$d
      fi
      case $d in
        yes | no | "over ssh" | with\ *) ;;
        *) problem "README.md:$line" "README row" "\"$d\" in the Windows column, which takes yes, over ssh, no or with ..." ;;
      esac
      ;;
    link) links+=("$line $a") ;;
    intro) intro_lists+=("$line $a $b") ;;
    bad) problem "README.md:$line" "README row" "$a" ;;
  esac
done < "$tmp/readme"

################################################################################
# Each script: its twin, its row and section in the README, and its name
for key in "${keys[@]}"; do
  dir=${key%/*}
  name=${key##*/}
  shown=${key#./}
  sh=${has_sh[$key]:-}
  ps1=${has_ps1[$key]:-}
  py=${has_py[$key]:-}
  section=$name.sh
  if [ -n "$sh" ]; then main=$shown.sh; elif [ -n "$ps1" ]; then main=$shown.ps1; else main=$shown.py section=$name.py; fi
  if [ "$dir" = . ]; then where="this folder"; else where="$dir/"; fi

  if [ -n "$ps1" ] && [ -z "$sh" ]; then problem "$shown.ps1" twins "no $name.sh next to it"; fi
  if [ -n "$py" ] && [ -n "$sh$ps1" ]; then problem "$shown.py" twins "a .py runs on Linux and on Windows, yet a .sh or a .ps1 of the same name is next to it"; fi

  rows=${row_count[$name]:-0}
  win=${row_win[$name]:-}
  if [ "$rows" -eq 0 ]; then
    problem "$main" "README row" "none in the table of $where"
  else
    if [ "$rows" -gt 1 ]; then problem "$main" "README row" "$rows rows, lines ${row_lines[$name]}"; fi
    if [ "${row_folder[$name]}" != "$dir" ]; then
      if [ "${row_folder[$name]}" = . ]; then other="this folder"; else other="${row_folder[$name]}/"; fi
      problem "$main" "README row" "line ${row_line[$name]} is in the table of $other, not of $where"
    fi
  fi
  if [ -n "$sh" ] && [ -z "$ps1" ]; then
    case $win in
      yes | "over ssh") problem "$main" twins "no $name.ps1 next to it, though its README row (line ${row_line[$name]}) says \"$win\" in the Windows column" ;;
      "") problem "$main" twins "no $name.ps1 next to it, and no README row says it has none" ;;
    esac
  elif [ -n "$sh" ]; then
    case $win in
      no | with\ *) problem "$shown.ps1" twins "it exists, though the README row of $name.sh (line ${row_line[$name]}) says \"$win\" in the Windows column" ;;
    esac
  fi

  sections=${sec_count[$section]:-0}
  if [ "$sections" -eq 0 ]; then
    problem "$main" "README section" "no \"## $section\" section"
  elif [ "$sections" -gt 1 ]; then
    problem "$main" "README section" "$sections \"## $section\" sections"
  fi
  if [ "$rows" -gt 0 ] && [ "$sections" -gt 0 ] && [ "${row_anchor[$name]}" != "${sec_slug[$section]}" ]; then
    problem "$main" "README row" "line ${row_line[$name]} links to #${row_anchor[$name]}, but the section is #${sec_slug[$section]}"
  fi

  # The README: "A new script in git/ starts with git_, one in r/ with r_ and one in pdf/
  # with pdf_", and git_*.sh, r_*.sh and pdf_*.sh are there
  case $dir in
    git | r | pdf)
      case $name in
        "${dir}_"*) ;;
        *) problem "$main" names "a script in $dir/ starts with ${dir}_" ;;
      esac
      ;;
  esac
  for prefix in git r pdf; do
    case $name in
      "${prefix}_"*) if [ "$dir" != "$prefix" ]; then problem "$main" names "a script that starts with ${prefix}_ belongs in $prefix/"; fi ;;
    esac
  done
done

mapfile -t all_names < <(printf '%s\n' "${!dirs_of[@]}" | LC_ALL=C sort)
for name in "${all_names[@]}"; do
  [ -n "$name" ] || continue
  read -r -a folders_of_name <<< "${dirs_of[$name]}"
  if [ "${#folders_of_name[@]}" -gt 1 ]; then
    problem "$name.sh" names "it is in ${#folders_of_name[@]} folders (${folders_of_name[*]}), but on the PATH and in the README a name is used once"
  fi
done

################################################################################
# The README: rows and sections of scripts that do not exist, and links that find no heading
if [ "${#row_count[@]}" -gt 0 ]; then
  mapfile -t row_names < <(printf '%s\n' "${!row_count[@]}" | LC_ALL=C sort)
  for name in "${row_names[@]}"; do
    if [ -z "${dirs_of[$name]:-}" ]; then
      problem "README.md:${row_line[$name]}" "README row" "names $name, but there is no $name.sh, $name.ps1 or $name.py"
    fi
  done
fi
if [ "${#sec_count[@]}" -gt 0 ]; then
  mapfile -t section_names < <(printf '%s\n' "${!sec_count[@]}" | LC_ALL=C sort)
  for section in "${section_names[@]}"; do
    if [ -z "${dirs_of[${section%.*}]:-}" ]; then
      problem "README.md:${sec_line[$section]}" "README section" "\"## $section\" is about a script that does not exist"
    fi
  done
fi
for entry in "${links[@]}"; do
  line=${entry%% *}
  target=${entry#* }
  if [ -z "${slugs[$target]:-}" ]; then problem "README.md:$line" "README link" "#$target finds no heading"; fi
done

# The lists at the top of the README
declare -A in_list=()
for entry in "${intro_lists[@]}"; do
  read -r line list listed <<< "$entry"
  case $list in
    linux) what="the scripts without a .ps1" ;;
    *) what="the scripts in $list/" ;;
  esac
  if [ "$listed" = "?" ]; then
    note "the list of $what at the top of the README, which was not found"
    continue
  fi
  in_list=()
  if [ "$listed" != "-" ]; then
    read -r -a listed_names <<< "$listed"
    for n in "${listed_names[@]}"; do in_list[$n]=1; done
  fi
  for key in "${keys[@]}"; do
    ext="sh"
    if [ -z "${has_sh[$key]:-}" ]; then ext="py"; fi
    [ -n "${has_sh[$key]:-}${has_py[$key]:-}" ] || continue
    case $list in
      linux) [ "$ext" = sh ] && [ -z "${has_ps1[$key]:-}" ] || continue ;;
      *) [ "${key%/*}" = "$list" ] || continue ;;
    esac
    n=${key##*/}.$ext
    if [ -n "${in_list[$n]:-}" ]; then
      unset "in_list[$n]"
    else
      problem "${key#./}.$ext" "README intro" "not in the list of $what (README.md:$line)"
    fi
  done
  for n in "${!in_list[@]}"; do
    problem "README.md:$line" "README intro" "the list of $what names $n, which is not one of them"
  done
done

################################################################################
# setup/path_add puts every folder with scripts on the PATH, but setup/
declare -A script_folders=()
for key in "${keys[@]}"; do
  case ${key%/*} in . | setup) ;; *) script_folders[${key%/*}]=1 ;; esac
done
check_path() {  # check_path FILE FOLDER...: the folders FILE puts on the PATH
  local file=$1 folder
  shift
  local -A listed=()
  for folder in "$@"; do listed[$folder]=1; done
  for folder in "${!script_folders[@]}"; do
    if [ -z "${listed[$folder]:-}" ]; then problem "$file" PATH "does not put $folder/ on the PATH, though it holds scripts"; fi
  done
  for folder in "$@"; do
    if [ -z "${script_folders[$folder]:-}" ]; then problem "$file" PATH "puts $folder/ on the PATH, which holds no scripts"; fi
  done
}
if [ -f setup/path_add.sh ]; then
  folders=$(tr -d '\r' < setup/path_add.sh | sed -n 's/^[[:space:]]*for sub in \(.*\); do.*/\1/p' | head -n 1)
  if [ -n "$folders" ]; then
    read -r -a path_folders <<< "$folders"
    check_path setup/path_add.sh "${path_folders[@]}"
  else
    note "the folders of setup/path_add.sh, which has no line: for sub in ...; do"
  fi
fi
if [ -f setup/path_add.ps1 ]; then
  folders=$(tr -d '\r' < setup/path_add.ps1 | sed -n 's/^[[:space:]]*foreach (\$sub in \(.*\)) {.*/\1/p' | head -n 1 | tr -d "',")
  if [ -n "$folders" ]; then
    read -r -a path_folders <<< "$folders"
    check_path setup/path_add.ps1 "${path_folders[@]}"
  else
    note "the folders of setup/path_add.ps1, which has no line: foreach (\$sub in ...) {"
  fi
fi

################################################################################
# Summary
cat "$tmp/notes"
count=$(wc -l < "$tmp/problems")
count=$((count))
if [ "$count" -gt 0 ]; then
  LC_ALL=C sort -s -t: -k1,1 -k2,2n "$tmp/problems"
  echo
  if [ "$count" -eq 1 ]; then echo "1 problem"; else echo "$count problems"; fi
  exit 1
fi
echo "The ${#scripts[@]} scripts follow the rules: ${#has_sh[@]} .sh, ${#has_ps1[@]} .ps1 and ${#has_py[@]} .py"
