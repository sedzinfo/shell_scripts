# shellcheck shell=bash
# The functions that several scripts of this folder share. The scripts load this
# file (it is not run by itself, and it is not on the PATH, like setup/), so a
# change here changes every script that uses the function.

# colors on a terminal, not in a file or the mail of cron
# shellcheck disable=SC2034 # used by the scripts that load this file
if [ -t 1 ]; then
  red=$'\e[31m'; yellow=$'\e[33m'; green=$'\e[32m'; grey=$'\e[90m'; bold=$'\e[1m'; reset=$'\e[0m'
else
  red=''; yellow=''; green=''; grey=''; bold=''; reset=''
fi

# a line of 80 # characters, between the parts of what a script shows
# (the repositories, packages, machines or steps)
separator() { printf '#%.0s' {1..80}; printf '\n'; }

# the title of one part of what a script shows (a repository, package, machine or step, or
# the summary at the end), with a line of # above it
banner() { separator; printf '%s\n' "$1"; }

# a number of seconds as minutes and seconds, such as 3m07s
duration() { printf '%dm%02ds' $(($1 / 60)) $(($1 % 60)); }

# a number with its word, in the plural unless the number is 1: 1 commit, 2 commits,
# and for a word that ends in y, 1 repository, 2 repositories
count() {
  if [ "$1" -eq 1 ]; then echo "1 $2"
  elif [[ $2 == *[^aeiou]y ]]; then echo "$1 ${2%y}ies"
  else echo "$1 ${2}s"; fi
}

# a number in a table, right-aligned in $2 characters, and in the color $3 unless it is 0
number() {
  if [ "$1" -gt 0 ]; then printf '%s%*d%s' "$3" "$2" "$1" "$reset"; else printf '%*d' "$2" "$1"; fi
}

# the table at the end of a script that works through several things, such as repositories:
# how many there were, how many succeeded, how many failed (they make the exit code 1), and
# for how many nothing was done, as there was nothing to do. A dry run gives a fifth argument,
# such as "would push": the title for the ones it would have done something to.
# r_prepare_all.sh sets TOTALS_FILE, to read the numbers of the scripts it runs
totals() {  # repositories, succeeded, failed, nothing done, [would push]
  local second=${5:-succeeded} last='nothing done'
  [ -n "${5:-}" ] && last='nothing to do'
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

# offers to install the programs a script needs, when they are missing.
# Each argument is program:package:what it is for. It only asks (never installs
# by itself), only once, and only where apt exists; with no, the script goes on
# and shows what it can.
check_packages() {
  local entry program package purpose answer packages=() missing_lines=()
  for entry in "$@"; do
    IFS=: read -r program package purpose <<< "$entry"
    if ! command -v "$program" > /dev/null; then
      packages+=("$package")
      missing_lines+=("$(printf '%-14s %-26s package %s' "$program" "($purpose)" "$package")")
    fi
  done
  [ ${#packages[@]} -eq 0 ] && return 0
  echo "Missing:"
  printf '  %s\n' "${missing_lines[@]}"
  if command -v apt-get > /dev/null && [ -t 0 ]; then
    read -r -p "Install them now with sudo apt install ${packages[*]}? [y/N]: " answer
    if [[ "$answer" =~ ^[Yy]([Ee][Ss])?$ ]]; then
      sudo apt install -y "${packages[@]}"
    fi
  else
    echo "Install them with the package manager of this system: ${packages[*]}"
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

# fetches the repositories whose folders are given, 8 at a time and without asking
# anything; then, one at a time, those that needed a password, a passphrase or a new
# host key, where ssh and git can ask as usual, and the worktrees of one repository that
# were in each other's way. fetch_result then tells how each went. On a terminal, a line
# says what is going on meanwhile
fetch_folders=(); fetch_failed=(); fetch_says=()
fetch_all() {
  local i tmp indices=()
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
      git -C "${fetch_folders[i]}" fetch -q 2> "$tmp/$i" && rm -f "$tmp/$i.failed"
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
    git -C "${fetch_folders[$1]}" fetch -q 2> "$_fetch_into/$1" || : > "$_fetch_into/$1.failed"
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
