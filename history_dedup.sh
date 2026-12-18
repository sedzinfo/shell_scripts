#!/usr/bin/env bash
# Removes the duplicate commands from your bash history, ~/.bash_history (or the file in
# $HISTFILE, if that is exported): of a command typed more than once, only the last copy
# is kept, the one that Ctrl+R and the up arrow find first, and the other commands stay
# in their order. HISTCONTROL=ignoredups (part of ignoreboth) only drops a command typed
# twice in a row, so the same commands pile up from one terminal to the next. It shows
# how many entries the file has and how many are duplicates, and asks before it changes
# the file. It first copies it next to itself, with the date in the name
# (~/.bash_history.2026-11-28_203015.bak), and the file keeps its permissions (600). The
# timestamps that bash writes when HISTTIMEFORMAT is set (a line such as #1700000000
# before each command) stay with their commands.
#   history_dedup.sh                  cleans ~/.bash_history, after asking
#   history_dedup.sh --dry-run        only shows how many entries would go
#   history_dedup.sh --yes            without asking
#   history_dedup.sh ~/old_history    another history file
# A script cannot change the list of commands that a terminal keeps in memory: each one
# reads the file when it opens, and adds the commands typed in it when it closes
# (histappend). So a terminal that is open still shows the old list; to clean its
# commands too, and then load the clean list in it, run in it
#   history -a; history_dedup.sh; history -c; history -r
# (history -a saves its new commands to the file first, which history -c alone would
# drop). The exit code is 1 if the file could not be cleaned.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/lib/helpers.sh" || exit 1

dry_run=0; yes=0; files=()
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=1 ;;
    --yes)     yes=1 ;;
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    -*)        echo "Unknown option: $arg (see --help)"; exit 1 ;;
    *)         files+=("$arg") ;;
  esac
done
if [ ${#files[@]} -gt 1 ]; then
  echo "One history file at a time (see --help)"; exit 1
fi

# the history file $1 without its duplicates, written into the file $2 (/dev/null to only
# count them); prints how many entries it has, how many are left, and how many lines were
# written. It reads the file as bash does:
#   - a line of # and a digit is a timestamp (bash writes #1700000000 before each command
#     when HISTTIMEFORMAT is set): it goes with the command after it, and so do the
#     timestamps and empty lines in between
#   - every other line that is not empty is a command; an empty line that is not between a
#     timestamp and its command belongs to none (bash skips it), and stays where it is
# Of each command only the last copy is kept. The lines are compared and written as they
# are, byte for byte (LC_ALL=C), and each line written ends with a newline, even a last
# line that had none (bash would add its next command to the end of that line). A command
# of several lines (saved so with shopt -s lithist) is taken line by line, as bash reads
# it without HISTTIMEFORMAT.
dedup() {
  out=$2 LC_ALL=C awk '
    BEGIN { out = ENVIRON["out"] }
    {
      line[NR] = $0
      if ($0 ~ /^#[0-9]/) {
        if (!pending) { n++; pending = 1 }
        entry[NR] = n
      } else if ($0 == "") {
        entry[NR] = (pending ? n : 0)
      } else {
        if (!pending) n++
        pending = 0; entry[NR] = n; command[n] = $0; before++
      }
    }
    END {
      for (i = 1; i <= n; i++) if (i in command) last[command[i]] = i
      for (c in last) after++
      for (i = 1; i <= NR; i++) {
        e = entry[i]
        if (e == 0 || !(e in command) || last[command[e]] == e) { print line[i] > out; written++ }
      }
      print before + 0, after + 0, written + 0
    }' < "$1"
}

# the file given, or the one bash uses; HISTFILE reaches a script only when it is exported
file=${files[0]:-${HISTFILE:-$HOME/.bash_history}}
file=${file/#\~/$HOME}
# a link (into a folder of dotfiles, say) stays a link: the file it points to is cleaned
real=$(readlink -f -- "$file")
if [ ! -f "$real" ]; then
  echo "No history file: $file"; exit 1
fi
shown=$real
[ -L "$file" ] && shown="$file (a link to $real)"
if [ ! -r "$real" ]; then
  echo "Cannot read $shown"; exit 1
fi

if [ $dry_run -eq 0 ]; then
  if [ ! -w "$real" ] || [ ! -w "$(dirname -- "$real")" ]; then
    echo "Cannot write $shown, or the folder it is in: nothing was changed"; exit 1
  fi
  # two copies of the history, next to it (so with its permissions): the history as it is
  # now, which is cleaned and then kept as the backup, and the file the cleaned history is
  # written into, which then takes the place of the history, so that it is never half
  # written
  snapshot=$(mktemp -- "$real.XXXXXX") || exit 1
  trap 'rm -f -- "$snapshot" ${tmp:+"$tmp"}' EXIT
  trap 'exit 130' INT TERM
  tmp=$(mktemp -- "$real.XXXXXX") || exit 1
  cp -p -- "$real" "$snapshot" || exit 1
  cp -p -- "$real" "$tmp" || exit 1
fi

if ! counts=$(dedup "${snapshot:-$real}" "${tmp:-/dev/null}"); then
  echo "${red}Could not read $shown, or write its cleaned copy: nothing was changed${reset}"; exit 1
fi
read -r before after written <<< "$counts"
banner "Bash history"
printf '%-16s%s\n' "History:" "$shown" "Entries before:" "$before" "Entries after:" "$after" \
  "Duplicates:" "$((before - after))"
if [ "$before" -eq "$after" ]; then
  echo "No duplicates: nothing to change"; exit 0
fi
if [ $dry_run -eq 1 ]; then
  echo "Dry run: nothing was changed"; exit 0
fi
if [ $yes -eq 0 ]; then
  if [ ! -t 0 ]; then
    echo "Not a terminal, so nothing can be asked: add --yes to remove them"; exit 1
  fi
  yes_no "Remove the duplicates?" || { echo "Nothing was changed"; exit 0; }
fi

# what happens to the file comes under the summary; after a no, or when there is nothing to
# remove, the line that says so ends the first part
echo
banner "${bold}Summary${reset}"
# the cleaned copy is checked before it takes the place of the history: each command once,
# and every line there (on a full disk, some versions of awk stop writing without an error)
if [ "$(dedup "$tmp" /dev/null)" != "$after $after $written" ]; then
  echo "${red}The cleaned copy is not complete: nothing was changed${reset}"; exit 1
fi
# a terminal that closed meanwhile added its commands to the file: they would be lost
if ! cmp -s -- "$snapshot" "$real"; then
  echo "${yellow}The history changed meanwhile (a terminal closed?): nothing was changed, run it again${reset}"
  exit 1
fi
stamp=$(date +%Y-%m-%d_%H%M%S); backup=$real.$stamp.bak; n=1
while [ -e "$backup" ]; do n=$((n + 1)); backup=$real.$stamp-$n.bak; done
mv -- "$snapshot" "$backup" || exit 1
if ! mv -- "$tmp" "$real"; then
  echo "${red}Could not replace $real: it is as it was (a copy is in $backup)${reset}"; exit 1
fi
printf '%-16s%s\n' "Backup:" "$backup"
echo "${green}Done: the duplicates are removed${reset}"
echo "Open terminals keep the old list in memory (closing them adds only their new commands)."
echo "To load the clean list into one, run in it:  history -a; history -c; history -r"
