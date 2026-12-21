#!/usr/bin/env bash
# Installs a program that comes as an archive to unpack (.tar.gz, .tar.xz, .zip, ...), such
# as the .tar.gz of VS Code, for your user alone: no administrator rights are needed. It
# unpacks the archive into ~/.local/opt/<name>, links the commands of its bin/ folder (or,
# with no bin/, its program of the same name) into ~/.local/bin, which is on the PATH, and
# puts it in the menu when the archive has an icon for it. The name comes from the folder
# inside the archive (VSCode-linux-x64 gives vscode), or from --name.
# It shows what it would do and asks first. A copy installed before under the same name is
# replaced, and removed once the new one is in place; a data/ folder in it (where a portable
# VS Code keeps its settings and extensions) is moved into the new one. A command that is also
# elsewhere on the PATH, such as one that apt installed, is shown, with the copy that runs
# when you type its name.
#   setup/app_archive_install.sh ~/Downloads/code-stable-x64-1797643138.tar.gz
#   setup/app_archive_install.sh --name vscode FILE    under another name
#   setup/app_archive_install.sh --yes FILE            without asking
#   setup/app_archive_install.sh --dry-run FILE        only shows what it would do
#   setup/app_archive_install.sh --remove vscode       takes it away again
# apt does not update a program installed this way: download the new archive and run this
# again. The exit code is 1 if a step failed.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

dry_run=0; yes=0; name=''; remove=''; archive=''
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) dry_run=1 ;;
    --yes)     yes=1 ;;
    --name)    [ $# -ge 2 ] || { echo "--name needs a name (see --help)"; exit 1; }; name=$2; shift ;;
    --remove)  [ $# -ge 2 ] || { echo "--remove needs the name of the program (see --help)"; exit 1; }; remove=$2; shift ;;
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    -*)        echo "Unknown option: $1 (see --help)"; exit 1 ;;
    *)         [ -z "$archive" ] || { echo "One archive at a time (see --help)"; exit 1; }; archive=$1 ;;
  esac
  shift
done
if [ -n "$remove" ] && { [ -n "$archive" ] || [ -n "$name" ]; }; then
  echo "--remove takes only the name of the program (see --help)"; exit 1
fi
if [ -z "$remove" ] && [ -z "$archive" ]; then
  echo "Usage: app_archive_install.sh [--name NAME] [--yes] [--dry-run] ARCHIVE | --remove NAME"; exit 1
fi

# where the programs, their commands and their menu entries go: your own folders, which
# Linux Mint (as Ubuntu) puts on the PATH and in the menu
opt="$HOME/.local/opt"
bin="$HOME/.local/bin"
apps="${XDG_DATA_HOME:-$HOME/.local/share}/applications"

# a path as it is shown: with ~ for the home folder
shown() { if [[ "$1" == "$HOME"/* ]]; then echo "~${1#"$HOME"}"; else echo "$1"; fi; }

# a name for a folder of ~/.local/opt: letters, digits and . _ + -, not starting with a dot
valid_name() { [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]]; }

# the links of ~/.local/bin into a program's folder, one per line: those this script made
links_into() {
  local link
  for link in "$bin"/*; do
    [ -L "$link" ] && [[ "$(readlink -- "$link")" == "$1"/* ]] && printf '%s\n' "$link"
  done
  return 0
}

# the menu entry of a program, if this script made it: it starts the program from its folder
menu_entry_of() { [ -f "$apps/$1.desktop" ] && grep -q -F -- "$opt/$1/" "$apps/$1.desktop"; }

################################################################################
# --remove: the program's folder, its commands and its menu entry
if [ -n "$remove" ]; then
  valid_name "$remove" || { echo "Not a name of ~/.local/opt: $remove"; exit 1; }
  dest="$opt/$remove"
  mapfile -t links < <(links_into "$dest")
  menu=0; menu_entry_of "$remove" && menu=1
  banner "${bold}Removing $remove${reset}"
  if [ ! -e "$dest" ] && [ ${#links[@]} -eq 0 ] && [ $menu -eq 0 ]; then
    echo "  Not installed: there is no $(shown "$dest")"
    echo; banner "${bold}Summary${reset}"; echo "Nothing to remove"; echo
    totals steps 0 0 3; exit 0
  fi
  [ -e "$dest" ] && echo "  folder:   $(shown "$dest") ($(size_text "$(folder_bytes "$dest" || echo 0)"))"
  for link in "${links[@]}"; do echo "  command:  $(shown "$link")"; done
  [ $menu -eq 1 ] && echo "  menu:     $(shown "$apps/$remove.desktop")"
  if [ $dry_run -eq 0 ] && [ $yes -eq 0 ]; then
    echo
    [ -t 0 ] || { echo "Not a terminal, so nothing can be asked: add --yes to remove it"; exit 1; }
    yes_no "Remove $remove as above?" || { echo "Nothing was changed"; exit 0; }
  fi
  good=0; bad=0; none=0
  if [ $dry_run -eq 1 ]; then
    [ ${#links[@]} -gt 0 ] && good=$((good + 1))
    [ -e "$dest" ] && good=$((good + 1))
    good=$((good + menu))
  else
    echo
    if [ ${#links[@]} -eq 0 ]; then none=$((none + 1))
    elif rm -f -- "${links[@]}"; then good=$((good + 1)); else bad=$((bad + 1)); fi
    if [ $menu -eq 0 ]; then none=$((none + 1))
    elif rm -f -- "$apps/$remove.desktop"; then good=$((good + 1)); else bad=$((bad + 1)); fi
    if [ ! -e "$dest" ]; then none=$((none + 1))
    elif rm -rf -- "$dest"; then good=$((good + 1))
    else bad=$((bad + 1)); echo "  ${red}could not remove all of $(shown "$dest")${reset}"; fi
  fi
  echo
  banner "${bold}Summary${reset}"
  if [ $dry_run -eq 1 ]; then echo "Dry run: nothing was changed"
  elif [ $bad -eq 0 ]; then echo "${green}$remove is removed${reset}"; fi
  echo
  if [ $dry_run -eq 1 ]; then totals steps "$good" 0 $((3 - good)) "would do"
  else totals steps $good $bad $none; fi
  [ $bad -eq 0 ]; exit
fi

################################################################################
# installing: the archive is unpacked first, in a folder of ~/.cache (on the same disk as
# ~/.local/opt, so that moving it there is quick), to see what is in it; the folder goes
# when the script ends, also when nothing was installed
[ -f "$archive" ] || { echo "Not a file: $archive"; exit 1; }
archive=$(realpath -- "$archive")
case "${archive,,}" in
  *.zip) command -v unzip > /dev/null || { echo "unzip is needed for a .zip: sudo apt install unzip"; exit 1; } ;;
  *)     command -v tar > /dev/null || { echo "tar is needed to unpack $(shown "$archive")"; exit 1; } ;;
esac
cache="${XDG_CACHE_HOME:-$HOME/.cache}"
mkdir -p -- "$cache" && tmp=$(mktemp -d -- "$cache/app_archive_install.XXXXXX") || { echo "Could not make a folder in $(shown "$cache")"; exit 1; }
trap 'rm -rf -- "$tmp"' EXIT
banner "${bold}Archive${reset}  $(shown "$archive") ($(size_text "$(stat -c %s -- "$archive")"))"
echo "  unpacking it to see what is in it..."
mkdir -- "$tmp/unpacked"
case "${archive,,}" in
  *.zip) unzip -q -- "$archive" -d "$tmp/unpacked" ;;
  *)     tar -xf "$archive" -C "$tmp/unpacked" ;;
esac || { echo "  ${red}could not unpack it: is it an archive, and is there room on the disk?${reset}"; exit 1; }

# the program's folder: the one folder of the archive, or what the archive holds when it has
# more than one thing at its top
shopt -s nullglob dotglob
top=("$tmp/unpacked"/*)
shopt -u nullglob dotglob
[ ${#top[@]} -gt 0 ] || { echo "  ${red}the archive is empty${reset}"; exit 1; }
if [ ${#top[@]} -eq 1 ] && [ -d "${top[0]}" ] && [ ! -L "${top[0]}" ]; then
  prog=${top[0]}; inner=${prog##*/}
else
  prog="$tmp/unpacked"; inner=${archive##*/}
fi
echo "  $(size_text "$(folder_bytes "$prog")") in $inner"

# the name of the program, without the archive's ending, the system, the processor and the
# version: VSCode-linux-x64 gives VSCode, code-stable-x64-1797643138.tar.gz gives code
display=$(sed -E 's/\.(tar\.[a-z0-9]+|tgz|tbz2?|txz|zip)$//I
  s/[-_.](linux|x64|x86_64|x86-64|amd64|arm64|aarch64|armhf|stable|portable|release)\b//Ig
  s/[-_.]v?[0-9][0-9.]*([-_.].*)?$//' <<< "$inner")
[ -n "$name" ] || name=${display,,}
valid_name "$name" || { echo "  ${red}no name for it from \"$inner\": give one with --name${reset}"; exit 1; }
[ -n "$display" ] || display=$name
dest="$opt/$name"

################################################################################
# what becomes of ~/.local/opt/<name>: made, or replaced (with its data/ folder kept)
echo
banner "${bold}Folder${reset}"
# the steps with a problem: a file of the same name that is not from this script
problems=0; commands_problem=0; keep_data=0
if [ -L "$dest" ] || { [ -e "$dest" ] && [ ! -d "$dest" ]; }; then
  echo "  ${red}$(shown "$dest") is there and is not a folder: move it away, then run this again${reset}"
  problems=$((problems + 1)); folder_do=problem
elif [ -d "$dest" ]; then
  folder_do=replace
  echo "  $(shown "$dest") is replaced: the copy there, from $(date -r "$dest" +%d/%m/%Y), is removed once the new one is in place"
  if [ -d "$dest/data" ] && [ ! -e "$prog/data" ]; then
    keep_data=1
    echo "  its data/ folder ($(size_text "$(folder_bytes "$dest/data")"); settings and extensions, for a portable VS Code) moves into the new copy"
  fi
else
  folder_do='make'
  echo "  $(shown "$dest") is made"
fi

# the commands: the programs of bin/, or, with no bin/, the program named like the folder
echo
banner "${bold}Commands${reset}  (links in $(shown "$bin"))"
commands=()
for file in "$prog/bin"/*; do
  [ -f "$file" ] && [ -x "$file" ] && commands+=("bin/${file##*/}")
done
if [ ${#commands[@]} -eq 0 ]; then
  for file in "$prog"/*; do
    base=${file##*/}
    [ -f "$file" ] && [ -x "$file" ] && [ "${base,,}" = "${name,,}" ] && commands+=("$base")
  done
fi
links=()
for command in "${commands[@]}"; do
  base=${command##*/}; link="$bin/$base"
  if [ -e "$link" ] || [ -L "$link" ]; then
    if [ ! -L "$link" ] || [[ "$(readlink -- "$link")" != "$dest"/* ]]; then
      echo "  ${red}$base: $(shown "$link") is there already and is not from this script: left alone${reset}"
      commands_problem=1; continue
    fi
  fi
  links+=("$command")
  printf '  %-14s -> %s\n' "$base" "$(shown "$dest/$command")"
  # the same command elsewhere on the PATH, as one that apt installed, and the copy that runs:
  # the one whose folder comes first on the PATH
  other=$(type -aP -- "$base" | grep -v -F -x -- "$link" | head -n 1)
  if [ -n "$other" ]; then
    package=$(dpkg -S -- "$(readlink -f -- "$other")" 2> /dev/null | cut -d: -f1)
    first=''
    IFS=: read -r -a path_folders <<< "$PATH"
    for folder in "${path_folders[@]}"; do
      if [ "$folder" = "$bin" ]; then first=new; break; fi
      if [ -x "$folder/$base" ] && [ ! -d "$folder/$base" ]; then first=other; break; fi
    done
    echo "  ${yellow}  $base is also $other${package:+ (package $package)}: two copies, one name${reset}"
    if [ "$first" = new ]; then
      echo "  ${yellow}  typing $base runs this new copy, as $(shown "$bin") comes first on the PATH${reset}"
    else
      echo "  ${yellow}  typing $base still runs $other${reset}"
    fi
  fi
done
problems=$((problems + commands_problem))
if [ ${#commands[@]} -eq 0 ]; then
  echo "  no bin/ folder and no program called $name at its top: no command"
fi
on_path=0
[[ ":$PATH:" == *":$bin:"* ]] && on_path=1
if [ ${#links[@]} -gt 0 ] && [ $on_path -eq 0 ]; then
  echo "  $(shown "$bin") is not on the PATH of this terminal: it is from the next login, if"
  echo "  ~/.profile adds it when it is there (Linux Mint and Ubuntu do)"
fi

# the menu entry: for a program whose archive has an icon named like it
echo
banner "${bold}Menu${reset}"
main=''; icon=''; menu_do=none
for command in "${links[@]}"; do
  [ "${command##*/}" = "${name,,}" ] && main=$command
done
[ -z "$main" ] && [ ${#links[@]} -gt 0 ] && main=${links[0]}
if [ -n "$main" ]; then
  base=${main##*/}
  icon=$(find "$prog" -type f \( -name "$base.png" -o -name "$base.svg" -o -iname "$name.png" -o -iname "$name.svg" \) -printf '%s %P\n' 2> /dev/null | sort -rn | head -n 1 | cut -d' ' -f2-)
fi
has_desktop=0
compgen -G '/usr/share/xsessions/*.desktop' > /dev/null && has_desktop=1
compgen -G '/usr/share/wayland-sessions/*.desktop' > /dev/null && has_desktop=1
menu_file="$apps/$name.desktop"
if [ $has_desktop -eq 0 ]; then
  echo "  no desktop here: no menu entry"
elif [ -z "$icon" ]; then
  echo "  no icon in the archive, so it is not a program with windows: no menu entry"
elif [ -e "$menu_file" ] && ! menu_entry_of "$name"; then
  echo "  ${red}$(shown "$menu_file") is there already and is not from this script: left alone${reset}"
  problems=$((problems + 1))
else
  menu_do='write'
  echo "  \"$display\" in the menu, from $(shown "$menu_file"), starts $(shown "$dest/$main")"
  echo "  with the icon $icon"
fi

################################################################################
# asking, then doing it
if [ "$folder_do" = problem ]; then
  echo; banner "${bold}Summary${reset}"; echo "Nothing was changed"; echo
  totals steps 0 "$problems" 0; exit 1
fi
# the steps there is something to do in: the folder always
todo=1
[ ${#links[@]} -gt 0 ] && [ $commands_problem -eq 0 ] && todo=$((todo + 1))
[ $menu_do = write ] && todo=$((todo + 1))
if [ $dry_run -eq 0 ] && [ $yes -eq 0 ]; then
  echo
  [ -t 0 ] || { echo "Not a terminal, so nothing can be asked: add --yes to install it"; exit 1; }
  yes_no "Install $name as above?" || { echo "Nothing was changed"; exit 0; }
fi

# a step with a problem has failed already, whatever else is done in it
good=0; bad=$problems
if [ $dry_run -eq 0 ]; then
  echo
  banner "${bold}Installing${reset}"
  old_links=()
  [ -d "$dest" ] && mapfile -t old_links < <(links_into "$dest")
  # the old copy is moved aside, the new one put in its place, the data/ folder moved over;
  # the old copy is removed last, and comes back if the new one cannot be put in place
  installed=0
  if [ "$folder_do" = replace ]; then
    if old=$(mktemp -d -- "$opt/.$name.old.XXXXXX") && ! mv -- "$dest" "$old/"; then
      rmdir -- "$old"; old=''
    fi
    if [ -z "$old" ]; then
      echo "  ${red}folder: could not move the old copy aside (is the program running?): nothing was changed${reset}"
    elif mv -- "$prog" "$dest"; then
      installed=1
      if [ $keep_data -eq 1 ] && ! mv -- "$old/$name/data" "$dest/data"; then
        echo "  ${red}folder: could not move data/ over: it is still in $(shown "$old/$name/data")${reset}"
        installed=0
      else
        rm -rf -- "$old"
      fi
    else
      mv -- "$old/$name" "$dest" && rmdir -- "$old"
      echo "  ${red}folder: could not put the new copy in place: the old one is back${reset}"
    fi
  elif mkdir -p -- "$opt" && mv -- "$prog" "$dest"; then
    installed=1
  else
    echo "  ${red}folder: could not make $(shown "$dest")${reset}"
  fi
  if [ $installed -eq 1 ]; then
    echo "  ${green}folder: $(shown "$dest")${reset}"; good=$((good + 1))
  else
    bad=$((bad + 1))
  fi

  # the commands, and no links left to what the old copy had and the new one has not
  if [ ${#links[@]} -gt 0 ]; then
    if [ $installed -eq 1 ] && mkdir -p -- "$bin"; then
      failed=0
      for command in "${links[@]}"; do
        ln -sfn -- "$dest/$command" "$bin/${command##*/}" || failed=1
      done
      for link in "${old_links[@]}"; do
        [ -e "$link" ] || rm -f -- "$link"
      done
      if [ $failed -eq 0 ]; then
        echo "  ${green}commands: $(count ${#links[@]} link) in $(shown "$bin")${reset}"
        [ $commands_problem -eq 0 ] && good=$((good + 1))
      else
        echo "  ${red}commands: not all could be linked${reset}"
        [ $commands_problem -eq 0 ] && bad=$((bad + 1))
      fi
    else
      echo "  ${red}commands: not linked, as the folder is not in place${reset}"
      [ $commands_problem -eq 0 ] && bad=$((bad + 1))
    fi
  fi

  # the menu entry, written next to its place first and then moved there, so that the menu
  # never reads it half written
  if [ $menu_do = write ]; then
    entry=$(printf '%s\n' '[Desktop Entry]' 'Type=Application' "Name=$display" \
      "Comment=Installed by app_archive_install.sh from ${archive##*/}" \
      "Exec=\"$dest/$main\" %F" "Icon=$dest/$icon" 'Terminal=false' 'Categories=Utility;')
    if [ $installed -eq 1 ] && mkdir -p -- "$apps" && menu_tmp=$(mktemp -- "$menu_file.XXXXXX") \
      && printf '%s\n' "$entry" > "$menu_tmp" && chmod 644 -- "$menu_tmp" && mv -- "$menu_tmp" "$menu_file"; then
      echo "  ${green}menu: $(shown "$menu_file")${reset}"; good=$((good + 1))
    else
      [ -n "${menu_tmp:-}" ] && rm -f -- "$menu_tmp"
      echo "  ${red}menu: no entry written${reset}"; bad=$((bad + 1))
    fi
  fi
fi

echo
banner "${bold}Summary${reset}"
if [ $dry_run -eq 1 ]; then
  echo "Dry run: nothing was changed"
elif [ $installed -eq 1 ]; then
  echo "${green}$name is installed in $(shown "$dest")${reset}"
  [ ${#links[@]} -gt 0 ] && echo "Start it with: ${main##*/}"
  echo "To update it, download the new archive and run this again; to take it away:"
  echo "  setup/app_archive_install.sh --remove $name"
fi
echo
# three steps: folder, commands, menu; those with nothing to do, and the problems found
if [ $dry_run -eq 1 ]; then
  totals steps $todo "$problems" $((3 - todo - problems)) "would do"
else
  totals steps $good $bad $((3 - good - bad))
fi
[ $bad -eq 0 ]
