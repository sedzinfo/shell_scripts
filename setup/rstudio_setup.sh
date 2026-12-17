#!/usr/bin/env bash
# Sets up RStudio on this computer as this repository keeps it, from the files in the folder
# next to it, setup/rstudio/: the settings (rstudio-prefs.json), and where that folder has
# them keybindings/*.json, snippets/*.snippets, themes/*.rstheme and dictionaries/custom/*.
# RStudio keeps its files in ~/.config/rstudio (XDG_CONFIG_HOME is read, and
# RSTUDIO_CONFIG_HOME, which RStudio reads too, comes first); on Windows, in %APPDATA%\RStudio.
# The settings file of the repository holds only the choices that suit every computer (theme,
# panes, diagnostics, ...): never paths or programs (git, python, the working folder). They are
# merged into the file of this computer, key by key: the keys of the repository's file are
# set (a key that holds a group, such as panes, as a whole), and the keys only this computer
# has stay as they are. The other files are copied whole
# when they differ; files only this computer has are left alone. It shows what would change
# (key: old -> new, or a diff) and asks first. A file that is replaced is kept next to it
# (rstudio-prefs.json.2026-12-17_164300.bak) first; one that is a link (into a folder of
# dotfiles, say) is left alone; a settings file that is not valid JSON stops it, changing
# nothing. RStudio is not installed by it (setup/machine_new.sh does): the files are set up
# anyway, and RStudio uses them when it starts.
#   setup/rstudio_setup.sh             asks first
#   setup/rstudio_setup.sh --yes       without asking
#   setup/rstudio_setup.sh --dry-run   only shows what it would do
# Close RStudio first: it writes its settings back when you change one in Tools > Global
# Options, which can undo the new ones, and it reads keybindings, snippets, themes and
# dictionaries when it starts. Running it again changes nothing. When you change your
# settings in RStudio, copy the keys that suit every computer to setup/rstudio/rstudio-prefs.json
# too (document_author, the paths and the Python settings are not kept there, nor Copilot, which
# sends code to GitHub: it is turned on by hand where wanted). The exit code is 1 if a step
# failed.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

dry_run=0; yes=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=1 ;;
    --yes)     yes=1 ;;
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    *)         echo "Unknown option: $arg (see --help)"; exit 1 ;;
  esac
done

check_packages "jq:jq:reads and writes the settings"
if ! command -v jq > /dev/null; then
  echo "jq is needed to read and write the settings"; exit 1
fi

# the files kept in this repository, and where RStudio looks for its own
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/rstudio"
if [ -n "${RSTUDIO_CONFIG_HOME:-}" ]; then
  rs_config="$RSTUDIO_CONFIG_HOME"
else
  rs_config="${XDG_CONFIG_HOME:-$HOME/.config}/rstudio"
fi
prefs_repo="$here/rstudio-prefs.json"
prefs="$rs_config/rstudio-prefs.json"
if [ ! -f "$prefs_repo" ]; then
  echo "The settings are missing: $prefs_repo"; exit 1
fi
# a JSON object whose keys (in every group too) are not empty and differ by more than case:
# PowerShell, which keeps keys in a table that ignores case, cannot hold others
is_settings='type == "object" and ([.. | objects | keys_unsorted | (map(ascii_downcase) | unique | length) == length and all(length > 0)] | all)'
if ! jq -e "$is_settings" "$prefs_repo" > /dev/null 2>&1; then
  echo "The settings are not a valid JSON object (empty keys, or keys that differ only in case, are not kept): $prefs_repo"; exit 1
fi

# a path as it is shown: with ~ for the home folder
shown() { if [[ "$1" == "$HOME"/* ]]; then echo "~${1#"$HOME"}"; else echo "$1"; fi; }

# the lines that differ between two files, as - (the old one) and + (the new one): what is
# left between the lines that both start with and the lines that both end with; at most 40
show_diff() {
  local old=() new=() start=0 old_end new_end k lines=() total
  mapfile -t old < <(tr -d '\r' < "$1")
  mapfile -t new < <(tr -d '\r' < "$2")
  while [ $start -lt ${#old[@]} ] && [ $start -lt ${#new[@]} ] && [ "${old[start]}" = "${new[start]}" ]; do
    start=$((start + 1))
  done
  old_end=${#old[@]}; new_end=${#new[@]}
  while [ "$old_end" -gt "$start" ] && [ "$new_end" -gt "$start" ] && [ "${old[old_end - 1]}" = "${new[new_end - 1]}" ]; do
    old_end=$((old_end - 1)); new_end=$((new_end - 1))
  done
  for ((k = start; k < old_end; k++)); do lines+=("- ${old[k]}"); done
  for ((k = start; k < new_end; k++)); do lines+=("+ ${new[k]}"); done
  total=${#lines[@]}
  if [ "$total" -eq 0 ]; then
    echo "    (only the line endings or the end of the file differ)"
  else
    printf '    %s\n' "${lines[@]:0:40}"
    [ "$total" -gt 40 ] && echo "    ... ($total lines in all)"
  fi
}

# RStudio Desktop is installed, and is running
rstudio_installed() { command -v rstudio > /dev/null || [ -d /Applications/RStudio.app ] || [ -x /usr/lib/rstudio/rstudio ]; }
rstudio_running() { pgrep -xi rstudio > /dev/null 2>&1; }

echo "Comparing the RStudio of this computer with $(shown "$here")"
[ $dry_run -eq 1 ] && echo "Dry run: nothing is changed"

echo
banner "${bold}RStudio${reset}"
if rstudio_installed; then
  echo "  RStudio is ${green}installed${reset}"
else
  echo "  RStudio is ${yellow}not installed${reset}: setup/machine_new.sh installs it on Linux; on Windows,"
  echo "  get it from https://posit.co/download/rstudio-desktop/. The files are set up anyway:"
  echo "  RStudio uses them when it starts"
fi
rstudio_is_running=0
if rstudio_running; then
  rstudio_is_running=1
  echo "  ${yellow}RStudio is running${reset}: close it first (it writes its own settings back, which can"
  echo "  undo the new ones), and start it again after: it reads the other files when it starts"
fi

# what becomes of the settings file: nothing, made, merged, or a problem to solve by hand first
echo
banner "${bold}Settings${reset}  (in $(shown "$prefs"))"
links=0; settings_do=none; changes=""
repo_count=$(jq length "$prefs_repo")
if [ -L "$prefs" ]; then
  settings_do="link"; links=$((links + 1))
  echo "  $(shown "$prefs") is a link to $(readlink -f -- "$prefs"): left alone"
elif [ ! -e "$prefs" ]; then
  settings_do="make"
  echo "  $(shown "$prefs") is missing: it is made with the $(count "$repo_count" setting) of the repository"
elif [ ! -f "$prefs" ]; then
  settings_do=problem
  echo "  ${red}$(shown "$prefs") is not a file:${reset} move it away, then run this again"
elif ! grep -q '[^[:space:]]' "$prefs"; then
  settings_do="make"
  echo "  $(shown "$prefs") is empty: it is made with the $(count "$repo_count" setting) of the repository"
elif ! jq -e "$is_settings" "$prefs" > /dev/null 2>&1; then
  settings_do=problem
  echo "  ${red}$(shown "$prefs") is not valid JSON, or not a JSON object (empty keys, or keys that differ only in case, are not kept):${reset} fix it or move it away,"
  echo "  then run this again. Nothing is changed meanwhile"
else
  # a setting that holds a group (panes) is compared in its parts: panes.sidebar_visible
  changes=$(jq -r --slurpfile new "$prefs_repo" '
    def show: tojson | if length > 60 then .[:57] + "..." else . end;
    def leaves(p): if type == "object" and length > 0
      then to_entries[] | .key as $k | .value | leaves(p + [$k])
      else {key: (p | join(".")), value: .} end;
    def flat(p): [leaves(p)] | from_entries;
    . as $old | $new[0] | to_entries[] | . as $e
    | if ($old | has($e.key) | not) then "\($e.key): (not set) -> \($e.value | show)"
      else
        ($e.value | flat([$e.key])) as $n | ($old[$e.key] | flat([$e.key])) as $o
        | (($n | keys_unsorted) + (($o | keys_unsorted) - ($n | keys_unsorted)))[] | . as $p
        | select(($o | has($p)) != ($n | has($p)) or ($o[$p] | tojson) != ($n[$p] | tojson))
        | "\($p): \(if $o | has($p) then $o[$p] | show else "(not set)" end) -> \(if $n | has($p) then $n[$p] | show else "(removed)" end)"
      end
  ' "$prefs")
  only_here=$(jq -r --slurpfile new "$prefs_repo" '(keys_unsorted - ($new[0] | keys_unsorted)) | join(", ")' "$prefs")
  if [ -z "$changes" ]; then
    echo "  $(shown "$prefs") has the $(count "$repo_count" setting) of the repository"
  else
    settings_do=merge
    echo "  $(shown "$prefs") differs (key: old -> new):"
    printf '    %s\n' "${changes//$'\n'/$'\n    '}"
  fi
  if [ -n "$only_here" ]; then
    echo "  Only this computer has these, so they stay as they are:"
    echo "    $only_here"
  fi
  [ "$settings_do" = merge ] && echo "  The old file is kept as $(shown "$prefs").<date and time>.bak"
fi

# the other files of the repository: keybindings, snippets, themes, the custom dictionary
echo
banner "${bold}Files${reset}  (keybindings, snippets, themes, dictionaries)"
groups=("keybindings:*.json" "snippets:*.snippets" "themes:*.rstheme" "dictionaries/custom:*")
names=(); file_do=(); files_problem=0
if [ "$settings_do" = problem ]; then
  echo "  nothing is copied until the settings file is solved"
else
  for group in "${groups[@]}"; do
    [ -d "$here/${group%%:*}" ] || continue
    while IFS= read -r file; do
      [ -n "$file" ] && names+=("${group%%:*}/$file")
    done < <(find "$here/${group%%:*}" -maxdepth 1 -type f -name "${group#*:}" ! -name '.*' -printf '%f\n' | LC_ALL=C sort)
  done
  for name in "${names[@]}"; do
    from="$here/$name"; to="$rs_config/$name"
    if [ -L "$to" ]; then
      file_do+=(link); links=$((links + 1))
      echo "  $name: $(shown "$to") is a link to $(readlink -f -- "$to"): left alone"
    elif [ ! -e "$to" ]; then
      file_do+=(make)
      echo "  $name: is missing: it is copied"
    elif [ ! -f "$to" ]; then
      file_do+=(problem); files_problem=1
      echo "  $name: ${red}$(shown "$to") is not a file:${reset} move it away, then run this again"
    elif cmp -s -- "$from" "$to"; then
      file_do+=(none)
      echo "  $name: is as in the repository"
    else
      file_do+=(replace)
      echo "  $name: differs (- what it has, + what it gets):"
      show_diff "$to" "$from"
      echo "  It is replaced, and the old one kept as $name.<date and time>.bak"
    fi
  done
  [ $files_problem -eq 1 ] && echo "  ${red}no file is copied${reset} until the one above is solved"
  [ ${#names[@]} -eq 0 ] && echo "  the repository keeps no keybindings, snippets, themes or dictionaries"
fi

# the steps there is something to do in, and the steps that cannot be done
todo=()
case $settings_do in make|merge) todo+=(settings) ;; esac
# one file that cannot be solved holds the whole step back
if [ $files_problem -eq 0 ] && [[ " ${file_do[*]} " == *" make "* || " ${file_do[*]} " == *" replace "* ]]; then todo+=(files); fi
problems=$files_problem; [ "$settings_do" = problem ] && problems=$((problems + 1))
[ "$settings_do" = problem ] && todo=()

if [ ${#todo[@]} -gt 0 ] && [ $dry_run -eq 0 ] && [ $yes -eq 0 ]; then
  echo
  if [ ! -t 0 ]; then
    echo "Not a terminal, so nothing can be asked: add --yes to set it up"; exit 1
  fi
  yes_no "Set up RStudio as above?" || { echo "Nothing was changed"; exit 0; }
fi

# the steps that went well and those that failed, for the table at the end
good=0; bad=0; changed=0
stamp=$(date +%Y-%m-%d_%H%M%S)
# a file put in place: written next to its place first and then moved over it, so that it is
# never half written; the one it replaces is copied first. $1 is the file to put there (or
# jq to write the merged settings), $2 the place, $3 what it is called
put_file() {
  local kind=$1 from=$2 to=$3 label=$4 backup="" tmp n mode=644
  mkdir -p -- "$(dirname -- "$to")" || { echo "  ${red}$label: could not make the folder of $(shown "$to")${reset}"; return 1; }
  if [ -f "$to" ] && { [ "$kind" = file ] || grep -q '[^[:space:]]' "$to"; }; then
    backup="$to.$stamp.bak"; n=0
    # a backup is never overwritten: a run in the same second gets .1, .2, ...
    while [ -e "$backup" ] || [ -L "$backup" ]; do n=$((n + 1)); backup="$to.$stamp.$n.bak"; done
    if ! cp -p -- "$to" "$backup" 2> /dev/null; then
      echo "  ${red}$label: could not keep a copy of $(shown "$to"): it is as it was${reset}"; return 1
    fi
  fi
  # the file that is replaced keeps its mode (a private one stays private)
  [ -f "$to" ] && mode=$(stat -c %a -- "$to" 2> /dev/null || echo 644)
  if tmp=$(mktemp -- "$to.XXXXXX"); then
    if { if [ "$kind" = file ]; then cp -- "$from" "$tmp"; else merge_prefs > "$tmp"; fi; } &&
       chmod "$mode" -- "$tmp" && mv -- "$tmp" "$to"; then
      echo "  ${green}$label: $(shown "$to") is as it should be${reset}"
      [ -n "$backup" ] && echo "  the old one is in $(shown "$backup")"
      return 0
    fi
    rm -f -- "$tmp"
  fi
  echo "  ${red}$label: could not write $(shown "$to")${reset}"; return 1
}
# the settings of the computer with those of the repository set, as RStudio writes them (4 spaces)
merge_prefs() {
  if [ -f "$prefs" ] && grep -q '[^[:space:]]' "$prefs"; then
    jq --indent 4 --slurpfile new "$prefs_repo" '. + $new[0]' "$prefs"
  else
    jq --indent 4 . "$prefs_repo"
  fi
}

if [ ${#todo[@]} -gt 0 ] && [ $dry_run -eq 0 ]; then
  echo
  banner "${bold}Setting up${reset}"
  if [[ " ${todo[*]} " == *" settings "* ]]; then
    if put_file prefs "$prefs_repo" "$prefs" settings; then good=$((good + 1)); changed=1; else bad=$((bad + 1)); fi
  fi
  if [[ " ${todo[*]} " == *" files "* ]]; then
    failed=0
    for i in "${!names[@]}"; do
      case "${file_do[i]}" in make|replace) if put_file file "$here/${names[i]}" "$rs_config/${names[i]}" "${names[i]}"; then changed=1; else failed=1; fi ;; esac
    done
    if [ $failed -eq 1 ]; then bad=$((bad + 1)); else good=$((good + 1)); fi
  fi
fi

echo
banner "${bold}Summary${reset}"
if [ ${#todo[@]} -eq 0 ] && [ $problems -eq 0 ] && [ $links -gt 0 ]; then
  echo "Nothing was changed: links were left alone, and what is behind them was not compared"
elif [ ${#todo[@]} -eq 0 ] && [ $problems -eq 0 ]; then
  echo "RStudio is set up as in $(shown "$here"): nothing to do"
elif [ $dry_run -eq 1 ]; then
  echo "Dry run: nothing was changed"
elif [ $((bad + problems)) -gt 0 ]; then
  echo "${red}Something failed or needs your action:${reset} see above"
  [ $changed -eq 1 ] && echo "What was written is read when RStudio starts"
elif [ $changed -eq 1 ]; then
  if [ $rstudio_is_running -eq 1 ]; then
    echo "RStudio was running: close it and start it again, to read the new files"
  else
    echo "The settings and files are read when RStudio starts"
  fi
fi
echo
# two steps: settings, files; in a dry run, those there is something to do in
if [ $dry_run -eq 1 ]; then
  totals steps ${#todo[@]} $problems $((2 - ${#todo[@]} - problems)) "would do"
else
  totals steps $good $((bad + problems)) $((2 - good - bad - problems))
fi
[ $((bad + problems)) -eq 0 ]
