#!/usr/bin/env bash
# Lists the local branches of every git repository in ~/GitHub (or the folder given), except
# the current one and the long-lived ones (the default branch, develop, main, master and
# staging), with the date of their last commit and their state:
#   - merged: all their commits are in origin's default branch, or in origin/develop,
#     origin/main, origin/master or origin/staging; it says into which
#   - upstream gone: the branch was deleted on GitHub, often after a pull request was merged
#   - on GitHub: not merged, but all their commits are on origin
#   - only here: some commits are not on GitHub, on no branch of origin (it says how many)
#   - in worktree: checked out in another worktree (git cannot delete those)
# The ones that can go come first, the oldest first within each state. Nothing is changed;
# the remote branches are fetched first (and the ones deleted on GitHub pruned from the
# local copy of origin, so that "upstream gone" shows), add --no-fetch to skip that.
#   git_branches_all.sh [folder] [repository ...]   every repository, or only the ones named
#   git_branches_all.sh --delete-merged             deletes the local branches that are merged
#   git_branches_all.sh --yes                       with --delete-merged, without asking
#   git_branches_all.sh --no-fetch                  without fetching, e.g. without internet
# --delete-merged lists them, asks, and then deletes only the merged ones: their commits are
# safe on GitHub, and each is shown with the commit it was on, to bring it back with
# git branch name commit. Nothing on GitHub is deleted, and neither is the current branch, a
# branch in a worktree, or a branch whose commits are not all on GitHub. A branch merged on
# GitHub with Squash and merge or Rebase and merge does not show as merged, as its commits
# are not in the target: it shows as upstream gone, or on GitHub. A branch that has no
# commits of its own yet (the same commit as the target) is merged too. Nothing is deleted
# in a repository that could not be fetched, and with --no-fetch the comparison is with the
# last fetch. The exit code is 1 if a branch could not be deleted.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

root="$HOME/GitHub"; delete=0; yes=0; fetch=1; only=(); root_given=0
for arg in "$@"; do
  case "$arg" in
    --delete-merged) delete=1 ;;
    --yes)           yes=1 ;;
    --no-fetch)      fetch=0 ;;
    -h|--help)       sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    -*)              echo "Unknown option: $arg (see --help)"; exit 1 ;;
    *)
      # a path is the folder (a repository's name may also be a folder here)
      if [ $root_given -eq 0 ] && [[ "$arg" == */* || "$arg" == '~' || "$arg" == . || "$arg" == .. ]]; then
        root="${arg/#\~/$HOME}"; root_given=1
      else
        only+=("$arg")
      fi ;;
  esac
done

ask_folder
root=$(cd "$root" && pwd)

# the repositories; a folder that is another worktree of one of them is left out (they share
# their branches, so the same ones would be listed, and deleted, twice), and the folder that
# holds the repository itself comes before one that holds only a worktree of it
candidates=(); repos=(); with_origin=(); declare -A seen=()
if [ -e "$root/.git" ]; then
  # the folder is itself a repository (such as /var/www/html)
  wanted "$(basename "$root")" && candidates+=("$root")
else
  # * and not */: the / would put sedzinfo after sedzinfo.github.io in the C locale
  for dir in "$root"/*; do
    [ -e "$dir/.git" ] || continue
    wanted "$(basename "$dir")" && candidates+=("$dir")
  done
fi
if [ ${#candidates[@]} -eq 0 ]; then
  echo "No git repositories${only[*]:+ named ${only[*]}} in $root"; exit 1
fi
for kind in -d -f; do
  for dir in "${candidates[@]}"; do
    test "$kind" "$dir/.git" || continue
    common=$(cd "$dir" && cd "$(git rev-parse --git-common-dir 2> /dev/null)" 2> /dev/null && pwd -P) || common=$dir
    [ -n "${seen[$common]:-}" ] && continue
    seen[$common]=1
    repos+=("$dir")
  done
done
mapfile -t repos < <(printf '%s\n' "${repos[@]}" | LC_ALL=C sort)
for dir in "${repos[@]}"; do
  git -C "$dir" remote get-url origin > /dev/null 2>&1 && with_origin+=("$dir")
done

# all fetched first, 8 at a time; git deletes the local copy of the branches that were
# deleted on GitHub (fetch.prune), which "upstream gone" needs
if [ $fetch -eq 1 ]; then
  # added after the git settings the environment may already hold, which are put back after
  n=${GIT_CONFIG_COUNT:-0}; had_count=${GIT_CONFIG_COUNT+1}; old_count=${GIT_CONFIG_COUNT:-}
  export GIT_CONFIG_COUNT=$((n + 1)) "GIT_CONFIG_KEY_$n=fetch.prune" "GIT_CONFIG_VALUE_$n=true"
  fetch_all "${with_origin[@]}"
  unset "GIT_CONFIG_KEY_$n" "GIT_CONFIG_VALUE_$n"
  if [ -n "$had_count" ]; then export GIT_CONFIG_COUNT=$old_count; else unset GIT_CONFIG_COUNT; fi
fi

# a number of branches, in the plural unless 1 (count in the lib does not know words that end in ch)
branches() { if [ "$1" -eq 1 ]; then echo "1 ${2:+$2 }branch"; else echo "$1 ${2:+$2 }branches"; fi; }

# one repository: the table of its branches, and the merged ones put on the lists for deleting
# (delete_dirs, delete_repos, delete_branches, delete_targets, delete_shas), with the numbers
# of each state in states
listed=0; shown=0; no_origin=0; unfetched=()
delete_dirs=(); delete_repos=(); delete_branches=(); delete_targets=(); delete_shas=()
states=(0 0 0 0 0 0)   # by rank: merged, upstream gone, on GitHub, only here, in worktree
titles=("" merged "upstream gone" "on GitHub" "only here" "in worktree")
inspect() {
  local dir=$1 repo current default name b sha t up track wt n
  local state detail rank row width=6 day text note="" target
  local stale=0 remote_refs="" targets=() rows=() sorted=() colors=("" "$green" "$yellow" "" "$red" "$grey")
  local -A merged_into=()
  repo=$(basename "$dir")
  current=$(git -C "$dir" symbolic-ref -q --short HEAD) || current=""
  if [ -z "$(git -C "$dir" for-each-ref --count=1 refs/heads)" ]; then return 0; fi
  if ! git -C "$dir" remote get-url origin > /dev/null 2>&1; then
    no_origin=$((no_origin + 1)); return 0
  fi
  if [ $fetch -eq 1 ]; then
    fetch_result "$dir"
    [ "$fetched" -eq 1 ] || { unfetched+=("$repo"); note="  ${yellow}not fetched${reset}"; stale=1; }
  fi

  # the branches of origin that a branch can be merged into: its default branch first
  remote_refs=" $(git -C "$dir" for-each-ref --format='%(refname)' refs/remotes/origin | tr '\n' ' ')"
  default=$(git -C "$dir" symbolic-ref -q --short refs/remotes/origin/HEAD) || default=""
  default=${default#origin/}
  for name in "$default" develop main master staging; do
    [ -n "$name" ] || continue
    [[ "$remote_refs" == *" refs/remotes/origin/$name "* ]] || continue
    [[ " ${targets[*]} " == *" origin/$name "* ]] || targets+=("origin/$name")
  done
  # which branches are merged into each, and the first one that has them
  for target in "${targets[@]}"; do
    while IFS= read -r b; do
      [ -n "${merged_into[$b]:-}" ] || merged_into[$b]=$target
    done < <(git -C "$dir" for-each-ref --merged="refs/remotes/$target" --format='%(refname:lstrip=2)' refs/heads)
  done

  while IFS=$'\x1f' read -r b sha t up track wt; do
    case "$b" in "$current"|"$default"|develop|main|master|staging) continue ;; esac
    detail=""
    if [ -n "$wt" ]; then
      rank=5; detail=$wt
    elif [ -n "${merged_into[$b]:-}" ]; then
      rank=1; detail="into ${merged_into[$b]}"
    else
      n=$(git -C "$dir" rev-list --count "refs/heads/$b" --not --remotes=origin)
      if [[ "$track" == *gone* ]]; then
        rank=2; detail="$up was deleted"
        [ "$n" -gt 0 ] && detail+=", $(count "$n" commit) not on GitHub"
      elif [ "$n" -gt 0 ]; then
        rank=4; detail="$(count "$n" commit) not on GitHub"
      else
        rank=3; detail=${up:+on $up}
      fi
    fi
    state=${titles[$rank]}
    rows+=("$rank"$'\x1f'"$(printf '%011d' "$t")"$'\x1f'"$b"$'\x1f'"$state"$'\x1f'"$sha"$'\x1f'"${merged_into[$b]:-}"$'\x1f'"$t"$'\x1f'"$detail")
    [ ${#b} -gt "$width" ] && width=${#b}
  done < <(git -C "$dir" for-each-ref --format='%(refname:lstrip=2)%1f%(objectname:short)%1f%(committerdate:unix)%1f%(upstream:short)%1f%(upstream:track)%1f%(worktreepath)' refs/heads)
  [ ${#rows[@]} -eq 0 ] && return 0

  # the ones that can go first, the oldest first
  mapfile -t sorted < <(printf '%s\n' "${rows[@]}" | LC_ALL=C sort -t $'\x1f' -k1,1n -k2,2n -k3,3)
  [ $shown -gt 0 ] && echo
  shown=$((shown + 1))
  banner "${bold}$repo${reset}  (${current:-detached HEAD})$note"
  printf '  %s%-*s  %-11s  %-13s  %s%s\n' "$grey" "$width" branch "last commit" state details "$reset"
  for row in "${sorted[@]}"; do
    IFS=$'\x1f' read -r rank _ b state sha target t detail <<< "$row"
    day=$(date -d "@$t" '+%d/%m/%Y' 2> /dev/null || date -r "$t" '+%d/%m/%Y')
    # padded first (by characters: printf pads by bytes), then the color around it; the
    # last column is not padded when nothing follows it
    printf -v text '%-13s' "$state"
    [ -z "$detail" ] && text=$state
    printf '  %s%*s  %-11s  %s%s%s' "$b" $((width - ${#b})) '' "$day" "${colors[$rank]}" "$text" "$reset"
    [ -n "$detail" ] && printf '  %s' "$detail"
    echo
    states[rank]=$((states[rank] + 1)); listed=$((listed + 1))
    # not in a repository that could not be fetched: origin's branches there are as old as the
    # last fetch, and may no longer be what is on GitHub
    if [ "$rank" -eq 1 ] && [ $stale -eq 0 ]; then
      delete_dirs+=("$dir"); delete_repos+=("$repo"); delete_branches+=("$b")
      delete_targets+=("$target"); delete_shas+=("$sha")
    fi
  done
}

for dir in "${repos[@]}"; do inspect "$dir"; done

# the numbers of each state, in their colors
state_line() {
  local i text="" colors=("" "$green" "$yellow" "" "$red" "$grey")
  for i in 1 2 3 4 5; do
    [ "${states[i]}" -gt 0 ] || continue
    [ -n "$text" ] && text+=", "
    text+="${colors[i]}${states[i]} ${titles[i]}${reset}"
  done
  printf '%s\n' "$text"
}

deleted=0; failed=0
if [ $delete -eq 1 ] && [ ${#delete_branches[@]} -gt 0 ]; then
  echo
  echo "${bold}$(branches ${#delete_branches[@]} merged) can be deleted${reset}: their commits are on GitHub"
  if [ $yes -eq 0 ]; then
    if [ ! -t 0 ]; then
      echo "Not a terminal, so nothing can be asked: add --yes to delete them"; exit 1
    fi
    if ! yes_no "Delete them?"; then
      echo "Nothing deleted"
      delete_branches=()
    fi
  fi
  if [ ${#delete_branches[@]} -gt 0 ]; then
    echo
    banner "${bold}Deleting${reset}"
    repo_width=4; branch_width=6
    for i in "${!delete_branches[@]}"; do
      [ ${#delete_repos[$i]} -gt "$repo_width" ] && repo_width=${#delete_repos[$i]}
      [ ${#delete_branches[$i]} -gt "$branch_width" ] && branch_width=${#delete_branches[$i]}
    done
    for i in "${!delete_branches[@]}"; do
      dir=${delete_dirs[$i]}; b=${delete_branches[$i]}
      printf '  %s%*s  %s%*s  ' "${delete_repos[$i]}" $((repo_width - ${#delete_repos[$i]})) '' "$b" $((branch_width - ${#b})) ''
      # checked again, just before: git branch -d would refuse a branch that is merged into
      # origin/develop but not into HEAD
      if ! git -C "$dir" merge-base --is-ancestor "refs/heads/$b" "refs/remotes/${delete_targets[$i]}" 2> /dev/null; then
        echo "${red}not deleted: it is not merged into ${delete_targets[$i]} any more${reset}"
        failed=$((failed + 1))
      elif output=$(git -C "$dir" branch -D "$b" 2>&1); then
        echo "${green}deleted${reset}  (was ${delete_shas[$i]})"
        deleted=$((deleted + 1))
      else
        echo "${red}failed: $(head -n 1 <<< "$output")${reset}"
        failed=$((failed + 1))
      fi
    done
  fi
fi

[ $shown -gt 0 ] && echo
banner "${bold}Summary${reset}"
if [ $listed -eq 0 ]; then
  echo "${green}No other branches${reset} in $(count ${#repos[@]} repository)"
else
  echo "$(branches $listed) in $(count $shown repository) of ${#repos[@]}"
  state_line
fi
[ $no_origin -gt 0 ] && echo "${yellow}No origin to compare with in $no_origin of them${reset}"
if [ ${#unfetched[@]} -gt 0 ]; then
  suffix=""; [ $delete -eq 1 ] && suffix=" (nothing is deleted there)"
  echo "${yellow}Not fetched: ${unfetched[*]}${suffix}${reset}"
fi
if [ $delete -eq 0 ]; then
  [ "${states[1]}" -gt 0 ] && echo "Add --delete-merged to delete the $(branches "${states[1]}" merged)"
  exit 0
fi
echo
# what was kept: all the others, and the merged ones that were not deleted
totals branches $deleted $failed $((listed - deleted - failed))
[ $failed -eq 0 ]
