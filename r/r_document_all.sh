#!/usr/bin/env bash
# Updates the help pages (man/*.Rd) and NAMESPACE of every R package in
# ~/GitHub (or the folder given) from their roxygen comments, one after the
# other, with roxygen2::roxygenise() (what devtools::document() does for one
# package). r_cmd_check_all.sh, r_pkgdown_all.sh and r_pdf_all.sh use man/ as it is,
# so run this first. It reports which packages failed and which files changed,
# to commit and push. It lists the packages and asks first. Nothing is committed
# or pushed.
#   r_document_all.sh [folder] [package ...]   every package, or only the ones named
#   r_document_all.sh --check                  only lists the packages whose help pages
#                                              or NAMESPACE are out of date: roxygen
#                                              runs on a copy, nothing is changed
#   r_document_all.sh --yes                    without asking first
# The folder is given as a path (~/GitHub, ., ../work): a plain word is a package.
# A package is a folder with a DESCRIPTION: a repository, or a folder in one
# (rwf/rwf). Mirror repositories with the same package (crypto and golemcrypto)
# are each documented. Packages without roxygen comments are skipped. The exit
# code is 1 if any failed, with --check if any is out of date, or if no package is found.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

root="$HOME/GitHub"; check=0; yes=0; only=(); root_given=0
for arg in "$@"; do
  case "$arg" in
    --check)   check=1 ;;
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

# R and roxygen2 are needed, so without them it stops
check_packages 'Rscript:r-base-dev:runs R'
command -v Rscript > /dev/null || exit 1
if ! Rscript -e 'quit(status = as.integer(!requireNamespace("roxygen2", quietly = TRUE)))' 2> /dev/null; then
  echo "The R package roxygen2 is not installed."
  yes_no "Install it now, into your R library?" || exit 1
  # on one line: Rscript on Windows (Git Bash) runs only the first line of the code after -e
  Rscript -e 'lib <- Sys.getenv("R_LIBS_USER"); dir.create(lib, recursive = TRUE, showWarnings = FALSE); install.packages("roxygen2", lib = lib, repos = "https://cloud.r-project.org")' || exit 1
fi
installed=$(Rscript -e 'cat(as.character(packageVersion("roxygen2")))' 2> /dev/null)

# the packages: every folder with a DESCRIPTION, by folder, as each repository
# has its own help pages (uses_roxygen in lib/helpers.sh tells which use roxygen)
dirs=(); no_roxygen=()
while IFS= read -r description; do
  dir=$(dirname "$description")
  name=$(package_name "$description")
  [ -n "$name" ] || continue
  wanted "$name" "$(basename "$dir")" || continue
  if uses_roxygen "$dir"; then
    dirs+=("$dir")
  else
    no_roxygen+=("$(relative "$dir")")
  fi
done < <(package_files "$root")
# none with roxygen comments: nothing to do for them, which is no failure; finding no
# package at all is one, as a name or the folder is then wrong
if [ ${#dirs[@]} -eq 0 ]; then
  banner "${bold}Summary${reset}"
  echo "No R packages with roxygen comments${only[*]:+ named ${only[*]}} in $root"
  [ ${#no_roxygen[@]} -eq 0 ] && exit 1
  echo "Without them: ${no_roxygen[*]}"
  echo
  would=""; [ $check -eq 1 ] && would="out of date"
  totals packages 0 0 ${#no_roxygen[@]} "$would"
  exit 0
fi

out="${XDG_CACHE_HOME:-$HOME/.cache}/r_document_all"
mkdir -p "$out"

# the copy that --check works on, removed after each package and at the end, also
# after Ctrl+C; only ever a folder this script made in $out
copy=""
remove_copy() {
  case "$copy" in
    "$out"/copy.?*) rm -rf -- "$copy" ;;
  esac
  copy=""
}
trap remove_copy EXIT
trap 'exit 130' INT TERM
# copies left by a run that was closed before it could remove them (rm does not
# follow their links)
for old in "$out"/copy.?*; do
  [ -d "$old" ] && rm -rf -- "$old"
done

# a checksum per file roxygen writes: the help pages, NAMESPACE and DESCRIPTION.
# With --check the roxygen2 version in DESCRIPTION is left out: roxygen updates it
# whenever another version runs, which does not make the help pages out of date
snapshot() {
  (cd "$1" || exit
   find man -maxdepth 1 -type f -name '*.Rd' -print0 2> /dev/null | sort -z | xargs -0 -r md5sum
   [ -f NAMESPACE ] && md5sum NAMESPACE
   if [ $check -eq 1 ]; then
     printf '%s  DESCRIPTION\n' "$(grep -vE '^(RoxygenNote|Config/roxygen2/version):' DESCRIPTION | md5sum | cut -d' ' -f1)"
   else
     md5sum DESCRIPTION
   fi)
}

# the files whose checksum differs between two snapshots: changed, new or removed. md5sum
# writes two spaces between the checksum and the name, and on Windows (Git Bash) a space and
# a * that marks the file as read as binary
changed_files() {
  diff <(printf '%s\n' "$1") <(printf '%s\n' "$2") | sed -n 's/^[<>] [0-9a-f]\{32\} [ *]//p' | sort -u
}

# a copy of a package for --check: what roxygen writes (man/, NAMESPACE,
# DESCRIPTION) and what loading the package may write (R/ and src/, e.g.
# RcppExports, vignettes/) is copied; everything else is linked, so that big
# data is not copied and nothing can change in the package itself
copy_of() {
  local entry dest
  dest=$(mktemp -d "$out/copy.XXXXXX") || return 1
  for entry in "$1"/* "$1"/.[!.]*; do
    [ -e "$entry" ] || continue
    case "$(basename "$entry")" in
      .git) ;;
      DESCRIPTION|NAMESPACE|R|man|src|vignettes) cp -a "$entry" "$dest/" ;;
      *) ln -s "$entry" "$dest/" ;;
    esac
  done
  echo "$dest"
}

if [ $check -eq 1 ]; then
  echo "Checking ${#dirs[@]} package(s) in $root against their roxygen comments (roxygen2 $installed); logs in $out"
else
  echo "Documenting ${#dirs[@]} package(s) in $root (roxygen2 $installed); logs in $out"
  # the question before anything is changed
  if [ $yes -eq 0 ]; then
    echo "Their help pages and NAMESPACE are written anew: $(for dir in "${dirs[@]}"; do printf '%s ' "$(relative "$dir")"; done)"
    if [ ! -t 0 ]; then
      echo "Not a terminal, so nothing can be asked: add --yes to update them"; exit 1
    fi
    yes_no "Update them?" || { echo "Nothing was changed"; exit 0; }
  fi
fi
[ ${#no_roxygen[@]} -gt 0 ] && echo "Skipped, no roxygen comments: ${no_roxygen[*]}"

failed=(); out_of_date=(); to_commit=(); summary=(); updated=0
for dir in "${dirs[@]}"; do
  label=$(relative "$dir")
  name=$(awk -F': *' '$1 == "Package" { sub(/[ \t\r]+$/, "", $2); print $2; exit }' "$dir/DESCRIPTION")
  recorded=$(awk -F': *' '$1 == "Config/roxygen2/version" || $1 == "RoxygenNote" { sub(/[ \t\r]+$/, "", $2); print $2; exit }' "$dir/DESCRIPTION")
  log="$out/${label//\//_}.log"
  echo
  banner "${bold}$name${reset}  ($label)"
  start=$SECONDS

  before=$(snapshot "$dir")
  description_before=$(grep -vE '^(RoxygenNote|Config/roxygen2/version):' "$dir/DESCRIPTION" | md5sum)
  target=$dir
  if [ $check -eq 1 ]; then
    copy=$(copy_of "$dir"); target=$copy
  fi
  # roxygen loads the package (pkgload::load_all) to read its objects, so the
  # packages it uses must be installed (r_install_dependencies.sh installs them)
  if Rscript -e 'roxygen2::roxygenise(commandArgs(TRUE)[1])' "$target" > "$log" 2>&1; then
    changed=$(changed_files "$before" "$(snapshot "$target")")
    # roxygen writes the version that ran into DESCRIPTION; say so when that is all
    [ "$description_before" = "$(grep -vE '^(RoxygenNote|Config/roxygen2/version):' "$target/DESCRIPTION" | md5sum)" ] &&
      changed=$(sed 's/^DESCRIPTION$/DESCRIPTION (roxygen2 version)/' <<< "$changed")
    count=$(grep -c . <<< "$changed")
    files=$(head -n 10 <<< "$changed" | tr '\n' ' ')
    [ "$count" -gt 10 ] && files="$files... ($count in all)"
    if [ "$count" -eq 0 ]; then
      result="up to date"
      echo "  ${green}$result${reset}"
    elif [ $check -eq 1 ]; then
      result="out of date: $(count "$count" file)"
      out_of_date+=("$label")
      echo "  ${yellow}$result${reset}: $files"
      # another major or minor roxygen2 version also lays files out differently
      [ -n "$recorded" ] && [ "${recorded%.*}" != "${installed%.*}" ] &&
        echo "    written with roxygen2 $recorded, this is $installed: some differences may only be layout"
    else
      result="updated $(count "$count" file)"; updated=$((updated + 1))
      top=$(git -C "$dir" rev-parse --show-toplevel 2> /dev/null) && to_commit+=("${top##*/}")
      echo "  ${green}$result${reset}: $files"
    fi
    # roxygen's warnings (lines starting with ✖ or !), such as a @param without
    # a description or a link to a topic that does not exist
    grep -E '^(✖|!) |^Warning' "$log" | sort -u | head -n 10 | sed "s/^/    ${yellow}/; s/\$/${reset}/"
  else
    result="failed"
    failed+=("$name ($label)")
    echo "  ${red}failed${reset}; the end of $log:"
    tail -n 15 "$log" | sed 's/^/    /'
  fi
  remove_copy
  summary+=("$(printf '%-32s %-10s %s' "$label" "$(duration $((SECONDS - start)))" "$result")")
done

echo
banner "${bold}Summary${reset}"
printf '  %s\n' "${summary[@]}"
echo
if [ ${#failed[@]} -gt 0 ]; then
  echo "${red}Failed in ${#failed[@]}:${reset}"
  printf '  %s\n' "${failed[@]}"
  echo
fi
if [ ${#out_of_date[@]} -gt 0 ]; then
  echo "${yellow}Out of date in ${#out_of_date[@]}:${reset} ${out_of_date[*]}"
  echo "  r_document_all.sh ${out_of_date[*]##*/} updates them; git diff then shows what changed"
  echo
fi
mapfile -t to_commit < <(printf '%s\n' "${to_commit[@]}" | grep . | sort -u)
if [ ${#to_commit[@]} -gt 0 ]; then
  echo "Changed, to commit and push: ${to_commit[*]}"
  echo
fi
# nothing was done for the ones that are up to date or have no roxygen comments
would=""; [ $check -eq 1 ] && would="out of date"
changes=$((updated + ${#out_of_date[@]}))
totals packages "$changes" ${#failed[@]} $((${#dirs[@]} - changes - ${#failed[@]} + ${#no_roxygen[@]})) "$would"
[ ${#failed[@]} -eq 0 ] && [ ${#out_of_date[@]} -eq 0 ]
