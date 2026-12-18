#!/usr/bin/env bash
# Installs the R package of every repository in ~/GitHub (or the folder given) from its
# folder, also when it is installed already, so that library() loads each package as it
# is now, changes not yet committed included. One after the other, with R CMD INSTALL
# (what devtools::install() does for one package). It lists the packages and asks first.
#   r_install_all.sh [folder] [package ...]   every package, or only the ones named
#   r_install_all.sh --yes                    without asking first
# The folder is given as a path (~/GitHub, ., ../work): a plain word is a package.
# A package is a folder with a DESCRIPTION: a repository, or a folder in one (rwf/rwf).
# A package in two folders (a copy of a repository) is installed once, from the first by
# name. The packages that each one needs must be installed already
# (r_install_dependencies.sh installs them). An R session that has loaded a package keeps
# the old version until R is restarted. The exit code is 1 if any failed.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

root="$HOME/GitHub"; yes=0; only=(); root_given=0
for arg in "$@"; do
  case "$arg" in
    --yes)     yes=1 ;;
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    -*)        echo "Unknown option: $arg (see --help)"; exit 1 ;;
    *)
      # a path is the folder (a package's name may also be a folder here)
      if [ $root_given -eq 0 ] && [[ "$arg" == */* || "$arg" == '~' || "$arg" == . || "$arg" == .. ]]; then
        root="${arg/#\~/$HOME}"; root_given=1
      else
        only+=("$arg")
      fi ;;
  esac
done

ask_folder
root=$(cd "$root" && pwd)

# R is needed, so without it it stops
check_packages 'R:r-base-dev:runs R'
command -v R > /dev/null || exit 1

field() { awk -F': *' -v f="$2" '$1 == f { sub(/[ \t\r]+$/, "", $2); print $2; exit }' "$1/DESCRIPTION"; }

# the packages: every folder with a DESCRIPTION; a package already found in a folder
# before is skipped, as installing it twice would leave the copy installed last
dirs=(); skipped=(); declare -A from=()
while IFS= read -r description; do
  dir=$(dirname "$description")
  name=$(package_name "$description")
  [ -n "$name" ] || continue
  wanted "$name" "$(basename "$dir")" || continue
  if [ -n "${from[$name]:-}" ]; then
    skipped+=("$(relative "$dir") (the same package as ${from[$name]})"); continue
  fi
  from[$name]=$(relative "$dir")
  dirs+=("$dir")
done < <(package_files "$root")
if [ ${#dirs[@]} -eq 0 ]; then
  echo "No R packages${only[*]:+ named ${only[*]}} in $root"; exit 1
fi

# the library: the first one R uses, as library() looks there first; when that one is
# not yours to write (a system library), your own, made after the question when missing
lib=$(Rscript -e 'lib<-.libPaths()[1]; if(file.access(lib,2)!=0) lib<-Sys.getenv("R_LIBS_USER"); cat(lib)')
[ -n "$lib" ] || { echo "R could not tell its library"; exit 1; }

banner "Packages"
echo "${#dirs[@]} package(s) in $root, to install into $lib:"
echo "  $(for dir in "${dirs[@]}"; do printf '%s ' "$(field "$dir" Package)"; done)"
[ ${#skipped[@]} -gt 0 ] && printf 'Skipped: %s\n' "${skipped[@]}"
# the question before anything is installed
if [ $yes -eq 0 ]; then
  echo "Each one is installed from its folder, replacing the version installed now."
  if [ ! -t 0 ]; then
    echo "Not a terminal, so nothing can be asked: add --yes to install them"; exit 1
  fi
  yes_no "Install them?" || { echo "Nothing was installed"; exit 0; }
fi
mkdir -p "$lib" || exit 1

out="${XDG_CACHE_HOME:-$HOME/.cache}/r_install_all"
mkdir -p "$out"

failed=(); needs=()
for dir in "${dirs[@]}"; do
  label=$(relative "$dir")
  name=$(field "$dir" Package)
  # the folder too, when its name is not the package's
  shown=$name
  [ "$name" = "$(basename "$dir")" ] || shown="$name ($label)"
  log="$out/${label//\//_}.log"
  start=$SECONDS
  printf '  %-36s ' "$shown"
  if R CMD INSTALL -l "$lib" "$dir" > "$log" 2>&1; then
    echo "${green}installed $(field "$dir" Version)${reset} ($(duration $((SECONDS - start))))"
  else
    failed+=("$name")
    echo "${red}failed${reset}, the end of $log:"
    tail -n 8 "$log" | sed 's/^/    /'
    # a package that it needs is not installed
    grep -q 'not available for package' "$log" &&
      needs+=("$(git -C "$dir" rev-parse --show-toplevel 2> /dev/null || echo "$dir")")
  fi
done

echo
banner "${bold}Summary${reset}"
if [ ${#failed[@]} -gt 0 ]; then
  echo "${red}Failed in ${#failed[@]}:${reset} ${failed[*]}"
  for top in "${needs[@]}"; do
    echo "  r_install_dependencies.sh $top installs the packages it needs"
  done
fi
echo "Installed $((${#dirs[@]} - ${#failed[@]})) of ${#dirs[@]} into $lib; logs in $out"
echo "An R session that had loaded one of them keeps the old version until R is restarted"
echo "(in RStudio: Session > Restart R)."
echo
# nothing was done for the copies of a package in other folders
totals packages $((${#dirs[@]} - ${#failed[@]})) ${#failed[@]} ${#skipped[@]}
[ ${#failed[@]} -eq 0 ]
