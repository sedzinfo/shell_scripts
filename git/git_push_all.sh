#!/usr/bin/env bash
# Pushes the commits of every git repository in ~/GitHub (or the folder given) that are not
# on GitHub yet, as git push in each one would, without checking anything first
# (git_push_checked_all.sh runs R CMD check before it pushes). Nothing is committed:
# uncommitted changes stay here. It lists the repositories with commits to push, with their
# commits, and asks first.
#   git_push_all.sh [folder] [repository ...]   every repository, or only the ones named
#   git_push_all.sh --dry-run                   only shows what it would push
#   git_push_all.sh --yes                       pushes without asking first
# The folder is given as a path (~/GitHub, ., ../work): a plain word is a repository. A
# repository behind GitHub (pull first, with git_pull_all.sh), on a detached HEAD or without
# an upstream branch is skipped. Only the commit that was listed is pushed, to the branch's
# upstream. The exit code is 1 if any repository with commits to push was not pushed.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

root="$HOME/GitHub"; dry_run=0; yes=0; only=(); root_given=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=1 ;;
    --yes)     yes=1 ;;
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    -*)        echo "Unknown option: $arg (see --help)"; exit 1 ;;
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

# the repositories, and a misspelled name, which would otherwise push nothing, quietly
folders=(); found=()
shopt -s dotglob
for dir in "$root"/*/; do
  dir=${dir%/}
  [ -e "$dir/.git" ] || continue
  wanted "$(basename "$dir")" || continue
  folders+=("$dir"); found+=("$(basename "$dir")")
done
missing=()
for want in "${only[@]}"; do
  printf '%s\n' "${found[@]}" | grep -qxF -- "$want" || missing+=("$want")
done
if [ ${#missing[@]} -gt 0 ]; then
  echo "${red}No repository named ${missing[*]} in $root${reset}"; exit 1
fi
if [ ${#folders[@]} -eq 0 ]; then
  echo "No git repositories in $root"; exit 1
fi

# the repositories that have a branch on GitHub to push to, fetched first, 8 at a time, so
# that a repository behind GitHub is seen
to_fetch=()
for dir in "${folders[@]}"; do
  branch=$(git -C "$dir" symbolic-ref -q --short HEAD)
  [ -n "$branch" ] && [ -n "$(git -C "$dir" config "branch.$branch.merge")" ] && to_fetch+=("$dir")
done
fetch_all "${to_fetch[@]}"

# a line of the summary: repository and what happened
line() { printf '%-32s %s' "$1" "$2"; }
# a number with its word, as 1 commit or 2 commits
count() { [ "$1" -eq 1 ] && echo "1 $2" || echo "$1 $2s"; }

not_pushed=(); summary=(); nothing=0
dirs=(); repos=(); branches=(); shas=(); upstreams=(); remotes=(); merges=(); aheads=()
for dir in "${folders[@]}"; do
  repo=$(basename "$dir")
  # the branch (also in a repository without commits yet) and where it is pushed to
  branch=$(git -C "$dir" symbolic-ref -q --short HEAD); remote=""; merge=""
  if [ -n "$branch" ]; then
    remote=$(git -C "$dir" config "branch.$branch.remote"); merge=$(git -C "$dir" config "branch.$branch.merge")
  fi
  if [ -z "$remote" ] || [ "$remote" = . ] || [ -z "$merge" ]; then
    # without an upstream branch there is nowhere to push to
    [ -z "$branch" ] && reason="detached HEAD" || reason="no upstream branch (git push -u origin $branch the first time)"
    summary+=("$(line "$repo" "skipped: $reason")")
    continue
  fi
  fetch_result "$dir"
  if [ "$fetched" -eq 0 ]; then
    not_pushed+=("$repo"); summary+=("$(line "$repo" "skipped: fetch failed (no connection?)")")
    continue
  fi
  # after the fetch, as the branch may have been deleted on GitHub (with fetch.prune)
  upstream=$(git -C "$dir" rev-parse -q --verify --symbolic-full-name "@{u}")
  sha=$(git -C "$dir" rev-parse -q --verify HEAD)
  if [ -z "$upstream" ] || [ -z "$sha" ]; then
    [ -z "$sha" ] && reason="no commits yet" || reason="its branch is not on GitHub (deleted there?)"
    summary+=("$(line "$repo" "skipped: $reason")")
    continue
  fi
  ahead=$(git -C "$dir" rev-list --count "$upstream..$sha")
  behind=$(git -C "$dir" rev-list --count "$sha..$upstream")
  if [ "$ahead" -eq 0 ]; then
    nothing=$((nothing + 1)); continue
  fi
  if [ "$behind" -gt 0 ]; then
    not_pushed+=("$repo")
    summary+=("$(line "$repo" "not pushed: $(count "$behind" commit) on GitHub to pull first (git_pull_all.sh)")")
    continue
  fi
  dirs+=("$dir"); repos+=("$repo"); branches+=("$branch"); shas+=("$sha")
  upstreams+=("$upstream"); remotes+=("$remote"); merges+=("$merge"); aheads+=("$ahead")
done

# what is pushed, and the question before anything is
if [ ${#dirs[@]} -gt 0 ]; then
  echo "Commits to push in $root:"
  for i in "${!dirs[@]}"; do
    commits=$(count "${aheads[$i]}" commit)
    uncommitted=$(git -C "${dirs[$i]}" status --porcelain | wc -l)
    note=""
    [ "$uncommitted" -gt 0 ] && note="  ${grey}($(count "$uncommitted" "uncommitted file") left here)${reset}"
    echo "  ${bold}${repos[$i]}${reset}  (${branches[$i]}, $commits)$note"
    git -C "${dirs[$i]}" log --format='    %h %s' "${upstreams[$i]}..${shas[$i]}" | head -n 5
    [ "${aheads[$i]}" -gt 5 ] && echo "    ..."
  done
  if [ $dry_run -eq 0 ] && [ $yes -eq 0 ]; then
    if [ ! -t 0 ]; then
      echo "Not a terminal, so nothing can be asked: add --yes to push"; exit 1
    fi
    yes_no "Push them?" || { echo "Nothing was pushed"; exit 0; }
  fi
fi

for i in "${!dirs[@]}"; do
  dir=${dirs[$i]}; repo=${repos[$i]}; sha=${shas[$i]}
  commits=$(count "${aheads[$i]}" commit)
  if [ $dry_run -eq 1 ]; then
    summary+=("$(line "$repo" "would push $commits to ${remotes[$i]}/${merges[$i]#refs/heads/}")")
    continue
  fi
  # the commit that was listed, to the branch on GitHub; git prints why when it fails
  if output=$(git -C "$dir" push -q "${remotes[$i]}" "$sha:${merges[$i]}" 2>&1); then
    summary+=("$(line "$repo" "${green}pushed${reset} $commits to ${remotes[$i]}/${merges[$i]#refs/heads/}")")
  else
    not_pushed+=("$repo")
    # why, without git's lines that say only that it failed (To ..., hints)
    why=$(grep -v -e '^To ' -e '^hint:' -e 'failed to push some refs' <<< "$output" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | paste -sd '|' | sed 's/|/; /g')
    summary+=("$(line "$repo" "${red}push failed:${reset} ${why:-$(tail -n 1 <<< "$output")}")")
  fi
done

echo
echo "${bold}Summary${reset}"
[ ${#summary[@]} -gt 0 ] && printf '  %s\n' "${summary[@]}"
[ "$nothing" -gt 0 ] && echo "  Nothing to push in $(count "$nothing" repository | sed 's/ys$/ies/')"
[ $dry_run -eq 1 ] && echo "Dry run: nothing was pushed"
if [ ${#not_pushed[@]} -gt 0 ]; then
  echo "${red}Not pushed: ${not_pushed[*]}${reset}"
fi
[ ${#not_pushed[@]} -eq 0 ]
