#!/usr/bin/env bash
# GitHub Actions of every repository of one or more GitHub users or organizations:
# the latest run of each workflow, problems first (failed, canceled, timed out),
# then the ones still running, then the ones that passed, and at the end the list
# of repositories with a problem. Archived repositories are left out.
#   git_actions_all.sh                      the repositories of sedzinfo
#   git_actions_all.sh sedzinfo myorg       these users and organizations
#   git_actions_all.sh --problems           only the problems and the runs still running
# Private repositories (and an organization's) are included only with a token:
#   GITHUB_TOKEN=ghp_... git_actions_all.sh
# Without GITHUB_TOKEN, the token of the GitHub CLI (gh auth token) is used when
# it is logged in. Without any token GitHub allows 60 requests an hour, one per
# repository. Exits 1 when a latest run has a problem, or when the runs of a
# repository could not be read, so it can run from cron. Needs curl and jq.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

problems_only=false
owners=()
for arg in "$@"; do
  case "$arg" in
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    --problems) problems_only=true ;;
    -*) echo "Unknown option: $arg (see --help)"; exit 2 ;;
    *) owners+=("$arg") ;;
  esac
done
[ ${#owners[@]} -eq 0 ] && owners=(sedzinfo)

# curl and jq are needed, so without them it stops
check_packages 'curl:curl:asks GitHub for the runs' 'jq:jq:reads the answers'
command -v curl > /dev/null && command -v jq > /dev/null || exit 1

banner "Repositories"
token=$(github_token)
me=""
if [ -n "$token" ]; then
  api user || { echo "$api_error"; exit 1; }
  me=$(jq -r .login <<< "$answer")
else
  echo "No token (GITHUB_TOKEN or gh auth login): public repositories only, 60 requests an hour"
fi

# every page of a list from GitHub, as one JSON array in $answer; returns as api does
get_all() {
  local path="$1" page=1 all="[]" sep="?"
  [[ "$path" == *\?* ]] && sep="&"
  while :; do
    api "$path${sep}per_page=100&page=$page" || return
    [ "$(jq 'length' <<< "$answer")" -eq 0 ] && break
    all=$(jq -s 'add' <<< "$all$answer")
    [ "$(jq 'length' <<< "$answer")" -lt 100 ] && break
    page=$((page + 1))
  done
  answer=$all
}

# the repositories of each owner: with a token, the private ones too (the owner's
# own token, or a member's for an organization)
repos=()
for owner in "${owners[@]}"; do
  name=$(uri "$owner")
  api "users/$name"; status=$?
  if [ $status -eq 4 ]; then
    echo "GitHub user or organization not found: $owner"; exit 1
  elif [ $status -ne 0 ]; then
    echo "$api_error"; exit 1
  fi
  kind=$(jq -r .type <<< "$answer")
  if [ "$kind" = "Organization" ]; then
    path="orgs/$name/repos?type=all"
  elif [ -n "$me" ] && [ "${me,,}" = "${owner,,}" ]; then
    path="user/repos?affiliation=owner"
  else
    path="users/$name/repos?type=owner"
  fi
  get_all "$path" || { echo "Could not list the repositories of $owner: ${api_error:-not found}"; exit 1; }
  mapfile -t batch < <(jq -r '.[] | select(.archived | not) | .full_name' <<< "$answer" | sort -f)
  repos+=("${batch[@]}")
done
echo "Checking $(count "${#repos[@]}" repository) of ${owners[*]}"
echo

# the latest run of each workflow of each repository (the last 100 runs are
# enough to find every active workflow), told apart by the workflow file, since
# Dependabot and Copilot give every run a name of its own; one tab-separated
# line per workflow:
# rank (1 problem, 2 running, 3 passed), result, repository, workflow, branch,
# date, link
lines=()
no_actions=()
unreadable=()
# GitHub is asked about all the repositories at once (8 at a time); the answers wait in
# files, or the reason why there is none, read below in the order of the list
answers=$(mktemp -d) || exit 1
trap 'rm -rf "$answers"' EXIT
ask_runs() {
  if api "repos/${repos[$1]}/actions/runs?per_page=100"; then
    printf '%s\n' "$answer" > "$answers/$1"
  else
    printf '%s\n' "${api_error:-not found}" > "$answers/$1.failed"
  fi
}
in_parallel ask_runs "${!repos[@]}"
for i in "${!repos[@]}"; do
  repo=${repos[$i]}
  if [ -e "$answers/$i.failed" ]; then
    unreadable+=("$repo: $(cat "$answers/$i.failed")"); continue
  fi
  mapfile -t runs < <(jq -r --arg repo "$repo" '
    .workflow_runs | group_by(.path)[] | max_by(.created_at)
    | (.conclusion // .status) as $result
    | (if $result == "success" or $result == "skipped" or $result == "neutral" then 3
       elif .conclusion == null then 2 else 1 end) as $rank
    | [$rank, $result, $repo, .name[:30], .head_branch[:16], .created_at[:10], .html_url] | @tsv' < "$answers/$i")
  if [ ${#runs[@]} -eq 0 ]; then
    no_actions+=("$repo")
  else
    lines+=("${runs[@]}")
  fi
done

# problems first, then running, then passed; inside each, by repository
mapfile -t lines < <(printf '%s\n' "${lines[@]}" | grep -v '^$' | sort -t$'\t' -k1,1n -k3,3f -k4,4f)
failed_repos=()
for line in "${lines[@]}"; do
  IFS=$'\t' read -r rank result repo workflow branch date link <<< "$line"
  [ "$rank" = 1 ] && failed_repos+=("$repo")
  $problems_only && [ "$rank" = 3 ] && continue
  printf '%-12s %-40s ' "$result" "$repo"
  pad "$workflow" 30; echo -n ' '; pad "$branch" 16; echo " $date  $link"
done
[ ${#lines[@]} -eq 0 ] && echo "No workflow runs found"

mapfile -t failed_repos < <(printf '%s\n' "${failed_repos[@]}" | grep -v '^$' | sort -fu)
echo
banner "${bold}Summary${reset}"
echo "Repositories with Actions: $(( ${#repos[@]} - ${#no_actions[@]} - ${#unreadable[@]} )), without: ${#no_actions[@]}"
if [ ${#unreadable[@]} -gt 0 ]; then
  echo "Could not read the runs of (${#unreadable[@]}):"
  printf '  %s\n' "${unreadable[@]}"
fi
if [ ${#failed_repos[@]} -gt 0 ]; then
  echo "With a problem (${#failed_repos[@]}):"
  printf '  %s\n' "${failed_repos[@]}"
fi
# a repository whose runs could not be read may have a problem too
[ ${#unreadable[@]} -eq 0 ] && [ ${#failed_repos[@]} -eq 0 ] || exit 1
echo "No problems"
