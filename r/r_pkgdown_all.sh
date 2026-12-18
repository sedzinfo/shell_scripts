#!/usr/bin/env bash
# Builds the pkgdown website of every R package in ~/GitHub (or the folder
# given) that has a _pkgdown.yml, one after the other, into the folder the site
# is published from (docs/, or the destination in _pkgdown.yml). Before a build it
# deletes the stale caches of the package's articles, which would show what old
# code printed (r_article_caches_stale_all.sh). It reports which builds failed and
# which repositories have changed files in their site, to commit and push. It lists
# the sites and asks first. Nothing is committed or pushed.
#   r_pkgdown_all.sh [folder] [package ...]   every package, or only the ones named
#   r_pkgdown_all.sh --no-examples            without running the examples (quicker,
#                                             but the help pages then show none)
#   r_pkgdown_all.sh --yes                    without asking first
# The folder is given as a path (~/GitHub, ., ../work): a plain word is a package.
# A package is a folder with a DESCRIPTION: a repository, or a folder in one
# (rwf/rwf). Mirror repositories with the same package (crypto and golemcrypto)
# each get their own site. The exit code is 1 if any build failed.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

root="$HOME/GitHub"; examples=TRUE; yes=0; only=(); root_given=0
for arg in "$@"; do
  case "$arg" in
    --no-examples) examples=FALSE ;;
    --yes)         yes=1 ;;
    -h|--help)     sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    -*)            echo "Unknown option: $arg (see --help)"; exit 1 ;;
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
here=$(cd "$(dirname "$0")" && pwd)

# R and pkgdown are needed, so without them it stops; pandoc renders the articles
check_packages 'Rscript:r-base-dev:runs R' 'pandoc:pandoc:the articles (vignettes)'
command -v Rscript > /dev/null || exit 1
if ! Rscript -e 'quit(status = as.integer(!requireNamespace("pkgdown", quietly = TRUE)))' 2> /dev/null; then
  echo "The R package pkgdown is not installed."
  yes_no "Install it now, into your R library?" || exit 1
  # on one line: Rscript on Windows (Git Bash) runs only the first line of the code after -e
  Rscript -e 'lib <- Sys.getenv("R_LIBS_USER"); dir.create(lib, recursive = TRUE, showWarnings = FALSE); install.packages("pkgdown", lib = lib, repos = "https://cloud.r-project.org")' || exit 1
fi

# the packages: every folder with a DESCRIPTION, by folder, as each repository
# publishes its own site; pkgdown_site in lib/helpers.sh finds its configuration
dirs=(); no_config=()
while IFS= read -r description; do
  dir=$(dirname "$description")
  name=$(package_name "$description")
  [ -n "$name" ] || continue
  wanted "$name" "$(basename "$dir")" || continue
  if ! pkgdown_site "$dir" > /dev/null; then
    no_config+=("$(relative "$dir")")
  else
    dirs+=("$dir")
  fi
done < <(package_files "$root")
if [ ${#dirs[@]} -eq 0 ]; then
  echo "No R packages with a _pkgdown.yml${only[*]:+ named ${only[*]}} in $root"
  [ ${#no_config[@]} -gt 0 ] && echo "Without one: ${no_config[*]} (pkgdown::use_pkgdown() sets one up)"
  exit 1
fi

out="${XDG_CACHE_HOME:-$HOME/.cache}/r_pkgdown_all"
mkdir -p "$out"

echo "Building ${#dirs[@]} site(s) in $root; logs in $out"
# the question before anything is written
if [ $yes -eq 0 ]; then
  echo "Their sites are built anew: $(for dir in "${dirs[@]}"; do printf '%s ' "$(relative "$dir")"; done)"
  echo "Stale caches of their articles are deleted first (r_article_caches_stale_all.sh lists them)"
  if [ ! -t 0 ]; then
    echo "Not a terminal, so nothing can be asked: add --yes to build them"; exit 1
  fi
  yes_no "Build them?" || { echo "Nothing was changed"; exit 0; }
fi
[ ${#no_config[@]} -gt 0 ] && echo "Skipped, no _pkgdown.yml (pkgdown::use_pkgdown() sets one up): ${no_config[*]}"

# the script that finds the stale caches of articles, on one package: its folder, its name and
# the options. With bash, so that it runs also where git left out its executable bit
article_caches() { bash "$here/r_article_caches_stale_all.sh" "$@"; }

failed=(); to_commit=(); example_errors=(); summary=()
for dir in "${dirs[@]}"; do
  label=$(relative "$dir")
  name=$(awk -F': *' '$1 == "Package" { sub(/[ \t\r]+$/, "", $2); print $2; exit }' "$dir/DESCRIPTION")
  log="$out/${label//\//_}.log"
  # the site's folder: destination in _pkgdown.yml, relative to the package, or docs
  site=$(pkgdown_site "$dir")
  echo
  banner "${bold}$name${reset}  ($label -> $(relative "$site"))"
  start=$SECONDS

  # knitr uses the cache of a chunk again even when a function that the chunk calls has changed,
  # and the new site would show what its old code printed: the stale caches are deleted first,
  # and when one cannot be, nothing is built. pkgdown then installs the package in a temporary
  # library and builds in a new R process
  touch "$out/.start"
  if article_caches "$dir" "$name" --clean --yes > "$log" 2>&1 &&
     Rscript -e "pkgdown::build_site(commandArgs(TRUE)[1], preview = FALSE, examples = $examples)" "$dir" >> "$log" 2>&1; then
    result="built"; color=$green
    deleted=$(sed -n 's|^  cache deleted: .*/||p' "$log" | paste -sd ' ' -)
    # the caches now fit the code, and recording that tells the next build exactly which
    # functions changed since. Not when code was saved while the site was built: its articles
    # may show the code from before
    if [ -z "$(find "$dir/R" -newer "$out/.start" -print -quit 2> /dev/null)" ]; then
      article_caches "$dir" "$name" --accept >> "$log" 2>&1
    fi
    # an example that fails does not stop pkgdown: the help page shows the error
    # (class r-err), so the pages written now are searched for one, also the ones of
    # the development version (docs/dev/reference)
    broken=$(find "$site" -path '*/reference/*.html' -newer "$out/.start" -exec grep -l 'class="r-err' {} + 2> /dev/null |
      sed 's|.*/||; s/\.html$//' | sort -u | tr '\n' ' ')
    if [ -n "$broken" ]; then
      result="built, examples fail in $(count "$(wc -w <<< "$broken")" page)"; color=$yellow
      example_errors+=("$label: $broken")
    fi
    changed=$(git -C "$dir" status --porcelain -- "$site" 2> /dev/null | wc -l)
    if [ "$changed" -gt 0 ]; then
      top=$(git -C "$dir" rev-parse --show-toplevel 2> /dev/null) && to_commit+=("${top##*/}")
      result="$result, $(count "$changed" "changed file")"
    fi
    echo "  ${color}$result${reset}"
    [ -n "$deleted" ] && echo "    stale article caches deleted first: $deleted"
    [ -n "$broken" ] && echo "    ${yellow}examples with errors: $broken${reset}"
    # pkgdown's warnings (lines starting with ! or ✖), such as missing alt-text or
    # topics missing from the reference index
    grep -E '^(!|✖) ' "$log" | sort -u | head -n 10 | sed "s/^/    ${yellow}/; s/\$/${reset}/"
  else
    result="failed"
    failed+=("$name ($label)")
    echo "  ${red}failed${reset}; the end of $log:"
    tail -n 15 "$log" | sed 's/^/    /'
  fi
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
if [ ${#example_errors[@]} -gt 0 ]; then
  echo "${yellow}Examples with errors (the help page shows the error):${reset}"
  printf '  %s\n' "${example_errors[@]}"
  echo
fi
if [ ${#to_commit[@]} -gt 0 ]; then
  echo "Changed sites, to commit and push for GitHub Pages: $(printf '%s\n' "${to_commit[@]}" | sort -u | tr '\n' ' ')"
  [ "$examples" = FALSE ] &&
    echo "${yellow}  built with --no-examples, so their help pages show no examples: build again without it before committing${reset}"
  echo
fi
# nothing was done for the ones without a _pkgdown.yml
totals packages $((${#dirs[@]} - ${#failed[@]})) ${#failed[@]} ${#no_config[@]}
[ ${#failed[@]} -eq 0 ]
