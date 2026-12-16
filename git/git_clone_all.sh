#!/usr/bin/env bash
# Clones every repository of a GitHub user into ~/GitHub (or the folder given).
# Repositories that are already there are skipped, so it is safe to run again.
#   git_clone_all.sh [folder] [user]
# Private repositories are included only with a token of that user:
#   GITHUB_TOKEN=ghp_... git_clone_all.sh
# Without GITHUB_TOKEN, the token of the GitHub CLI (gh auth token) is used when
# it is logged in; with no token at all it says that only public ones are listed.
# Needs curl and jq.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

case "${1:-}" in
  -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
esac
root="${1:-$HOME/GitHub}"
user="${2:-sedzinfo}"

ask_folder "Folder to clone into"

# curl and jq are needed, so without them it stops
check_packages 'curl:curl:asks GitHub for the list' 'jq:jq:reads that list'
command -v curl > /dev/null && command -v jq > /dev/null || exit 1

# the list of repositories, 100 per page: with a token of that user, public and
# private; otherwise public only (a token of someone else still raises the limit
# of requests)
path="users/$(uri "$user")/repos?type=owner"
token=$(github_token)
scope="public only: no token (GITHUB_TOKEN=ghp_... or gh auth login for private ones)"
if [ -n "$token" ]; then
  api user || { echo "$api_error"; exit 1; }
  owner=$(jq -r .login <<< "$answer")
  if [ "${owner,,}" = "${user,,}" ]; then
    path="user/repos?affiliation=owner"
    scope="public and private"
  else
    scope="public only: the token is $owner's, not $user's"
  fi
fi

repos=()
page=1
while :; do
  api "$path&per_page=100&page=$page"; status=$?
  if [ $status -eq 4 ]; then
    echo "GitHub user or organization not found: $user"; exit 1
  elif [ $status -ne 0 ]; then
    echo "$api_error"; exit 1
  fi
  mapfile -t batch < <(jq -r '.[] | "\(.name) \(.ssh_url)"' <<< "$answer")
  [ ${#batch[@]} -eq 0 ] && break
  repos+=("${batch[@]}")
  page=$((page + 1))
done
echo "Found $(count "${#repos[@]}" repository) of $user ($scope)"

cloned=(); skipped=(); failed=()

for line in "${repos[@]}"; do
  name="${line%% *}"
  ssh_url="${line#* }"
  if [ -e "$root/$name" ]; then
    skipped+=("$name")
    continue
  fi
  echo
  banner "${bold}$name${reset}"
  if git clone "$ssh_url" "$root/$name"; then
    cloned+=("$name")
  else
    failed+=("$name")
  fi
done

echo
banner "${bold}Summary${reset}"
[ ${#cloned[@]} -gt 0 ] && { echo "Cloned:"; printf '  %s\n' "${cloned[@]}"; echo; }
[ ${#failed[@]} -gt 0 ] && { echo "Failed:"; printf '  %s\n' "${failed[@]}"; echo; }
# nothing was done for the ones that are already there
totals repositories ${#cloned[@]} ${#failed[@]} ${#skipped[@]}
[ ${#failed[@]} -eq 0 ]
