#!/usr/bin/env bash
# Did the latest build and check of every R package on GitHub Actions go fine? For each R
# package in ~/GitHub (or the folder given), the latest run of the workflows of its
# repository that build or check it, told apart by what they run:
#   build   R CMD build: the source tarball (build-tarball.yml)
#   check   R CMD check, with the tests (R-CMD-check.yaml, r.yml)
# Only the runs of the default branch (main) count, not those of other branches or of pull
# requests. One line per package, with the result of each and when it started:
#   success                          it went fine
#   failure, cancelled, timed_out    shown with the job and step that failed, and the link
#   in_progress, queued              still running: run this again in a few minutes
#   no runs on main                  never ran there (its on: may name another branch)
#   no workflow                      the repository has none that builds, or checks
# The last column is the package on r-universe (https://<owner>.r-universe.dev, the owner of
# the repository), from its public API, without a token:
#   ok 1.2.3                         r-universe built the version of the DESCRIPTION: all fine
#   failed                           its build failed, or a check failed on a platform
#   building                         r-universe is building it now (a run of its Build package)
#   old 1.2.2 (repository has 1.2.3) r-universe has not built the new version yet
#   not on r-universe                the package is not in the universe
#   no answer                        r-universe could not be reached (not a problem)
# Files of the package tracked by Git LFS are shown too: r-universe cannot download them.
#   r_actions_all.sh [folder] [package ...]   every package, or only the ones named
# A package is a folder with a DESCRIPTION: a repository, or a folder in one (rwf/rwf). The
# folder is given as a path (~/GitHub, ., ../work): a plain word is a package.
# The token is GITHUB_TOKEN, else the GitHub CLI's when it is logged in (gh auth login).
# Without one only public repositories are seen, and GitHub allows 60 requests an hour,
# about 3 per package. Nothing is changed. The exit code is 1 when a latest run failed or
# was canceled, a workflow has no runs on main, r-universe failed to build or check the
# package, or GitHub could not be asked. Needs curl and jq.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

root="$HOME/GitHub"; only=(); root_given=0
for arg in "$@"; do
  case "$arg" in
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

# git, curl and jq are needed, so without them it stops
check_packages 'git:git:finds the repositories' 'curl:curl:asks GitHub and r-universe' 'jq:jq:reads the answers'
for program in git curl jq; do command -v "$program" > /dev/null || exit 1; done

# the version of an R package: the Version field of its DESCRIPTION file
package_version() {
  awk -F': *' '$1 == "Version" { sub(/[ \t\r]+$/, "", $2); print $2; exit }' "$1"
}

# the packages: their folders, names, versions and the labels of the table (the folder, and the
# package's name when it is not the folder's)
dirs=(); names=(); versions=(); labels=(); width=7
while IFS= read -r description; do
  dir=$(dirname "$description")
  name=$(package_name "$description")
  [ -n "$name" ] || continue
  wanted "$name" "$(basename "$dir")" || continue
  label="$(relative "$dir")"
  [ "$(basename "$dir")" = "$name" ] || label="$label ($name)"
  dirs+=("$dir"); names+=("$name"); versions+=("$(package_version "$description")"); labels+=("$label")
  [ ${#label} -gt $width ] && width=${#label}
done < <(package_files "$root")
if [ ${#dirs[@]} -eq 0 ]; then
  echo "No R packages${only[*]:+ named ${only[*]}} in $root"; exit 1
fi

token=$(github_token)

# what a workflow does, from what it runs (not its comments): check, build, or nothing
kind_of() {
  local code
  code=$(sed '/^[[:space:]]*#/d' "$1")
  if grep -qiE 'check-r-package|rcmdcheck|R CMD check|devtools::check' <<< "$code"; then
    echo check
  elif grep -qiE 'R CMD build|devtools::build|pkgbuild::build' <<< "$code"; then
    echo build
  fi
}

# the branches a workflow names (under on:), such as [master]
branches_of() {
  sed -e '/^[[:space:]]*#/d' -e 's/[[:space:]]#.*//' "$1" | awk '
    /^[[:space:]]*branches:/ { sub(/^[[:space:]]*branches:[[:space:]]*/, ""); if ($0 != "") print; else list = 1; next }
    list && /^[[:space:]]*-/  { sub(/^[[:space:]]*-[[:space:]]*/, ""); print; next }
                              { list = 0 }' | sort -u | paste -sd ' ' -
}

# the latest run on the default branch of one workflow: sets rank (1 a problem, 2 still
# running, 3 fine) and text (the result and when it started), and adds to details what to
# show under the line
latest_run() {
  local kind=$1 file=$2 slug=$3 branch=$4 name status result created id link when on line
  name=$(basename "$file")
  api "repos/$slug/actions/workflows/$(uri "$name")/runs?branch=$(uri "$branch")&per_page=1"; status=$?
  if [ $status -eq 4 ]; then
    rank=1; text="not on GitHub"
    details+=("$kind: GitHub does not have $name yet: push it")
    return
  elif [ $status -ne 0 ]; then
    rank=1; text="unknown"
    return
  fi
  IFS=$'\t' read -r result created id link < <(jq -r '
    .workflow_runs[0] // empty | [.conclusion // .status, .created_at, .id, .html_url] | @tsv' <<< "$answer")
  if [ -z "$result" ]; then
    rank=1; text="no runs on $branch"
    on=$(branches_of "$file")
    if [ -n "$on" ] && ! grep -qwF -- "$branch" <<< "$on"; then
      details+=("$kind: $name runs only on the branches $on, not on $branch")
    else
      details+=("$kind: $name has never run on $branch: start it with Run workflow on https://github.com/$slug/actions/workflows/$name")
    fi
    return
  fi
  when=$(date -d "$created" '+%d/%m %H:%M' 2> /dev/null) || when=${created:0:10}
  printf -v text '%-11s %s' "$result" "$when"
  case "$result" in
    success|skipped|neutral) rank=3 ;;
    in_progress|queued|waiting|requested|pending) rank=2 ;;
    *)
      rank=1
      details+=("$kind $result: $link")
      # the jobs that failed, each with the step it failed at
      if [ "$result" = failure ] || [ "$result" = timed_out ]; then
        if api "repos/$slug/actions/runs/$id/jobs?per_page=100"; then
          while IFS= read -r line; do details+=("  $line"); done < <(jq -r '
            .jobs[] | select(.conclusion == "failure" or .conclusion == "timed_out")
            | "\(.name): \([.steps[]? | select(.conclusion == "failure" or .conclusion == "timed_out") | .name][0] // .conclusion)"' <<< "$answer")
        fi
      fi ;;
  esac
}

# asks r-universe for https://$1.r-universe.dev/api/packages/$2 and puts the answer in
# uni_answer. Returns 0; 4 when the universe has no such package (or no such universe); or 1
# when r-universe does not answer, with the reason in uni_reason. A fault of r-universe's (500
# and up) or of the connection is tried again twice; once it does not answer, the questions
# that follow are not asked. No token: the API is public.
uni_answer=""; uni_reason=""; uni_stop=0
universe_get() {
  local code try
  uni_answer=""
  [ $uni_stop -eq 1 ] && return 1
  [[ "$1" =~ ^[A-Za-z0-9-]+$ ]] || return 4
  for try in 1 2 3; do
    if uni_answer=$(curl -sL --compressed --max-time 30 -w '\n%{http_code}' \
                      "https://$1.r-universe.dev/api/packages/$(uri "$2")" 2> /dev/null); then
      code=${uni_answer##*$'\n'}
    else
      code=000
    fi
    uni_answer=${uni_answer%$'\n'*}
    [[ "$code" == [05]* && $try -lt 3 ]] || break
    sleep 3
  done
  case "$code" in
    200) return 0 ;;
    404) uni_answer=""; return 4 ;;
    000) uni_reason="r-universe could not be reached"; uni_stop=1 ;;
    5*)  uni_reason="r-universe answered $code"; uni_stop=1 ;;
    *)   uni_reason="r-universe answered $code" ;;
  esac
  uni_answer=""
  return 1
}

# 0 when the version $1 is older than $2 (1.2-9 is the same as 1.2.9)
version_older() {
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "${1//-/.}" "${2//-/.}" | sort -V | head -n 1)" = "${1//-/.}" ]
}

# the builds of an owner's universe, the latest 100 runs of its Build package workflow on
# GitHub (https://github.com/r-universe/<owner>), newest first and one per line as
# "package version|status|conclusion|when|link", asked once per owner
declare -A universe_runs=()
universe_runs_of() {
  [ -n "${universe_runs[$1]+set}" ] && return
  universe_runs[$1]=""
  if api "repos/r-universe/$1/actions/workflows/build.yml/runs?per_page=100"; then
    universe_runs[$1]=$(jq -r '.workflow_runs[] | [.display_title, .status, .conclusion // "-", .created_at, .html_url] | join("|")' <<< "$answer")
  fi
}

# the package on r-universe, the owner's, as of the version in its DESCRIPTION: sets urank (1 a
# problem, 2 building or not the version yet, 3 fine, 4 not on r-universe, 5 no answer) and
# utext, and adds to details what to show under the line. Its latest build on GitHub counts
# when it is running, and when it failed after the build that r-universe has
universe_state() {
  local owner=$1 name=$2 version=$3 line="" rstatus="" rresult="" rwhen="" rlink=""
  local code uver="" ustatus="" upub="" ulink="" ubad="" failed=0
  universe_runs_of "$owner"
  line=$(awk -F'|' -v title="$name $version" '$1 == title { print; exit }' <<< "${universe_runs[$owner]}")
  [ -n "$line" ] && IFS='|' read -r _ rstatus rresult rwhen rlink <<< "$line"
  [ "$rstatus" = completed ] && [[ "$rresult" == failure || "$rresult" == timed_out ]] && failed=1
  universe_get "$owner" "$name"; code=$?
  if [ -n "$rstatus" ] && [ "$rstatus" != completed ]; then
    urank=2; utext="building"; return
  elif [ $code -eq 1 ]; then
    urank=5; utext="no answer"; return
  elif [ $code -eq 4 ]; then
    if [ $failed -eq 1 ]; then
      urank=1; utext="failed"; details+=("r-universe: the build of $version failed: $rlink")
    else
      urank=4; utext="not on r-universe"
    fi
    return
  fi
  IFS='|' read -r uver ustatus upub ulink ubad < <(jq -r '
    [.Version, ._status, ._published, ._buildurl,
     ([._jobs[]? | select(.check == "ERROR" or .check == "FAIL") | "\(.config) (\(.check))"] | join(", "))]
    | join("|")' <<< "$uni_answer")
  if [ "$uver" != "$version" ]; then
    if [ $failed -eq 1 ]; then
      urank=1; utext="failed"
      details+=("r-universe: the build of $version failed, it still has $uver: $rlink")
    elif version_older "$uver" "$version"; then
      urank=2; utext="old $uver (repository has $version)"
    else
      urank=2; utext="newer $uver (repository has $version)"
    fi
  elif [ "$ustatus" != success ] || [ -n "$ubad" ]; then
    urank=1; utext="failed"
    if [ -n "$ubad" ]; then
      details+=("r-universe: failed on $ubad: $ulink")
    else
      details+=("r-universe: the build failed: $ulink")
    fi
  elif [ $failed -eq 1 ] && [[ "${rwhen:0:19}" > "${upub:0:19}" ]]; then
    urank=1; utext="failed"
    details+=("r-universe: the latest build of $version failed, it still has the earlier one: $rlink")
  else
    urank=3; utext="ok $version"
  fi
}

# the files of a package (its folder) that Git LFS tracks, which r-universe cannot download:
# those of the folder that .gitattributes gives filter=lfs (this works without Git LFS)
lfs_files() {
  git -C "$1" -c core.quotePath=false ls-files -- ':(attr:filter=lfs)' 2> /dev/null
}

# a list as "a, b, c"
join_list() { local out="" item; for item in "$@"; do out+="${out:+, }$item"; done; printf '%s' "$out"; }

echo "${#dirs[@]} R package(s) in $root: the latest run on GitHub of their build and check, and r-universe"
[ -z "$token" ] && echo "No token (GITHUB_TOKEN, or gh auth login): public repositories only, 60 requests an hour"
echo
printf '%-*s  %-24s  %-24s  %s\n' "$width" "package" "build" "check" "r-universe"

declare -A branch_of=()
problems=(); running=(); stale=(); without_build=(); without_check=(); check_failed=0; seen=0; no_answer=0
for i in "${!dirs[@]}"; do
  dir=${dirs[$i]}; short=$(relative "${dirs[$i]}"); details=()
  printf '%-*s  ' "$width" "${labels[$i]}"

  # the repository on GitHub, from its remote origin
  top=$(git -C "$dir" rev-parse --show-toplevel 2> /dev/null)
  url=$(git -C "$dir" remote get-url origin 2> /dev/null); url=${url%/}
  slug=""
  [[ "$url" =~ github\.com[:/]+([^/]+)/([^/]+)$ ]] && slug="${BASH_REMATCH[1]}/${BASH_REMATCH[2]%.git}"
  if [ -z "$top" ]; then
    echo "${grey}not on GitHub (not a git repository)${reset}"; continue
  elif [ -z "$url" ]; then
    echo "${grey}not on GitHub (no remote origin)${reset}"; continue
  elif [ -z "$slug" ]; then
    # without the user name and password an address may hold (https://user:token@host/...)
    echo "${grey}not on GitHub (origin: $(sed -E 's#//[^/@]*@#//#' <<< "$url"))${reset}"; continue
  fi

  # its default branch, asked once per repository
  if [ -z "${branch_of[$slug]:-}" ]; then
    api "repos/$slug"; status=$?
    if [ $status -eq 0 ]; then
      branch_of[$slug]=$(jq -r 'if .archived then ":archived" else .default_branch end' <<< "$answer")
    elif [ $status -eq 4 ]; then
      branch_of[$slug]=":not found"
    else
      branch_of[$slug]=":unknown"
    fi
  fi
  branch=${branch_of[$slug]}
  case "$branch" in
    :archived)
      echo "${grey}archived on GitHub ($slug)${reset}"; continue ;;
    ':not found')
      reason="not found on GitHub ($slug)"
      [ -z "$token" ] && reason+=": a private repository needs a token"
      echo "${red}$reason${reset}"; problems+=("$short"); continue ;;
    :unknown)
      echo "${red}could not ask GitHub${reset}"; problems+=("$short"); continue ;;
  esac

  # its workflows that build and that check, and the latest run of each: with two of a
  # kind, the cell shows the worse
  build_files=(); check_files=()
  for file in "$top"/.github/workflows/*.yml "$top"/.github/workflows/*.yaml; do
    [ -f "$file" ] || continue
    case "$(kind_of "$file")" in
      build) build_files+=("$file") ;;
      check) check_files+=("$file") ;;
    esac
  done
  bad=(); busy=()
  for kind in build check; do
    if [ $kind = build ]; then files=("${build_files[@]}"); else files=("${check_files[@]}"); fi
    cell_rank=4; cell_text="no workflow"
    if [ ${#files[@]} -gt 0 ]; then
      cell_rank=5
      for file in "${files[@]}"; do
        latest_run "$kind" "$file" "$slug" "$branch"
        if [ $rank -lt $cell_rank ]; then cell_rank=$rank; cell_text=$text; fi
        [ $kind = check ] && [[ "$text" == failure* ]] && check_failed=1
      done
    fi
    case $cell_rank in
      1) color=$red; bad+=("$kind") ;;
      2) color=$yellow; busy+=("$kind") ;;
      3) color=$green ;;
      *) color=$grey
         if [ $kind = build ]; then without_build+=("$short"); else without_check+=("$short"); fi ;;
    esac
    [ $cell_rank -le 3 ] && seen=$((seen + 1))
    printf '%s%-24s%s  ' "$color" "$cell_text" "$reset"
  done

  # the package on r-universe, in the universe of the owner of the repository; and what Git
  # LFS tracks in the package, which r-universe cannot download: it is a problem as long as
  # r-universe does not have the package built
  universe_state "${slug%%/*}" "${names[$i]}" "${versions[$i]}"
  case $urank in
    1) color=$red; bad+=("r-universe") ;;
    2) color=$yellow
       if [ "$utext" = building ]; then running+=("$short (r-universe)"); else stale+=("$short"); fi ;;
    3) color=$green ;;
    4) color=$grey ;;
    *) color=$grey; no_answer=1 ;;
  esac
  mapfile -t lfs < <(lfs_files "$dir")
  if [ ${#lfs[@]} -gt 0 ]; then
    details+=("r-universe cannot download the ${#lfs[@]} file(s) of Git LFS in $short: $(join_list "${lfs[@]:0:3}")${lfs[3]:+, ...}")
    if [ $urank -le 2 ]; then color=$red; bad+=("Git LFS"); fi
  fi
  printf '%s%s%s\n' "$color" "$utext" "$reset"
  for line in "${details[@]}"; do printf '    %s\n' "$line"; done
  [ ${#bad[@]} -gt 0 ] && problems+=("$short ($(join_list "${bad[@]}"))")
  [ ${#busy[@]} -gt 0 ] && running+=("$short ($(join_list "${busy[@]}"))")
done

echo
[ -n "$api_error" ] && echo "${red}$api_error${reset}"
[ ${#without_build[@]} -gt 0 ] && echo "${grey}No build workflow: $(join_list "${without_build[@]}")${reset}"
[ ${#without_check[@]} -gt 0 ] && echo "${grey}No check workflow: $(join_list "${without_check[@]}")${reset}"
[ $no_answer -eq 1 ] && echo "${yellow}$uni_reason: r-universe is not looked at${reset}"
[ ${#stale[@]} -gt 0 ] && echo "${yellow}r-universe does not have the version of the repository yet:${reset} $(join_list "${stale[@]}")"
[ ${#running[@]} -gt 0 ] && echo "${yellow}Still running, run this again in a few minutes:${reset} $(join_list "${running[@]}")"
if [ ${#problems[@]} -gt 0 ]; then
  echo "${red}With a problem (${#problems[@]}):${reset} $(join_list "${problems[@]}")"
  [ $check_failed -eq 1 ] && echo "r_cmd_check_all.sh <package> runs the same check here, with R's messages"
  exit 1
fi
if [ $seen -eq 0 ]; then
  echo "Nothing to look at: none of these packages has a build or check workflow on GitHub"; exit 1
elif [ ${#running[@]} -gt 0 ] || [ ${#stale[@]} -gt 0 ] || [ $no_answer -eq 1 ]; then
  echo "${green}No problems so far${reset}"
else
  echo "${green}The latest build and check of every package went fine${reset}"
fi
