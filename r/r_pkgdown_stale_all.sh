#!/usr/bin/env bash
# Finds the pkgdown websites that are out of date: for every R package in ~/GitHub (or the
# folder given) with a _pkgdown.yml, it compares when the site was built (last_built in
# docs/pkgdown.yml, or the last commit of docs/ when later, as a lazy build does not rewrite
# last_built) with the last change to what the site shows:
# R/, man/, README.md, DESCRIPTION, NEWS.md, _pkgdown.yml, pkgdown/ and vignettes/.
# Nothing is changed.
#   r_pkgdown_stale_all.sh [folder] [package ...]   every package, or only the ones named
# The changes are dated by their commits, not by the dates of the files, which a git pull
# or a clone rewrites; uncommitted changes by the date of the file. Each site is:
#   up to date      built after the last change
#   stale           changed since it was built: the files changed are listed
#   never built     no docs/pkgdown.yml
#   not pushed      built, but the site has uncommitted changes: GitHub shows the old one
# A site whose folder git ignores, and that a workflow builds and publishes (one that runs
# pkgdown, such as pkgdown.yaml), is what the latest successful run of that workflow on the
# default branch built, not the preview here: it is compared with the commit that run built,
# and every uncommitted change counts. Its latest run is shown when it failed (which counts
# too) or still runs. Such a site can also be:
#   behind          GitHub built a commit that this branch does not have: git pull
#   unknown         GitHub could not be asked
# Asking GitHub needs curl and jq, and for a private repository a token: GITHUB_TOKEN, or the
# GitHub CLI's when it is logged in (gh auth login).
# r_pkgdown_all.sh <package> (or r_prepare_all.sh <package> --only pkgdown) builds it again.
# The folder is given as a path (~/GitHub, ., ../work): a plain word is a package. The exit
# code is 1 if any site is stale, never built, not pushed, behind or unknown, or the latest
# run of its workflow failed.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

root="$HOME/GitHub"; only=(); root_given=0
for arg in "$@"; do
  case "$arg" in
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    -*)        echo "Unknown option: $arg (see --help)"; exit 1 ;;
    *)
      if [ $root_given -eq 0 ] && [[ "$arg" == */* || "$arg" == '~' || "$arg" == . || "$arg" == .. ]]; then
        root="${arg/#\~/$HOME}"; root_given=1
      else
        only+=("$arg")
      fi ;;
  esac
done
ask_folder
root=$(cd "$root" && pwd)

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
github_ready=""; token=""; config=()
github_setup() {
  if [ -z "$github_ready" ]; then
    check_packages 'curl:curl:asks GitHub for the runs' 'jq:jq:reads the answers'
    github_ready=no
    command -v curl > /dev/null && command -v jq > /dev/null && github_ready=yes
    # the token: GITHUB_TOKEN, else the GitHub CLI's when it is logged in. curl gets it on its
    # standard input, so that it is not in the list of processes, which others can see
    token="${GITHUB_TOKEN:-}"
    if [ -z "$token" ] && command -v gh > /dev/null; then
      token=$(gh auth token 2> /dev/null)
    fi
    config=('header = "Accept: application/vnd.github+json"' 'header = "X-GitHub-Api-Version: 2022-11-28"')
    [ -n "$token" ] && config+=("header = \"Authorization: Bearer $token\"")
  fi
  [ "$github_ready" = yes ]
}

# asks GitHub for https://api.github.com/$1 and puts the answer in $answer. Returns 0; 4 when
# GitHub has no such thing; or 1, with the reason in $api_error. After a token GitHub
# refuses, or its limit of requests, the questions that follow are not asked
api_error=""; api_stop=0
api() {
  local code
  answer=""
  [ $api_stop -eq 1 ] && return 1
  answer=$(printf '%s\n' "${config[@]}" |
           curl -sL --retry 2 --max-time 30 --config - -w '\n%{http_code}' "https://api.github.com/$1") ||
    { api_error="GitHub could not be reached"; answer=""; return 1; }
  code=${answer##*$'\n'}; answer=${answer%$'\n'*}
  case "$code" in
    200) return 0 ;;
    404) answer=""; return 4 ;;
    401) api_error="GitHub did not accept the token (GITHUB_TOKEN, or the GitHub CLI's: gh auth login)"; api_stop=1 ;;
    403|429)
      if [[ "$answer" == *"rate limit"* ]]; then
        api_error="GitHub's limit of requests an hour was reached"
        [ -z "$token" ] && api_error+=" (60 without a token: gh auth login, or GITHUB_TOKEN)"
        api_stop=1
      else
        api_error="GitHub answered $code: $(jq -r '.message // empty' <<< "$answer" 2> /dev/null)"
      fi ;;
    *) api_error="GitHub answered $code" ;;
  esac
  answer=""
  return 1
}

# a value as a part of an address (a branch such as feature/x)
uri() { jq -rn --arg value "$1" '$value | @uri'; }

# the line of a site, and the notes under it
site_line() { printf '%-28s %s\n' "$1" "$2"; }
show_notes() { [ ${#notes[@]} -eq 0 ] || printf '    %s\n' "${notes[@]}"; }

# the site of a package that a workflow publishes: sets built (when the latest run of the
# workflow that went fine ended), site_commit (the commit it built), notes (the latest run,
# when it failed or still runs), failed and running (1 when it did), and actions (the page of
# the workflow on GitHub). Without such a run, or when GitHub cannot tell, it shows the
# site's line itself and returns 1
github_site() {
  local dir=$1 label=$2 name url slug branch status result started sha link finished
  name=$(basename "$3")
  notes=(); failed=0; running=0; actions=""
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
      failed=1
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

# rebuild: 1 when a site built here needs attention, which r_pkgdown_all.sh builds again
attention=0; checked=0; rebuild=0
while IFS= read -r yml; do
  dir=$(dirname "$yml"); label="$(relative "$dir")"
  name=$(awk -F': *' '$1 == "Package" { sub(/[ \t\r]+$/, "", $2); print $2; exit }' "$dir/DESCRIPTION" 2> /dev/null)
  [ -n "$name" ] || continue
  wanted "$name" "$(basename "$dir")" || continue
  checked=$((checked + 1))
  # the folder the site is built into: destination in _pkgdown.yml, or docs
  dest=$(awk -F': *' '/^destination:/ { gsub(/["'\''\r]/, "", $2); sub(/[ \t]+#.*$/, "", $2); print $2; exit }' "$yml")
  dest=${dest:-docs}
  # a site that git ignores and a workflow publishes: what GitHub built, not the preview here
  workflow=$(pkgdown_workflow "$dir" "$dest")
  if [ -n "$workflow" ]; then
    github_site "$dir" "$label" "$workflow" || { attention=$((attention + 1)); continue; }
  else
    notes=(); failed=0; running=0
    built_line=$(sed -n 's/^last_built: *//p' "$dir/$dest/pkgdown.yml" 2> /dev/null | head -n 1 | tr -d '\r')
    if [ -z "$built_line" ]; then
      printf '%-28s %s\n' "$label" "${red}never built${reset} (no $dest/pkgdown.yml)"
      attention=$((attention + 1)); rebuild=1; continue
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
    if [ -z "$(git -C "$dir" status --porcelain -- "$dest" 2> /dev/null)" ] &&
       [ -n "$(git -C "$dir" ls-files -- "$dest" 2> /dev/null | head -n 1)" ]; then
      site_commit=$(git -C "$dir" log -1 --format=%H -- "$dest" 2> /dev/null)
      t=$(git -C "$dir" log -1 --format=%ct -- "$dest" 2> /dev/null)
      [ -n "$t" ] && [ "$t" -gt "$built" ] && built=$t
    else
      while IFS= read -r -d '' entry; do
        [ -e "$dir/${entry:3}" ] || continue
        t=$(stat -c %Y "$dir/${entry:3}"); [ "$t" -gt "$built" ] && built=$t
      done < <(git -C "$dir" status --porcelain -z --untracked-files=all -- "$dest" 2> /dev/null)
    fi
  fi
  if [ -n "$site_commit" ]; then
    changed=$(git -C "$dir" diff --name-only "$site_commit" HEAD -- "${sources[@]}" 2> /dev/null | sort -u)
  else
    changed=$(git -C "$dir" log --since="@$built" --format= --name-only -- "${sources[@]}" 2> /dev/null | sed '/^$/d' | sort -u)
  fi
  latest=$(git -C "$dir" log -1 --format=%ct -- "${sources[@]}" 2> /dev/null)
  latest=${latest:-0}
  while IFS= read -r -d '' entry; do
    file=${entry:3}
    [ -e "$dir/$file" ] || continue
    t=$(stat -c %Y "$dir/$file")
    # GitHub builds only what is committed: there every uncommitted change counts
    if [ -n "$workflow" ] || [ "$t" -gt "$built" ]; then changed+=$'\n'"$file (uncommitted)"; fi
    [ "$t" -gt "$latest" ] && latest=$t
  done < <(git -C "$dir" status --porcelain -z --untracked-files=all -- "${sources[@]}" 2> /dev/null)
  changed=$(printf '%s\n' "$changed" | sed '/^$/d' | sort -u)
  # a site built locally but not committed is not what GitHub shows
  unpushed=$(git -C "$dir" status --porcelain -- "$dest" 2> /dev/null | wc -l)

  on=""; [ -n "$workflow" ] && on=" on GitHub"

  if [ -n "$changed" ]; then
    n=$(printf '%s\n' "$changed" | wc -l)
    printf '%-28s %s\n' "$label" "${red}stale${reset}: built $(when "$built")$on, $n file(s) changed since, the last $(when "$latest")"
    printf '%s\n' "$changed" | head -n 8 | sed 's/^/    /'
    [ "$n" -gt 8 ] && echo "    ... and $((n - 8)) more"
    # what brings a site that GitHub builds up to date (unless it is being built)
    if [ -z "$workflow" ]; then
      rebuild=1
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
    printf '%-28s %s\n' "$label" "${yellow}not pushed${reset}: built $(when "$built"), $unpushed file(s) of $dest/ not committed"
    attention=$((attention + 1)); rebuild=1
  else
    printf '%-28s %s\n' "$label" "${green}up to date${reset} (built $(when "$built")$on)"
    # a failed latest run counts, even when the site is up to date
    [ "$failed" -eq 1 ] && attention=$((attention + 1))
  fi
  show_notes
done < <(find "$root" -maxdepth 3 \( -name .git -o -name '*.Rcheck' -o -name renv -o -name node_modules -o -name docs \) -prune \
           -o -name _pkgdown.yml -type f -print | sort)

echo
if [ $checked -eq 0 ]; then
  echo "No packages with a _pkgdown.yml${only[*]:+ named ${only[*]}} in $root"; exit 1
elif [ $attention -eq 0 ]; then
  echo "${green}All $checked site(s) are up to date${reset}"
else
  if [ $rebuild -eq 1 ]; then
    echo "$attention of $checked site(s) need attention: r_pkgdown_all.sh <package> builds a site again, then commit and push it"
  else
    echo "$attention of $checked site(s) need attention: see above"
  fi
  exit 1
fi
