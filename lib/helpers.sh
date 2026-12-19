# shellcheck shell=bash
# The functions that several scripts of this folder share. The scripts load this
# file (it is not run by itself, and it is not on the PATH, like setup/), so a
# change here changes every script that uses the function.
# For ShellCheck a name is one variable in this file and in the scripts, also when it is local: an
# array here gets a name that no script uses for a number or a text.

# colors on a terminal, not in a file or the mail of cron
# shellcheck disable=SC2034 # used by the scripts that load this file
if [ -t 1 ]; then
  red=$'\e[31m'; yellow=$'\e[33m'; green=$'\e[32m'; grey=$'\e[90m'; bold=$'\e[1m'; reset=$'\e[0m'
else
  red=''; yellow=''; green=''; grey=''; bold=''; reset=''
fi

# jq for Windows, as Git Bash finds it, ends its lines with \r\n unless it gets -b
if [[ "$OSTYPE" =~ ^(msys|cygwin) ]] && command -v jq > /dev/null; then
  jq() { command jq -b "$@"; }
fi

# a line of 80 # characters, between the parts of what a script shows
# (the repositories, packages, machines or steps)
separator() { printf '#%.0s' {1..80}; printf '\n'; }

# the title of one part of what a script shows (a repository, package, machine or step, or
# the summary at the end), with a line of # above it
banner() { separator; printf '%s\n' "$1"; }

# a number of seconds as minutes and seconds, such as 3m07s
duration() { printf '%dm%02ds' $(($1 / 60)) $(($1 % 60)); }

# a size in bytes in the unit that fits it, in steps of 1024: 812 B, 85 KB, 4.8 MB, 1.2 GB
size_text() {
  local unit=MB tenths
  if [ "$1" -lt 1024 ]; then echo "$1 B"; return; fi
  if [ "$1" -lt 1048576 ]; then echo "$((($1 + 512) / 1024)) KB"; return; fi
  tenths=$((($1 * 10 + 524288) / 1048576))
  if [ "$1" -ge 1073741824 ]; then unit=GB; tenths=$((($1 * 10 + 536870912) / 1073741824)); fi
  echo "$((tenths / 10)).$((tenths % 10)) $unit"
}

# the bytes of the files in a folder and the folders inside it; nothing when there is no such
# folder
folder_bytes() {
  [ -d "$1" ] || return 1
  find "$1" -type f -printf '%s\n' 2> /dev/null | awk '{ bytes += $1 } END { printf "%.0f\n", bytes }'
}

# a number with its word, in the plural unless the number is 1: 1 commit, 2 commits; for a
# word that ends in y, 1 repository, 2 repositories; for one that ends in s, x, z, ch or sh,
# 1 branch, 2 branches
count() {
  if [ "$1" -eq 1 ]; then echo "1 $2"
  elif [[ $2 == *[^aeiou]y ]]; then echo "$1 ${2%y}ies"
  elif [[ $2 == *[sxz] || $2 == *[cs]h ]]; then echo "$1 ${2}es"
  else echo "$1 ${2}s"; fi
}

# a number in a table, right-aligned in $2 characters, and in the color $3 unless it is 0
number() {
  if [ "$1" -gt 0 ]; then printf '%s%*d%s' "$3" "$2" "$1" "$reset"; else printf '%*d' "$2" "$1"; fi
}

# the table at the end of a script that works through several things, such as repositories:
# how many there were, how many succeeded, how many failed (they make the exit code 1), and
# for how many nothing was done, as there was nothing to do. A fifth argument is the title for
# the ones that succeeded, such as "would push" in a dry run; a sixth the title of the last
# column, "nothing to do" in a dry run unless one is given.
# r_prepare_all.sh sets TOTALS_FILE, to read the numbers of the scripts it runs
totals() {  # repositories, succeeded, failed, nothing done, [title of the second], [of the last]
  local second=${5:-succeeded} last='nothing done'
  [ -n "${5:-}" ] && last=${6:-nothing to do}
  printf '  %s%s   %s   failed   %s%s\n' "$grey" "$1" "$second" "$last" "$reset"
  # each number ends where its title ends
  printf '  %*d   %s   %s   %*d\n' ${#1} $(($2 + $3 + $4)) \
    "$(number "$2" ${#second} "$green")" "$(number "$3" 6 "$red")" ${#last} "$4"
  if [ -n "${TOTALS_FILE:-}" ]; then echo "$2 $3 $4" > "$TOTALS_FILE"; fi
}

# asks a question; anything but y or yes is no
yes_no() {
  local answer
  read -r -p "$1 [y/N]: " answer
  [[ "$answer" =~ ^[Yy]([Ee][Ss])?$ ]]
}

# asks for the folder until one that exists is given, into the variable root (Tab
# completes paths, ~ works, an empty answer quits); the question can be given, such as
# "Folder to clone into"
ask_folder() {
  while [ ! -d "$root" ]; do
    echo "Folder not found: $root"
    read -e -r -p "${1:-Folder with the repositories} (empty to quit): " root || exit 1
    [ -z "$root" ] && exit 1
    root="${root/#\~/$HOME}"
  done
}

# whether a repository or package is one of those asked for: always when none were named
# (the array only is empty), otherwise when one of the names given here (such as a
# package's name and its folder's) is one of them
# shellcheck disable=SC2154 # only is set by the script that loads this file
wanted() {
  local want name
  [ ${#only[@]} -eq 0 ] && return 0
  for want in "${only[@]}"; do
    for name in "$@"; do
      [ "$want" = "$name" ] && return 0
    done
  done
  return 1
}

# the part of a path inside the folder root, as rwf/rwf; the folder's own name when the
# path is that folder itself (when the folder given is a package)
relative() {
  if [ "$1" = "$root" ]; then basename "$1"; else printf '%s\n' "${1#"$root"/}"; fi
}

# the top folder of the repository that a folder is in, or the folder itself when it is in
# none. Not --show-toplevel: in Git Bash that gives C:/..., which relative cannot shorten
top_of() { (cd "$1" && cd "./$(git rev-parse --show-cdup 2> /dev/null)" && pwd); }

# the DESCRIPTION files of the R packages in a folder, one per line and sorted: three
# levels deep at most, and not inside .git, renv, venv, .venv, node_modules or *.Rcheck
package_files() {
  find "$1" -maxdepth 3 \
    \( -name .git -o -name '*.Rcheck' -o -name renv -o -name venv -o -name .venv -o -name node_modules \) -prune \
    -o -name DESCRIPTION -type f -print | sort
}

# the name of an R package: the Package field of its DESCRIPTION file, without the \r
# of a file saved on Windows
package_name() {
  awk -F': *' '$1 == "Package" { sub(/[ \t\r]+$/, "", $2); print $2; exit }' "$1"
}

# whether an R package (its folder) is documented with roxygen: its DESCRIPTION names the
# roxygen2 version, or its NAMESPACE or a help page says roxygen2 wrote it
uses_roxygen() {
  grep -qE '^(RoxygenNote|Config/roxygen2/version):' "$1/DESCRIPTION" ||
    grep -qs 'Generated by roxygen2' "$1/NAMESPACE" "$1"/man/*.Rd
}

# the folder that the pkgdown website of an R package (its folder) is built into: the
# destination in its pkgdown configuration, where pkgdown looks for it, relative to the
# package, or docs. Nothing, and 1, for a package without a pkgdown configuration
pkgdown_site() {
  local file destination
  for file in _pkgdown.yml _pkgdown.yaml pkgdown/_pkgdown.yml pkgdown/_pkgdown.yaml inst/_pkgdown.yml; do
    [ -f "$1/$file" ] || continue
    destination=$(awk -F': *' '$1 == "destination" { gsub(/["'\'']/, "", $2); print $2; exit }' "$1/$file")
    (cd "$1" && realpath -m "${destination:-docs}")
    return
  done
  return 1
}

# offers to install the programs a script needs, when they are missing.
# Each argument is program:package:what it is for. It only asks (never installs
# by itself), only once, and only where apt exists; with no, the script goes on
# and shows what it can.
check_packages() {
  local entry program package purpose answer to_install=() missing_lines=()
  for entry in "$@"; do
    IFS=: read -r program package purpose <<< "$entry"
    if ! command -v "$program" > /dev/null; then
      to_install+=("$package")
      missing_lines+=("$(printf '%-14s %-26s package %s' "$program" "($purpose)" "$package")")
    fi
  done
  [ ${#to_install[@]} -eq 0 ] && return 0
  echo "Missing:"
  printf '  %s\n' "${missing_lines[@]}"
  if command -v apt-get > /dev/null && [ -t 0 ]; then
    read -r -p "Install them now with sudo apt install ${to_install[*]}? [y/N]: " answer
    if [[ "$answer" =~ ^[Yy]([Ee][Ss])?$ ]]; then
      sudo apt install -y "${to_install[@]}"
    fi
  else
    echo "Install them with the package manager of this system: ${to_install[*]}"
  fi
}

# runs a function once for each of the arguments, 8 at a time, each in the background,
# and waits for all of them. What runs at the same time writes to files: printed, the
# output of several would be mixed
in_parallel() {
  local fn=$1 arg
  shift
  for arg in "$@"; do
    while [ "$(jobs -rp | wc -l)" -ge 8 ]; do sleep 0.1; done
    "$fn" "$arg" &
  done
  wait
}

# in_parallel for a script that shows what it finds as it goes: WORK runs in the background for
# each of the arguments, up to 8 at a time, and SHOW in this shell, in the order of the
# arguments, for each as soon as its WORK has ended. WORK leaves what it found in files, and SHOW
# reads, counts and prints it. The twin of Invoke-Parallel in helpers.ps1
in_order() {  # WORK SHOW argument ...
  local work=$1 show=$2 next=0 i
  shift 2
  local args=("$@") pids=()
  for ((i = 0; i < ${#args[@]}; i++)); do
    while [ $next -lt ${#args[@]} ] && [ $((next - i)) -lt 8 ]; do
      "$work" "${args[next]}" &
      pids[next]=$!
      next=$((next + 1))
    done
    wait "${pids[i]}"
    "$show" "${args[i]}"
  done
}

# fetches the repositories whose folders are given, 8 at a time and without asking
# anything; then, one at a time, those that needed a password, a passphrase or a new
# host key, where ssh and git can ask as usual, and the worktrees of one repository that
# were in each other's way. Options of git fetch, such as --prune, come before the folders.
# fetch_result then tells how each went. On a terminal, a line says what is going on meanwhile
fetch_folders=(); fetch_failed=(); fetch_says=(); fetch_options=()
fetch_all() {
  local i tmp indices=()
  fetch_options=()
  while [[ "${1:-}" == -* ]]; do fetch_options+=("$1"); shift; done
  fetch_folders=("$@"); fetch_failed=(); fetch_says=()
  [ $# -eq 0 ] && return 0
  tmp=$(mktemp -d) || return 1
  _fetch_into=$tmp
  for ((i = 0; i < $#; i++)); do indices+=("$i"); done
  [ -t 2 ] && printf 'Fetching %s ...' "$(count "$#" repository)" >&2
  in_parallel _fetch_quietly "${indices[@]}"
  [ -t 2 ] && printf '\r\033[K' >&2
  for ((i = 0; i < $#; i++)); do
    if [ -e "$tmp/$i.failed" ] &&
       grep -qE 'cannot lock ref|Permission denied|Host key verification failed|terminal prompts disabled|could not read (Username|Password)' "$tmp/$i"; then
      # again, on its own, where ssh or git can ask
      git -C "${fetch_folders[i]}" fetch -q "${fetch_options[@]}" 2> "$tmp/$i" && rm -f "$tmp/$i.failed"
    fi
    fetch_says[i]=$(cat "$tmp/$i")
    [ -e "$tmp/$i.failed" ] && fetch_failed[i]=1
  done
  rm -rf "$tmp"
}

# in the background for fetch_all: the fetch of one repository, asking nothing, also not in a
# window of the Git Credential Manager
_fetch_quietly() {
  GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh} -o BatchMode=yes" \
    git -C "${fetch_folders[$1]}" fetch -q "${fetch_options[@]}" 2> "$_fetch_into/$1" || : > "$_fetch_into/$1.failed"
}

# how fetch_all went for a folder: sets fetched (1, or 0 when the fetch failed or the
# folder was not given) and fetch_said (what git printed: errors, warnings)
# shellcheck disable=SC2034 # fetched and fetch_said are for the scripts
fetch_result() {
  local i
  fetched=0; fetch_said="not fetched"
  for i in "${!fetch_folders[@]}"; do
    [ "${fetch_folders[$i]}" = "$1" ] || continue
    fetch_said=${fetch_says[$i]}
    [ -n "${fetch_failed[$i]:-}" ] || fetched=1
    return 0
  done
}

# whether a folder of a git repository, or the whole repository, has files in Git LFS: files whose
# filter attribute, from the .gitattributes files of the repository, is lfs
uses_lfs() { [ -n "$(git -C "$1" ls-files ':(attr:filter=lfs)' 2> /dev/null)" ]; }

# the token for GitHub: GITHUB_TOKEN, else the GitHub CLI's when it is logged in (gh auth
# login); nothing without either
github_token() {
  if [ -n "${GITHUB_TOKEN:-}" ]; then
    printf '%s\n' "$GITHUB_TOKEN"
  elif command -v gh > /dev/null; then
    gh auth token 2> /dev/null
  fi
}

# asks GitHub for https://api.github.com/$1 and puts the answer in $answer. Returns 0; 4 when
# GitHub has no such thing; or 1, with the reason in $api_error. After a token GitHub
# refuses, its limit of requests, or when it cannot be reached, the questions that follow are
# not asked. A fault of GitHub's (500 and up) or of the connection is tried again twice, here
# and not with the --retry of curl, which prints the answers of all the tries one after the
# other.
# It sends the token that the script puts in token, as token=$(github_token): curl gets it on
# its standard input, so that it is not in the list of processes, which others can see.
# Needs curl and jq. Not for a $( ), which would lose $answer and $api_error
token=""; api_error=""; api_stop=0
api() {
  local code try said config
  config=('header = "Accept: application/vnd.github+json"' 'header = "X-GitHub-Api-Version: 2022-11-28"')
  [ -n "$token" ] && config+=("header = \"Authorization: Bearer $token\"")
  answer=""
  [ $api_stop -eq 1 ] && return 1
  for try in 1 2 3; do
    # two lines follow the answer: why GitHub could not be reached (curl before 7.75 cannot
    # tell, and complains about it), and the code of the answer
    if answer=$(printf '%s\n' "${config[@]}" |
                curl -sL --compressed --max-time 30 --config - -w '\n%{errormsg}\n%{http_code}' \
                  "https://api.github.com/$1" 2> /dev/null); then
      code=${answer##*$'\n'}
    else
      code=000
    fi
    answer=${answer%$'\n'*}; said=${answer##*$'\n'}; answer=${answer%$'\n'*}
    [[ "$code" == [05]* && $try -lt 3 ]] || break
    sleep 3
  done
  case "$code" in
    200) return 0 ;;
    404) answer=""; return 4 ;;
    000) api_error="GitHub could not be reached${said:+: $said}"; api_stop=1 ;;
    401) api_error="GitHub did not accept the token (GITHUB_TOKEN, or the GitHub CLI's: gh auth login)"; api_stop=1 ;;
    *)
      said=$(jq -r '.message // empty' <<< "$answer" 2> /dev/null)
      if [[ "$code" == 4* && "$said" == *"rate limit"* ]]; then
        api_error="GitHub's limit of requests an hour was reached"
        [ -z "$token" ] && api_error+=" (60 without a token: gh auth login, or GITHUB_TOKEN)"
        api_stop=1
      else
        api_error="GitHub answered $code${said:+: $said}"
      fi ;;
  esac
  answer=""
  return 1
}

# a value as a part of an address that api asks for (a branch such as feature/x)
uri() { jq -rn --arg value "$1" '$value | @uri'; }

# text padded with spaces to a width, by characters (printf pads by bytes, which is wrong for
# Greek names): on the right, or on the left when the third argument is r; with last as the
# fourth, a text that is aligned left is not padded (the last column of a table)
pad() {
  local fill
  printf -v fill '%*s' "$(($2 > ${#1} ? $2 - ${#1} : 0))" ''
  if [ "${3:-}" = r ]; then printf '%s%s' "$fill" "$1"
  elif [ "${4:-}" = last ]; then printf '%s' "$1"
  else printf '%s%s' "$1" "$fill"; fi
}

# a cell of a table: the text padded to the width (see pad; the fourth argument is r for
# right-aligned), then in the color, which is one of the variables above, such as $red
cell() { printf '%s' "$3"; pad "$1" "$2" "${4:-}"; printf '%s' "$reset"; }

# the arguments as one list, such as a, b, c
join_list() { local text='' item; for item in "$@"; do text+="${text:+, }$item"; done; printf '%s' "$text"; }

# whether the argument is a whole number: digits only
is_number() { [[ "$1" =~ ^[0-9]+$ ]]; }

# the names of the files with an ending, such as pdf (in small or capital letters), directly in a
# folder (not those in the folders inside it; a link to a file counts, not one to a folder), one
# per line, sorted by letter code. Tests for find can follow the folder: ! -type l leaves out the
# links, ! -iname '*_x.pdf' the files that end so
file_names() {  # ending, folder, [tests]
  find "$2" -maxdepth 1 \( -type f -o -type l \) ! -xtype d -iname "*.$1" "${@:3}" -printf '%f\n' | LC_ALL=C sort
}
pdf_names() { file_names pdf "$@"; }

# the number of pages of a PDF, which pdfinfo tells; nothing when it cannot read it
page_count() { pdfinfo "$1" 2> /dev/null | awk '/^Pages:/ { print $2; exit }'; }

# why pdfinfo cannot read a PDF, with the name the message gives it
pdf_problem() {  # file, name
  if pdfinfo "$1" 2>&1 | grep -q 'Incorrect password'; then echo "'$2' needs a password to open."; else echo "pdfinfo cannot read '$2' as a PDF."; fi
}

# a folder without the slashes at its end (but / stays)
no_slash() {
  local path=$1
  while [[ ${#path} -gt 1 && "$path" == */ ]]; do path=${path%/}; done
  printf '%s\n' "$path"
}

# a path made of a folder and a name, without a second slash after a folder such as /; without a
# folder it is the name
join_name() {
  case "$1" in
    '') printf '%s\n' "$2" ;;
    */) printf '%s\n' "$1$2" ;;
    *)  printf '%s\n' "$1/$2" ;;
  esac
}

# the path of a file with the name $2 next to the file $1; in the current folder it is the name
beside() {
  local folder
  folder=$(dirname -- "$1")
  [ "$folder" = . ] && folder=''
  join_name "$folder" "$2"
}

# the outputs of a script (in the array outputs) that are there already: lists them and asks
# whether to replace them, unless yes is 1, which it is after a y. $1 can be the question and $2
# what is said after a no. Ends the script after a no, and without a terminal, where nothing can
# be asked
ask_replace() {
  local output exists=()
  [ "$yes" -eq 1 ] && return 0
  for output in "${outputs[@]}"; do [ -e "$output" ] && exists+=("$output"); done
  [ ${#exists[@]} -eq 0 ] && return 0
  echo "Already there:"
  printf '  %s\n' "${exists[@]}"
  if [ ! -t 0 ]; then
    echo "Not a terminal, so nothing can be asked: add --yes to replace them"; exit 1
  fi
  yes_no "${1:-Replace $(count "${#exists[@]}" file)?}" || { echo "${2:-Nothing was changed}"; exit 0; }
  yes=1
}

# Four functions for the scripts that compare two files, or the files with the same name in two
# folders (pdf_compare.sh and xlsx_compare.sh), which call them in this order. The script sets
# before_arg and after_arg, and output_arg, the output, which may be empty.

# whether before_arg and after_arg are two files or two folders: into folders (0 or 1), and the
# folders lose the slashes at their end. $1 is what the files are called, such as PDF files. Ends
# the script when one is not there, or when they are a file and a folder
check_sides() {
  local path
  for path in "$before_arg" "$after_arg"; do
    if [ ! -e "$path" ]; then echo "Error: '$path' not found."; exit 1; fi
  done
  if [ -d "$before_arg" ] && [ -d "$after_arg" ]; then
    folders=1; before_arg=$(no_slash "$before_arg"); after_arg=$(no_slash "$after_arg")
  elif [ -f "$before_arg" ] && [ -f "$after_arg" ]; then
    folders=0
  else
    echo "Error: give two $1 or two folders."; exit 1
  fi
}

# the name of the output of a pair, from its second file ($2): _compare before the ending ($1),
# as report_compare.pdf
_compare_name() {
  local name
  name=$(basename -- "$2")
  [[ "${name,,}" == *".$1" ]] && name=${name:0:${#name}-${#1}-1}
  printf '%s\n' "${name}_compare.$1"
}

# what is compared, into arrays with one entry for each pair: the files in befores and afters,
# what the pair is called in pair_titles, and its output in outputs. $1 is the ending of the files,
# such as pdf, and $2 what one is called, such as PDF. For two files the output is
# NAME_compare.pdf next to the second one, or output_arg; a folder there (or what ends in /) gets
# NAME_compare.pdf. Two folders are paired by the names of their files: the outputs go into the
# folder outdir, which is output_arg, or the folder compare in the second folder, and the names
# found in one folder only into only_before and only_after. Ends the script when no file has the
# same name in both folders
# shellcheck disable=SC2154 # output_arg is set by the script that loads this file
pair_up() {
  local name names_before names_after
  befores=(); afters=(); outputs=(); pair_titles=(); only_before=(); only_after=(); outdir=''
  if [ "$folders" -eq 0 ]; then
    befores=("$before_arg"); afters=("$after_arg")
    name=$(_compare_name "$1" "$after_arg")
    if [ -z "$output_arg" ]; then
      outputs=("$(beside "$after_arg" "$name")")
    elif [[ -d "$output_arg" || "$output_arg" == */ ]]; then
      outputs=("$(join_name "$output_arg" "$name")")
    else
      outputs=("$output_arg")
    fi
    name=$(basename -- "$after_arg")
    pair_titles=("$name")
    [ "$(basename -- "$before_arg")" = "$name" ] || pair_titles=("$(basename -- "$before_arg") -> $name")
    return 0
  fi
  # without the ~$ files that Excel keeps next to an open workbook
  names_before=$(file_names "$1" "$before_arg" ! -name '~$*')
  names_after=$(file_names "$1" "$after_arg" ! -name '~$*')
  outdir=$(no_slash "${output_arg:-$(join_name "$after_arg" compare)}")
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    if grep -qxF -- "$name" <<< "$names_after"; then
      befores+=("$(join_name "$before_arg" "$name")"); afters+=("$(join_name "$after_arg" "$name")")
      outputs+=("$(join_name "$outdir" "$(_compare_name "$1" "$name")")"); pair_titles+=("$name")
    else
      only_before+=("$name")
    fi
  done <<< "$names_before"
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    grep -qxF -- "$name" <<< "$names_before" || only_after+=("$name")
  done <<< "$names_after"
  [ ${#befores[@]} -gt 0 ] && return 0
  echo "No $2 has the same name in both folders."
  [ ${#only_before[@]} -gt 0 ] && echo "Only in $before_arg: ${only_before[*]}"
  [ ${#only_after[@]} -gt 0 ] && echo "Only in $after_arg: ${only_after[*]}"
  exit 1
}

# ends the script when an output of pair_up is one of the files that are compared, or when there
# is a file where the folder of the outputs should be
check_outputs() {
  local i
  for i in "${!outputs[@]}"; do
    if [ "${outputs[i]}" -ef "${befores[i]}" ] || [ "${outputs[i]}" -ef "${afters[i]}" ]; then
      echo "Error: the output '${outputs[i]}' is one of the files that are compared."; exit 1
    fi
  done
  if [ -n "$outdir" ] && [ -e "$outdir" ] && [ ! -d "$outdir" ]; then
    echo "Error: cannot write to '$outdir': it is not a folder."; exit 1
  fi
}

# compares the pairs of pair_up, each with the function $1 of the script. It gets the two files
# and the output, and leaves in the file $result the number of changes and whether it made an
# output (1 or 0), or returns 1 when it failed. Two folders get a banner for each pair, and at the
# end a Summary: the names of the files with and without changes (or what $2 calls them), of those
# in one folder only and of those that failed, and the table of totals. Returns 1 when one failed
# shellcheck disable=SC2154 # result is set by the script that loads this file
compare_pairs() {
  local i changed was_made made=0 nothing=0 width=$((${#2} + 11)) pairs_changed=() pairs_same=() pairs_failed=()
  for i in "${!befores[@]}"; do
    if [ "$folders" -eq 1 ]; then
      [ "$i" -gt 0 ] && echo
      banner "${bold}${pair_titles[i]}${reset}"
    fi
    if ! "$1" "${befores[i]}" "${afters[i]}" "${outputs[i]}"; then pairs_failed+=("${pair_titles[i]}"); continue; fi
    read -r changed was_made < "$result"
    if [ "$was_made" -eq 1 ]; then made=$((made + 1)); else nothing=$((nothing + 1)); fi
    if [ "$changed" -gt 0 ]; then pairs_changed+=("${pair_titles[i]}"); else pairs_same+=("${pair_titles[i]}"); fi
  done
  if [ "$folders" -eq 1 ]; then
    echo
    banner "${bold}Summary${reset}"
    _name_line "With $2" "${pairs_changed[@]}"
    _name_line "Without $2" "${pairs_same[@]}"
    _name_line "Only in before" "${only_before[@]}"
    _name_line "Only in after" "${only_after[@]}"
    [ ${#pairs_failed[@]} -gt 0 ] && printf '%s%s%s\n' "$red" "$(_name_line Failed "${pairs_failed[@]}")" "$reset"
    echo
    totals pairs $made ${#pairs_failed[@]} $nothing
  fi
  [ ${#pairs_failed[@]} -eq 0 ]
}

# for compare_pairs: a title, padded to its width, and the names after it; nothing without names
_name_line() {
  [ $# -eq 1 ] || printf '  %-*s%s\n' "$width" "$1:" "$(join_list "${@:2}")"
}

# the parts of a line of a list of machines (such as ~/.ssh/machines.txt) that matter for
# logging in (port, user, jump host, identity, -o settings), into login_args, and the machine,
# into destination. Left out are forwards (-L -R -D), which go into skipped_args, flags such as
# -N or -t, and a command after the machine. port_warning is the -P 5000 of a line that has
# one: -P is a tag for ~/.ssh/config, and the port is -p (-P is the port of scp)
# shellcheck disable=SC2034 # skipped_args and port_warning are for setup/ssh_setup_keys.sh
parse_line() {
  local words=() word value i=0
  read -r -a words <<< "$1"
  [ "${words[0]:-}" = ssh ] && words=("${words[@]:1}")
  login_args=(); skipped_args=(); destination=""; port_warning=""
  while [ $i -lt ${#words[@]} ]; do
    word=${words[$i]}; value=${words[$((i + 1))]:-}
    case "$word" in
      -[DLRWwOQS])           skipped_args+=("$word $value"); i=$((i + 2)) ;;
      -[DLRWwOQS]?*)         skipped_args+=("$word"); i=$((i + 1)) ;;
      -[BbcEeFIiJlmopP])
        [ "$word" = -P ] && is_number "$value" && port_warning="-P $value"
        login_args+=("$word" "$value"); i=$((i + 2)) ;;
      -[BbcEeFIiJlmopP]?*)   login_args+=("$word"); i=$((i + 1)) ;;
      -4|-6)                 login_args+=("$word"); i=$((i + 1)) ;;
      -*)                    i=$((i + 1)) ;;
      *)
        [ -n "$destination" ] && break
        destination=$word; i=$((i + 1)) ;;
    esac
  done
}

# the same for the words that name a machine on a command line, such as pi@192.168.2.17 or
# me@myhost.example.com -p 5000: user@host:port, as ssh_run_all.sh names the machines, is
# user@host -p port for ssh. Returns 1 when the words name no machine
parse_machine() {
  parse_line "$*"
  if [[ "$destination" =~ ^([^@]+@)?([^:@/]+):([0-9]+)$ ]]; then
    destination=${BASH_REMATCH[1]}${BASH_REMATCH[2]}
    login_args+=(-p "${BASH_REMATCH[3]}")
  fi
  [ -n "$destination" ]
}

# how ssh understands the machine in login_args and destination (ssh -G, so ~/.ssh/config
# applies): its user, host and port and its jump host (empty without one), into machine_user,
# machine_host, machine_port and machine_jump, and into machine_name user@host:port, with the
# jump host, as the same address behind two jump hosts is two machines. Returns 1 when ssh does
# not understand it
resolve_machine() {
  local settings key value
  machine_user=""; machine_host=""; machine_port=""; machine_jump=""; machine_name=""
  [ -n "$destination" ] && settings=$(ssh -G "${login_args[@]}" "$destination" 2> /dev/null) || return 1
  while read -r key value; do
    case "$key" in
      user)                   machine_user=$value ;;
      hostname)               machine_host=$value ;;
      port)                   machine_port=$value ;;
      proxyjump|proxycommand) [ "$value" = none ] || machine_jump=$value ;;
    esac
  done <<< "$settings"
  machine_name="$machine_user@$machine_host:$machine_port${machine_jump:+ via $machine_jump}"
}

# the machines of a list (a file; setup/ssh_setup_keys.sh says how to write it), each once, into
# arrays with one entry per machine: its line in m_lines, what resolve_machine says of it in
# m_names, m_users, m_hosts, m_ports and m_jumps, and the machine as it is written in
# m_destinations. Prints the lines that ssh does not understand
# shellcheck disable=SC2034 # each script uses some of the arrays
read_machines() {
  local line number=0
  local -A m_seen=()
  m_lines=(); m_names=(); m_users=(); m_hosts=(); m_ports=(); m_jumps=(); m_destinations=()
  while IFS= read -r line || [ -n "$line" ]; do
    number=$((number + 1))
    # without the spaces around it, and the \r of a file saved on Windows
    line=${line#"${line%%[![:space:]]*}"}; line=${line%"${line##*[![:space:]]}"}
    if [ -z "$line" ] || [ "${line:0:1}" = "#" ]; then continue; fi
    parse_line "$line"
    if ! resolve_machine; then
      echo "${yellow}line $number is not a machine ssh understands, skipped: $line${reset}"; continue
    fi
    [ -n "${m_seen[$machine_name]:-}" ] && continue
    m_seen[$machine_name]=1
    m_lines+=("$line"); m_names+=("$machine_name"); m_users+=("$machine_user"); m_hosts+=("$machine_host")
    m_ports+=("$machine_port"); m_jumps+=("$machine_jump"); m_destinations+=("$destination")
  done < "$1"
}

# the command that runs a script of this computer (a file) on another machine, with the
# arguments that follow it. The script is packed into one word of letters and digits that every
# shell passes on as it is (gzip, then base64), without the \r of a copy saved with Windows line
# ends; bash <(...) runs it there with the terminal still free for its questions, and for those
# of sudo. Each argument is in single quotes, a ' in it as '\''
remote_script() {
  local word
  printf "bash -c 'bash <(echo %s | base64 -d | gunzip) \"\$@\"' bash" \
    "$(tr -d '\r' < "$1" | gzip -9 | base64 | tr -d '\n')"
  for word in "${@:2}"; do printf " '%s'" "${word//\'/\'\\\'\'}"; done
}

# the last line of what a program said, which for ssh is the reason, without the \r that ends
# some of its messages, which a file or the mail of cron would show as ^M
last_line() { tr -d '\r' <<< "$1" | grep . | tail -n 1; }

# why ssh could not log in without asking anything, from what it said: in failure password,
# changed, unknown or unreachable, and in reason the words for the person who reads it
# shellcheck disable=SC2034 # failure and reason are for the script that loads this file
login_failure() {
  case "$1" in
    *"Permission denied"*|*"No more authentication methods"*)
      failure=password; reason="asks for a password" ;;
    *[Hh]"ost key for "*" has changed"*)
      failure=changed
      reason="its host key has changed: it has a new system, or another machine answers (if you know why, ssh-keygen -R its address forgets the old key)" ;;
    *"Host key verification failed"*)
      failure=unknown; reason="not known yet: log in once with ssh to confirm its fingerprint" ;;
    *)
      failure=unreachable; reason="cannot reach it: $(last_line "$1")" ;;
  esac
}

# runs a script of this computer on the machine in login_args and destination (see
# parse_machine), with the arguments that follow it. There is a terminal there when the input is
# one here, so that the script and sudo can ask there. Returns the exit code of the script, or
# 255, the code of ssh, when ssh could not log in or lost the connection
run_there() {
  local tty=-T
  [ -t 0 ] && tty=-t
  # LogLevel=ERROR leaves out "Connection to ... closed." at the end; MSYS_NO_PATHCONV keeps Git
  # Bash from turning a /tmp/... in the command into a path of Windows
  MSYS_NO_PATHCONV=1 ssh "$tty" -o ConnectTimeout=10 -o LogLevel=ERROR "${login_args[@]}" "$destination" \
    "$(remote_script "$@")"
}

# whether the script has a window of its own, which closes as soon as the script ends: it
# was started by a double-click (Run in Terminal in the file manager), so it began the
# session of its terminal, itself or through the sh -c that the file manager ran. A script
# run with sudo or over ssh can begin a session too, but its window stays open. Not when
# this file is loaded by hand into the shell of a terminal, which is interactive
own_window() {
  local session
  [[ $- != *i* ]] && [ -t 0 ] && [ -t 1 ] && [ -z "${SSH_CONNECTION:-}${SUDO_USER:-}" ] || return 1
  session=$(ps -o sid= -p $$ 2> /dev/null) || return 1
  session=${session//[[:space:]]/}
  [ "$session" = $$ ] ||
    { [ "$session" = "$PPID" ] && [[ $(ps -o args= -p "$PPID" 2> /dev/null) == *sh\ -c\ * ]]; }
}

# Started by a double-click, the script runs again as a child, and its window waits for
# Enter after it, so that what it did can be read: when it ends well or with an error, but
# not after Ctrl+C. The child, and the scripts it runs, have SHELL_SCRIPTS_NO_PAUSE set, so
# they do not wait as well; set it yourself to never wait. The scripts load this file
# before they read their arguments, so "$@" still has them all
if [ -z "${SHELL_SCRIPTS_NO_PAUSE:-}" ] && own_window; then
  SHELL_SCRIPTS_NO_PAUSE=1 "$BASH" "$0" "$@"
  status=$?
  if [ $status -le 128 ]; then
    echo
    read -r -p 'Press Enter to close this window: '
  fi
  exit $status
fi
