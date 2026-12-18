#!/usr/bin/env bash
# Frees disk space in every git repository in ~/GitHub (or the folder given)
# that uses Git LFS. Git LFS keeps in .git/lfs a copy of every version of an
# LFS file it ever downloaded, and git lfs prune deletes the old ones, which
# only old commits need: GitHub keeps every version, and git lfs downloads one
# again when a checkout needs it. First it shows how much each repository would
# free, and deletes nothing until you answer yes. As git lfs prune does, it
# keeps the files of:
#   - the current checkout, the stashes and the other worktrees
#   - the branches with a commit in the last 10 days
#   - the commits not pushed to origin yet
# Before deleting, git asks origin whether it has the versions that commits
# still use (--verify-remote); if one is missing there, nothing of that
# repository is deleted.
#   git_lfs_prune_all.sh [folder] [repository ...]   every repository, or only the ones named
#   git_lfs_prune_all.sh --dry-run                   only shows what would be freed
#   git_lfs_prune_all.sh --yes                       prunes without asking
# Versions that only the reflog still knows (from before a git commit --amend
# or a rebase) are deleted too. A repository with its own LFS storage
# (lfs.storage), which others may share, is skipped. The exit code is 1 if a
# repository could not be pruned.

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

# a size as git lfs gives it, in units of 1000 (126 MB, 5.5 GB)
size() {
  awk -v b="$1" 'BEGIN {
    split("B KB MB GB TB", unit, " "); i = 1
    while (b >= 1000 && i < 5) { b /= 1000; i++ }
    if (i == 1) printf "%d B", b; else if (b < 10) printf "%.1f %s", b, unit[i]; else printf "%.0f %s", b, unit[i]
  }'
}

# the bytes of a size as git lfs gives it (126 MB is 126000000)
bytes() { local number=${1% *} unit=${1#* }; LC_ALL=C numfmt --from=si "$number${unit%B}" 2> /dev/null || echo 0; }

# the bytes of the files in a folder
folder_bytes() { du -sb "$1" 2> /dev/null | cut -f 1; }

check_packages 'git-lfs:git-lfs:Git LFS files'
if ! command -v git-lfs > /dev/null; then
  echo "git lfs is needed to prune"; exit 1
fi

banner "Repositories"
echo "Old Git LFS versions in the repositories of $root"
echo "(the local copies in .git/lfs, which git lfs prune deletes; GitHub keeps every version)"
echo

prune_dirs=(); prune_repos=(); prune_media=(); total=0; checked=0; nothing=0
declare -A seen=()
# * and not */: the / would put sedzinfo after sedzinfo.github.io in the C locale
for dir in "$root"/*; do
  [ -e "$dir/.git" ] || continue
  repo=$(basename "$dir")
  wanted "$repo" || continue
  checked=$((checked + 1))

  # where git lfs keeps the copies: .git/lfs/objects, or the folder of
  # lfs.storage; a worktree shares that of its repository
  environment=$(git -C "$dir" lfs env 2> /dev/null)
  media=$(sed -n 's/^LocalMediaDir=//p' <<< "$environment")
  storage=$(sed -n 's/^LocalGitStorageDir=//p' <<< "$environment")
  # Git for Windows (Git Bash) writes them with \, as C:\Users\...: with / they compare
  media=${media//\\//}; storage=${storage//\\//}
  if [ -z "$media" ] || [ -z "$(find "$media" -type f -print -quit 2> /dev/null)" ]; then
    nothing=$((nothing + 1)); continue
  fi
  [ -n "${seen[$media]:-}" ] && continue
  seen[$media]=1
  if [ "$media" != "$storage/lfs/objects" ]; then
    printf '  %-24s %s\n' "$repo" "${yellow}skipped: its LFS copies are in $media (lfs.storage), which other repositories may share${reset}"
    continue
  fi

  # without the remote prune checks (origin), every copy counts as not pushed
  remote=$(git -C "$dir" config --get lfs.pruneremotetocheck || echo origin)
  if ! git -C "$dir" remote get-url "$remote" > /dev/null 2>&1; then
    printf '  %-24s %s\n' "$repo" "kept: no remote named $remote, so git lfs prune keeps every copy"
    continue
  fi

  # git-lfs before 3.5 starts the line with "prune: "
  read -r count freed < <(git -C "$dir" lfs prune --dry-run 2>&1 |
    sed -nE 's/^(prune: )?([0-9]+) files? would be pruned \((.*)\), done\.$/\2 \3/p' | tail -n 1)
  if [ "${count:-0}" -eq 0 ]; then
    nothing=$((nothing + 1)); continue
  fi
  freed=$(bytes "$freed")
  [ "$count" -eq 1 ] && versions="old version" || versions="old versions"
  printf '  %-24s %9s of %9s  (%d %s)\n' "$repo" "$(size "$freed")" "$(size "$(folder_bytes "$media")")" "$count" "$versions"
  prune_dirs+=("$dir"); prune_repos+=("$repo"); prune_media+=("$media")
  total=$((total + freed))
done

if [ $checked -eq 0 ]; then
  echo "No git repositories${only[*]:+ named ${only[*]}} in $root"; exit 1
fi
[ $nothing -gt 0 ] && [ ${#prune_dirs[@]} -gt 0 ] && echo "  nothing to free in $(count "$nothing" "other repository")"
would=""; [ $dry_run -eq 1 ] && would="would prune"
if [ ${#prune_dirs[@]} -eq 0 ]; then
  echo "${green}Nothing to free${reset}"
  echo
  banner "${bold}Summary${reset}"
  totals repositories 0 0 "$checked" "$would"
  exit 0
fi
echo
echo "${bold}Total: $(size "$total")${reset}"
if [ $dry_run -eq 1 ]; then
  echo "Dry run: nothing is deleted"
  echo
  banner "${bold}Summary${reset}"
  totals repositories ${#prune_dirs[@]} 0 $((checked - ${#prune_dirs[@]})) "$would"
  exit 0
fi
if [ $yes -eq 0 ]; then
  if [ ! -t 0 ]; then
    echo "Not a terminal, so nothing can be asked: add --yes to delete them"; exit 1
  fi
  if ! yes_no "Delete them? Git asks origin first that it has them"; then
    echo "Nothing deleted"; exit 0
  fi
fi

freed_total=0; pruned=(); failed=()
for i in "${!prune_dirs[@]}"; do
  dir=${prune_dirs[$i]}; repo=${prune_repos[$i]}; media=${prune_media[$i]}
  echo
  banner "${bold}$repo${reset}  asking origin, then deleting..."
  before=$(folder_bytes "$media")
  output=$(git -C "$dir" lfs prune --verify-remote 2>&1)
  status=$?
  output=$(tr '\r' '\n' <<< "$output")
  # the last state of each line of progress
  grep -E ', done\.$' <<< "$output" | sed 's/^/  /'
  if [ $status -ne 0 ]; then
    if grep -q 'missing on remote' <<< "$output"; then
      echo "  ${red}$(count "$(grep -c '^ \* ' <<< "$output")" version) not on origin: nothing deleted${reset}"
      echo "    git lfs push --all origin uploads what is missing"
    else
      grep -v -E -e '^ \* ' -e ', done\.$' -e '^$' <<< "$output" | tail -n 3 | sed 's/^/  /'
      echo "  ${red}git lfs prune failed: nothing deleted${reset}"
    fi
    failed+=("$repo")
    continue
  fi
  after=$(folder_bytes "$media")
  echo "  ${green}Freed $(size $((before - after))): the LFS copies are now $(size "$after")${reset}"
  freed_total=$((freed_total + before - after))
  pruned+=("$repo")
done

echo
banner "${bold}Summary${reset}"
[ ${#pruned[@]} -gt 0 ] && echo "${green}Freed $(size "$freed_total") in ${pruned[*]}${reset}"
[ ${#failed[@]} -gt 0 ] && echo "${red}Not pruned: ${failed[*]}${reset}"
echo
# nothing was done for the ones with nothing to free, and for the ones skipped or kept above
totals repositories ${#pruned[@]} ${#failed[@]} $((checked - ${#pruned[@]} - ${#failed[@]}))
[ ${#failed[@]} -eq 0 ]
