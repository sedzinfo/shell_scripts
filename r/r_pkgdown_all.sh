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
#   r_pkgdown_all.sh --check                  only lists which sites are out of date:
#                                             nothing is changed
#   r_pkgdown_all.sh --stale                  lists them, then builds only the sites that
#                                             are stale or were never built
# The folder is given as a path (~/GitHub, ., ../work): a plain word is a package.
# A package is a folder with a DESCRIPTION: a repository, or a folder in one
# (rwf/rwf). Mirror repositories with the same package (crypto and golemcrypto)
# each get their own site. The exit code is 1 if any build failed, or if no package is found.
# --check and --stale compare when a site was built (last_built in docs/pkgdown.yml, or
# the last commit of docs/ when later, as a lazy build does not rewrite last_built) with
# the last change to what it shows: R/, man/, README.md, DESCRIPTION, NEWS.md,
# _pkgdown.yml, pkgdown/ and vignettes/. The changes are dated by their commits, not by
# the dates of the files, which a git pull or a clone rewrites; uncommitted changes by the
# date of the file. Each site is:
#   up to date      built after the last change
#   stale           changed since it was built: the files changed are listed
#   never built     no docs/pkgdown.yml
#   not pushed      built, but the site is not committed, or not pushed yet: GitHub shows
#                   the old one
# A site whose folder git ignores, and that a workflow builds and publishes (one that runs
# pkgdown, such as pkgdown.yaml), is what the latest successful run of that workflow on the
# default branch built, not the preview here: it is compared with the commit that run built,
# and every uncommitted change counts. Its latest run is shown when it failed (which counts
# too) or still runs. Such a site can also be:
#   behind          GitHub built a commit that this branch does not have: git pull
#   unknown         GitHub could not be asked
# Asking GitHub needs curl and jq, and for a private repository a token: GITHUB_TOKEN, or the
# GitHub CLI's when it is logged in (gh auth login).
# --stale does not build such a site here, as its workflow does. With --check the exit code
# is 1 if any site is stale, never built, not pushed, behind or unknown, or the latest run
# of its workflow failed.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

root="$HOME/GitHub"; examples=TRUE; yes=0; check=0; stale=0; only=(); root_given=0
for arg in "$@"; do
  case "$arg" in
    --no-examples) examples=FALSE ;;
    --yes)         yes=1 ;;
    --check)       check=1 ;;
    --stale)       stale=1 ;;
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
# none with a _pkgdown.yml: nothing to do for them, which is no failure; finding no
# package at all is one, as a name or the folder is then wrong
if [ ${#dirs[@]} -eq 0 ]; then
  banner "${bold}Summary${reset}"
  echo "No R packages with a _pkgdown.yml${only[*]:+ named ${only[*]}} in $root"
  [ ${#no_config[@]} -eq 0 ] && exit 1
  echo "Without one: ${no_config[*]} (pkgdown::use_pkgdown() sets one up)"
  if [ $check -eq 0 ]; then
    echo
    totals packages 0 0 ${#no_config[@]}
  fi
  exit 0
fi

# what a site shows
sources=(R man README.md DESCRIPTION NEWS.md _pkgdown.yml pkgdown vignettes)
when() { date -d "@$1" '+%d/%m/%Y %H:%M'; }

# the workflow that builds and publishes the site of a package whose site folder git
# ignores: the first in .github/workflows that runs pkgdown (not in its comments); nothing
# for the other sites
pkgdown_workflow() {
  local top file
  git -C "$1" check-ignore -q "$2/" 2> /dev/null || return 0
  top=$(git -C "$1" rev-parse --show-toplevel 2> /dev/null) || return 0
  for file in "$top"/.github/workflows/*.yml "$top"/.github/workflows/*.yaml; do
    [ -f "$file" ] || continue
    if sed '/^[[:space:]]*#/d' "$file" | grep -q 'pkgdown::'; then echo "$file"; return 0; fi
  done
}

# GitHub is asked only for such a site: the first time, curl and jq are looked for and the
# token is read. Returns 1 when curl or jq is missing
github_ready=""
github_setup() {
  if [ -z "$github_ready" ]; then
    check_packages 'curl:curl:asks GitHub for the runs' 'jq:jq:reads the answers'
    github_ready=no
    command -v curl > /dev/null && command -v jq > /dev/null && github_ready=yes
    token=$(github_token)
  fi
  [ "$github_ready" = yes ]
}

# the line of a site, and the notes under it
site_line() { printf '%-28s %s\n' "$1" "$2"; }
show_notes() { [ ${#notes[@]} -eq 0 ] || printf '    %s\n' "${notes[@]}"; }

# the site of a package that a workflow publishes: sets built (when the latest run of the
# workflow that went fine ended), site_commit (the commit it built), notes (the latest run,
# when it failed or still runs), run_failed and running (1 when it did), and actions (the page of
# the workflow on GitHub). Without such a run, or when GitHub cannot tell, it shows the
# site's line itself and returns 1
github_site() {
  local dir=$1 label=$2 name url slug branch status result started sha link finished
  name=$(basename "$3")
  notes=(); run_failed=0; running=0; actions=""
  url=$(git -C "$dir" remote get-url origin 2> /dev/null); url=${url%/}
  slug=""
  [[ "$url" =~ github\.com[:/]+([^/]+)/([^/]+)$ ]] && slug="${BASH_REMATCH[1]}/${BASH_REMATCH[2]%.git}"
  if [ -z "$slug" ]; then
    site_line "$label" "${red}unknown${reset}: $name publishes the site, but origin is not on GitHub"
    return 1
  fi
  if ! github_setup; then
    site_line "$label" "${red}unknown${reset}: $name publishes the site, and asking GitHub needs curl and jq"
    return 1
  fi

  # the default branch, which the workflow publishes
  api "repos/$slug"; status=$?
  if [ $status -eq 4 ]; then
    api_error="$slug is not on GitHub"
    [ -z "$token" ] && api_error+=" (a private repository needs a token)"
  fi
  if [ $status -ne 0 ]; then
    site_line "$label" "${red}unknown${reset}: $api_error"
    return 1
  fi
  branch=$(jq -r '.default_branch' <<< "$answer")
  actions="https://github.com/$slug/actions/workflows/$name"

  # its latest run there and, when that did not go fine, the latest that did: the site is
  # what that one built
  api "repos/$slug/actions/workflows/$(uri "$name")/runs?branch=$(uri "$branch")&per_page=1"; status=$?
  if [ $status -eq 4 ]; then
    site_line "$label" "${red}not pushed${reset}: GitHub does not have $name yet"
    return 1
  elif [ $status -ne 0 ]; then
    site_line "$label" "${red}unknown${reset}: $api_error"
    return 1
  fi
  IFS=$'\t' read -r result started sha link < <(jq -r '
    .workflow_runs[0] // empty | [.conclusion // .status, .created_at, .head_sha, .html_url] | @tsv' <<< "$answer")
  case "$result" in
    "")
      site_line "$label" "${red}never built${reset}: $name has never run on $branch: Run workflow on $actions"
      return 1 ;;
    success) ;;
    in_progress|queued|waiting|requested|pending)
      running=1
      notes+=("${yellow}$name is building ${sha:0:7} now${reset} (started $(when "$(date -d "$started" +%s)")): run this again in a few minutes") ;;
    *)
      run_failed=1
      notes+=("${red}the latest run of $name, of ${sha:0:7}, ended in $result${reset}: $link") ;;
  esac
  if [ "$result" != success ] &&
     ! api "repos/$slug/actions/workflows/$(uri "$name")/runs?branch=$(uri "$branch")&status=success&per_page=1"; then
    site_line "$label" "${red}unknown${reset}: $api_error"
    return 1
  fi
  IFS=$'\t' read -r sha finished < <(jq -r '.workflow_runs[0] // empty | [.head_sha, .updated_at] | @tsv' <<< "$answer")
  if [ -z "$sha" ]; then
    site_line "$label" "${red}never built${reset}: no run of $name on $branch went fine"
    show_notes
    return 1
  fi
  # the commit that run built is in this branch, or GitHub has commits that are not here
  if ! git -C "$dir" merge-base --is-ancestor "$sha" HEAD 2> /dev/null; then
    site_line "$label" "${yellow}behind${reset}: GitHub built ${sha:0:7}, which this branch does not have: git pull, then run this again"
    show_notes
    return 1
  fi
  built=$(date -d "$finished" +%s); site_commit=$sha
}

# lists the site of each package in dirs: up to date, or what it needs. Sets attention (how many
# need something) and stale_dirs (the packages whose site is built here and is out of date)
check_sites() {
  local dir top label site shown workflow built_line built t entry changed latest file unpushed ahead on n
  attention=0; stale_dirs=()
  banner "Sites"
  for dir in "${dirs[@]}"; do
    label=$(relative "$dir")
    # git status gives its files from the top of the repository, also for a package in a folder of it
    top=$(git -C "$dir" rev-parse --show-toplevel 2> /dev/null)
    # the folder the site is built into: destination in _pkgdown.yml, or docs
    site=$(pkgdown_site "$dir"); shown=$(relative "$site")
    # a site that git ignores and a workflow publishes: what GitHub built, not the preview here
    workflow=$(pkgdown_workflow "$dir" "$site")
    if [ -n "$workflow" ]; then
      github_site "$dir" "$label" "$workflow" || { attention=$((attention + 1)); continue; }
    else
      notes=(); run_failed=0; running=0
      built_line=$(sed -n 's/^last_built: *//p' "$site/pkgdown.yml" 2> /dev/null | head -n 1 | tr -d '\r')
      if [ -z "$built_line" ]; then
        printf '%-28s %s\n' "$label" "${red}never built${reset} (no $shown/pkgdown.yml)"
        attention=$((attention + 1)); stale_dirs+=("$dir"); continue
      fi
      built=$(date -d "$built_line" +%s)

      # what changed since the site: when the built site is committed, the commits after the one
      # that brought it (what was committed with it, or before, is in it); when it is built but
      # not committed, the commits after it was built. Uncommitted files by their date
      # a lazy build (build_site(lazy = TRUE)) does not rewrite last_built: the site is as new
      # as the last commit of anything in it, or, built but not committed, its newest file
      # A site that git ignores (one that GitHub Actions builds and publishes) has no commit, as
      # its folder has no file in git, only the commit that took it out of git, if any
      site_commit=""
      if [ -z "$(git -C "$dir" status --porcelain -- "$site" 2> /dev/null)" ] &&
         [ -n "$(git -C "$dir" ls-files -- "$site" 2> /dev/null | head -n 1)" ]; then
        site_commit=$(git -C "$dir" log -1 --format=%H -- "$site" 2> /dev/null)
        t=$(git -C "$dir" log -1 --format=%ct -- "$site" 2> /dev/null)
        [ -n "$t" ] && [ "$t" -gt "$built" ] && built=$t
      else
        while IFS= read -r -d '' entry; do
          [ -e "$top/${entry:3}" ] || continue
          t=$(stat -c %Y "$top/${entry:3}"); [ "$t" -gt "$built" ] && built=$t
        done < <(git -C "$dir" status --porcelain -z --untracked-files=all -- "$site" 2> /dev/null)
      fi
    fi
    if [ -n "$site_commit" ]; then
      changed=$(git -C "$dir" diff --name-only "$site_commit" HEAD -- "${sources[@]}" 2> /dev/null | LC_ALL=C sort -u)
    else
      changed=$(git -C "$dir" log --since="@$built" --format= --name-only -- "${sources[@]}" 2> /dev/null | sed '/^$/d' | LC_ALL=C sort -u)
    fi
    latest=$(git -C "$dir" log -1 --format=%ct -- "${sources[@]}" 2> /dev/null)
    latest=${latest:-0}
    while IFS= read -r -d '' entry; do
      file=${entry:3}
      [ -e "$top/$file" ] || continue
      t=$(stat -c %Y "$top/$file")
      # GitHub builds only what is committed: there every uncommitted change counts
      if [ -n "$workflow" ] || [ "$t" -gt "$built" ]; then changed+=$'\n'"$file (uncommitted)"; fi
      [ "$t" -gt "$latest" ] && latest=$t
    done < <(git -C "$dir" status --porcelain -z --untracked-files=all -- "${sources[@]}" 2> /dev/null)
    # each once, sorted by letter code, so that this and the .ps1 show the same 8 of a long list
    changed=$(printf '%s\n' "$changed" | sed '/^$/d' | LC_ALL=C sort -u)
    # a site built locally but not committed, or committed but not pushed, is not what GitHub
    # shows (a branch that was never pushed has nothing to compare with)
    unpushed=$(git -C "$dir" status --porcelain -- "$site" 2> /dev/null | wc -l)
    ahead=$(git -C "$dir" rev-list --count '@{upstream}..HEAD' -- "$site" 2> /dev/null)

    on=""; [ -n "$workflow" ] && on=" on GitHub"

    if [ -n "$changed" ]; then
      n=$(printf '%s\n' "$changed" | wc -l)
      printf '%-28s %s\n' "$label" "${red}stale${reset}: built $(when "$built")$on, $n file(s) changed since, the last $(when "$latest")"
      printf '%s\n' "$changed" | head -n 8 | sed 's/^/    /'
      [ "$n" -gt 8 ] && echo "    ... and $((n - 8)) more"
      # what brings a site that GitHub builds up to date (unless it is being built)
      if [ -z "$workflow" ]; then
        stale_dirs+=("$dir")
      elif [ $running -eq 0 ]; then
        if grep -q ' (uncommitted)$' <<< "$changed"; then
          echo "    commit and push: $(basename "$workflow") builds the site on GitHub"
        elif [ "$(git -C "$dir" rev-list --count '@{upstream}..HEAD' 2> /dev/null)" != 0 ]; then
          echo "    push: $(basename "$workflow") builds the site on GitHub"
        else
          echo "    $(basename "$workflow") has not built the latest commit: Run workflow on $actions"
        fi
      fi
      attention=$((attention + 1))
    elif [ "$unpushed" -gt 0 ]; then
      printf '%-28s %s\n' "$label" "${yellow}not pushed${reset}: built $(when "$built"), $unpushed file(s) of $shown/ not committed"
      attention=$((attention + 1))
    elif [ "${ahead:-0}" -gt 0 ]; then
      printf '%-28s %s\n' "$label" "${yellow}not pushed${reset}: built $(when "$built"), $(count "$ahead" commit) of $shown/ not pushed"
      attention=$((attention + 1))
    else
      printf '%-28s %s\n' "$label" "${green}up to date${reset} (built $(when "$built")$on)"
      # a failed latest run counts, even when the site is up to date
      [ "$run_failed" -eq 1 ] && attention=$((attention + 1))
    fi
    show_notes
  done
}

# --check and --stale: the list of sites. --check ends here, and --stale goes on with the ones
# that are out of date
current=0
if [ $check -eq 1 ] || [ $stale -eq 1 ]; then
  check_sites
  echo
fi
if [ $check -eq 1 ]; then
  banner "${bold}Summary${reset}"
  if [ $attention -eq 0 ]; then
    echo "${green}All ${#dirs[@]} site(s) are up to date${reset}"; exit 0
  elif [ ${#stale_dirs[@]} -gt 0 ]; then
    echo "$attention of ${#dirs[@]} site(s) need attention: r_pkgdown_all.sh --stale builds the ones that are out of date, then commit and push them"
  else
    echo "$attention of ${#dirs[@]} site(s) need attention: see above"
  fi
  exit 1
elif [ $stale -eq 1 ]; then
  current=$((${#dirs[@]} - ${#stale_dirs[@]})); dirs=("${stale_dirs[@]}")
  if [ ${#dirs[@]} -eq 0 ]; then
    banner "${bold}Summary${reset}"
    echo "No site to build"
    [ $attention -gt 0 ] && echo "$attention of $current site(s) need something else: see above"
    echo
    totals packages 0 0 $((current + ${#no_config[@]}))
    exit 0
  fi
fi

# R and pkgdown are needed, so without them it stops; pandoc renders the articles
check_packages 'Rscript:r-base-dev:runs R' 'pandoc:pandoc:the articles (vignettes)'
command -v Rscript > /dev/null || exit 1
if ! Rscript -e 'quit(status = as.integer(!requireNamespace("pkgdown", quietly = TRUE)))' 2> /dev/null; then
  echo "The R package pkgdown is not installed."
  yes_no "Install it now, into your R library?" || exit 1
  # on one line: Rscript on Windows (Git Bash) runs only the first line of the code after -e
  Rscript -e 'lib <- Sys.getenv("R_LIBS_USER"); dir.create(lib, recursive = TRUE, showWarnings = FALSE); install.packages("pkgdown", lib = lib, repos = "https://cloud.r-project.org")' || exit 1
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
# nothing was done for the ones without a _pkgdown.yml and, with --stale, the ones up to date
totals packages $((${#dirs[@]} - ${#failed[@]})) ${#failed[@]} $((${#no_config[@]} + current))
[ ${#failed[@]} -eq 0 ]
