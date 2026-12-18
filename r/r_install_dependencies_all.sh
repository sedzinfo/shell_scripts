#!/usr/bin/env bash
# Installs the R packages that the R packages and Shiny apps of ~/GitHub need, with the system
# packages (apt) those need, into the library of all users (/usr/local/lib/R/site-library).
# Both you and Shiny Server's user (shiny) see that library, so one copy serves both. It
# installs on this computer, or on another one over ssh: it reads the DESCRIPTION files here
# and sends the list there, so that machine needs no copy of the repositories. It shows what is
# missing there and asks before installing; packages that are installed are left as they are.
#   r_install_dependencies_all.sh                     every package the repositories need, here
#   r_install_dependencies_all.sh --apps pi@192.168.2.17   only what the Shiny apps need, there
#   r_install_dependencies_all.sh dimitrios@myhost.example.com -p 5000
#   r_install_dependencies_all.sh --check pi@192.168.2.17  only shows what it would install
#   r_install_dependencies_all.sh --yes                    installs without asking first
# Another folder than ~/GitHub: ROOT=~/Projects r_install_dependencies_all.sh
# All: the Depends, Imports, LinkingTo and Suggests of every DESCRIPTION (three folders deep at
# most, as rwf/rwf). --apps: the Depends and Imports of the Shiny apps that are R packages (a
# folder with app.R and DESCRIPTION), and pkgload, which their app.R loads them with: what a
# Shiny Server needs for r_shiny_deploy_all.sh. Your own packages (rwf, ...) are left out:
# r_install_all.sh installs those. The machine is written as after ssh (a line of
# ~/.ssh/machines.txt works), or as user@host:port; the options come before it. Repositories
# that are not R packages (analyses, Quarto sites) are not read: r_install_dependencies.sh
# installs what one of them loads. The exit code is 1 if a package could not be installed.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1
server_part="$(dirname "${BASH_SOURCE[0]}")/../lib/r_dependencies_server.sh"
[ -f "$server_part" ] || { echo "lib/r_dependencies_server.sh is missing next to this script"; exit 1; }

root="${ROOT:-$HOME/GitHub}"; apps=0; options=(); machine_words=()
# the options come first; from the first other word on, everything is the machine
while [ $# -gt 0 ]; do
  if [ ${#machine_words[@]} -gt 0 ]; then
    machine_words+=("$1"); shift; continue
  fi
  case "$1" in
    --apps)    apps=1 ;;
    --check)   options+=(--check) ;;
    --yes)     options+=(--yes) ;;
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    --)        shift; machine_words+=("$@"); break ;;
    -*)        echo "Unknown option: $1 (see --help)"; exit 1 ;;
    *)         machine_words+=("$1") ;;
  esac
  shift
done

ask_folder
root=$(cd "$root" && pwd)

# the R packages that a DESCRIPTION names in some fields, one per line, without R and the
# versions
fields_of() {
  tr -d '\r' < "$1" | awk -v fields="^($2):" '/^[^ \t]/ {f = ($0 ~ fields)} f {sub(fields, ""); print}' |
    tr ',' '\n' | sed 's/(.*//; s/[[:space:]]//g' | grep -E '^[A-Za-z][A-Za-z0-9.]*$' | grep -vx R
}
# the packages that come with R itself
base=" base compiler datasets graphics grDevices grid methods parallel splines stats stats4 tcltk tools utils "

# the DESCRIPTION files to read, and the fields
descriptions=()
if [ $apps -eq 1 ]; then
  # * and not */: the / would put sedzinfo after sedzinfo.github.io in the C locale
  for dir in "$root"/*; do
    [ -f "$dir/app.R" ] && [ -f "$dir/DESCRIPTION" ] && descriptions+=("$dir/DESCRIPTION")
  done
  fields="Depends|Imports"
  what="Shiny apps"
else
  mapfile -t descriptions < <(package_files "$root")
  fields="Depends|Imports|LinkingTo|Suggests"
  what="R packages"
fi
if [ ${#descriptions[@]} -eq 0 ]; then
  echo "No $what in $root"; exit 1
fi

# your own packages, which are not on CRAN
declare -A own needed_by
for description in "${descriptions[@]}"; do
  name=$(package_name "$description")
  [ -n "$name" ] && own[$name]=1
done
for description in "${descriptions[@]}"; do
  name=$(package_name "$description")
  extra=()
  [ $apps -eq 1 ] && extra=(pkgload)
  for package in "${extra[@]}" $(fields_of "$description" "$fields"); do
    [[ "$base" == *" $package "* ]] && continue
    [[ " ${needed_by[$package]:-} " == *" $name "* ]] && continue
    needed_by[$package]="${needed_by[$package]:+${needed_by[$package]} }$name"
  done
done
wanted=(); own_needed=()
for package in $(printf '%s\n' "${!needed_by[@]}" | LC_ALL=C sort); do
  if [ -n "${own[$package]:-}" ]; then
    own_needed+=("$package")
  else
    wanted+=("$package")
  fi
done
banner "Dependencies"
echo "${#descriptions[@]} $what in $root ($(tr '|' ' ' <<< "$fields")): ${#wanted[@]} R packages"
if [ ${#own_needed[@]} -gt 0 ]; then
  echo "${grey}Your own, left out (r_install_all.sh installs them): ${own_needed[*]}${reset}"
fi
[ ${#wanted[@]} -eq 0 ] && { echo "No R packages to install"; exit 0; }
list=$(IFS=,; echo "${wanted[*]}")

# Here
if [ ${#machine_words[@]} -eq 0 ]; then
  bash "$server_part" "${options[@]}" "$list"
  exit $?
fi

# Another machine: the part that runs there is sent over ssh, packed into one word of letters
# and digits that every shell passes on as it is (gzip, then base64)
# the parts of the machine's words that matter for logging in (as in ssh_run_all.sh)
parse_line() {
  local words=() word i=0
  read -r -a words <<< "$1"
  [ "${words[0]}" = ssh ] && words=("${words[@]:1}")
  login_args=(); destination=""
  while [ $i -lt ${#words[@]} ]; do
    word=${words[$i]}
    case "$word" in
      -[DLRWwOQS])           i=$((i + 2)) ;;
      -[DLRWwOQS]?*)         i=$((i + 1)) ;;
      -[BbcEeFIiJlmopP])     login_args+=("$word" "${words[$((i + 1))]}"); i=$((i + 2)) ;;
      -[BbcEeFIiJlmopP]?*)   login_args+=("$word"); i=$((i + 1)) ;;
      -4|-6)                 login_args+=("$word"); i=$((i + 1)) ;;
      -*)                    i=$((i + 1)) ;;
      *)
        [ -n "$destination" ] && break
        destination=$word; i=$((i + 1)) ;;
    esac
  done
}
parse_line "${machine_words[*]}"
if [ -z "$destination" ]; then
  echo "Which machine? For example: r_install_dependencies_all.sh pi@192.168.2.17 (see --help)"; exit 1
fi
# user@host:port, as ssh_run_all.sh names the machines, is user@host -p port for ssh
if [[ "$destination" =~ ^([^@]+@)?([^:@/]+):([0-9]+)$ ]]; then
  destination=${BASH_REMATCH[1]}${BASH_REMATCH[2]}
  login_args+=(-p "${BASH_REMATCH[3]}")
fi
payload=$(tr -d '\r' < "$server_part" | gzip -9 | base64 | tr -d '\n')
# a terminal there when there is one here, so that it and sudo can ask there
tty=-T
[ -t 0 ] && tty=-t
MSYS_NO_PATHCONV=1 ssh "$tty" -o ConnectTimeout=10 -o LogLevel=ERROR "${login_args[@]}" "$destination" \
  "bash -c 'bash <(echo $payload | base64 -d | gunzip) ${options[*]} $list'"
status=$?
# 255 is the code of ssh when it cannot log in
if [ $status -eq 255 ]; then
  echo "${red}ssh could not log in to ${machine_words[*]}, or lost the connection${reset}"
fi
exit $status
