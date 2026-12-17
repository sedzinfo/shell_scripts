#!/usr/bin/env bash
# Is every R package built on R-universe, from its latest commit, and did its checks pass? For
# each R package in ~/GitHub (or the folder given) it asks the universe of the owner of its
# repository (https://<owner>.r-universe.dev, the owner of the remote origin) and shows:
#   commit    current: R-universe built the commit at the top of the default branch of origin
#             behind: it built an older one: yellow while the commit at the top of origin is less
#             than 24 hours old (or its time is not known), red after that
#   build     success, failure, or none: the registry lists the package but it was not built
#   versions  in DESCRIPTION here, and on R-universe
#   checks    the worst result of the jobs: source, linux, windows, macos and wasm (OK, NOTE,
#             WARNING, ERROR); any other job, such as pkgdown, is named at the end
# The packages with a problem come first, each with the link to the build log of what failed.
# A build whose jobs all went fine, but that failed, may have failed on R-universe's side (when
# its log ends after * DONE): such a failure is reported at
# https://github.com/r-universe-org/help/issues. The registry (packages.json in the repository
# <owner>.r-universe.dev) is read too, to tell a package that was not built from one that is
# not in the universe. A package with files in Git LFS is flagged: R-universe gets the pointer
# files, not the data.
#   r_universe_all.sh [folder] [package ...]   every package, or only the ones named
#   r_universe_all.sh --universe sedzinfo      ask this universe, not that of each owner
#   r_universe_all.sh --strict                 a warning (yellow) is a problem too
# A package is a folder with a DESCRIPTION: a repository, or a folder in one (rwf/rwf). The
# folder is given as a path (~/GitHub, ., ../work): a plain word is a package. Nothing is
# changed, and no token is needed. The exit code is 1 when a package failed, was not built at
# all or from a commit older than a day, or could not be read, and when none of the packages is
# on R-universe; with --strict also for a warning. With --universe, only the packages in the
# folder are asked about, not the rest of the registry. Needs curl and jq.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

root="$HOME/GitHub"; only=(); root_given=0; fixed=""; strict=0
while [ $# -gt 0 ]; do
  case "$1" in
    --universe)
      fixed=${2:-}; fixed=${fixed%.r-universe.dev}; fixed=${fixed,,}
      if [[ ! "$fixed" =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
        echo "--universe takes the name of an R-universe, such as sedzinfo, not: ${2:-}"; exit 1
      fi
      shift ;;
    --strict)  strict=1 ;;
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    -*)        echo "Unknown option: $1 (see --help)"; exit 1 ;;
    '')        echo "Empty argument"; exit 1 ;;
    *)
      # a path is the folder (a package's name may also be a folder here)
      if [[ "$1" == */* || "$1" == '~' || "$1" == . || "$1" == .. ]]; then
        [ $root_given -eq 0 ] || { echo "Only one folder can be given: $1"; exit 1; }
        root="${1/#\~/$HOME}"; root_given=1
      else
        only+=("$1")
      fi ;;
  esac
  shift
done

ask_folder
root=$(cd "$root" && pwd)

# git, curl and jq are needed, so without them it stops
check_packages 'git:git:finds the repositories' 'curl:curl:asks R-universe' 'jq:jq:reads the answers'
for program in git curl jq; do command -v "$program" > /dev/null || exit 1; done

# the packages: their folders, names and the labels of the table (the folder, and the
# package's name when it is not the folder's)
dirs=(); names=(); labels=(); shorts=(); width=7
while IFS= read -r description; do
  dir=$(dirname "$description")
  name=$(package_name "$description")
  [ -n "$name" ] || continue
  wanted "$name" "$(basename "$dir")" || continue
  short="$(relative "$dir")"
  label=$short
  [ "$(basename "$dir")" = "$name" ] || label="$label ($name)"
  [ ${#label} -gt 30 ] && label="${label:0:27}..."
  dirs+=("$dir"); names+=("$name"); labels+=("$label"); shorts+=("$short")
  [ ${#label} -gt $width ] && width=${#label}
done < <(package_files "$root")
if [ ${#dirs[@]} -eq 0 ]; then
  echo "No R packages${only[*]:+ named ${only[*]}} in $root"; exit 1
fi

# text padded with spaces to a width, by characters (printf pads by bytes)
pad() { local n=$(($2 - ${#1})); [ $n -lt 0 ] && n=0; printf '%s%*s' "$1" "$n" ''; }

# whether a package (its folder) has files in Git LFS: the files of the folder whose filter
# attribute, from the .gitattributes of the repository, is lfs
uses_lfs() {
  git -C "$1" ls-files 2> /dev/null | git -C "$1" check-attr --stdin filter 2> /dev/null | grep -q ': filter: lfs$'
}

# a list as "a, b, c"
join_list() { local out="" item; for item in "$@"; do out+="${out:+, }$item"; done; printf '%s' "$out"; }

# asks for an address: puts the answer in body and the code in code. A fault of the server
# (500 and up) or of the connection is tried again twice
body=""; code=000
get() {
  local out try
  for try in 1 2 3; do
    if out=$(curl -sL --compressed --max-time 30 -w '\n%{http_code}' "$1" 2> /dev/null); then
      code=${out##*$'\n'}; body=${out%$'\n'*}
    else
      code=000; body=""
    fi
    [[ "$code" == [05]* && $try -lt 3 ]] || break
    sleep 2
  done
}

# the commit at the top of the default branch of origin of a repository (its slug is the
# first argument, its folder the second): git ls-remote asks the remote, which costs none of
# GitHub's limit of requests; else, the GitHub API. Puts it in top_sha, nothing when neither can
declare -A tops=() tops_time=()
top_sha=""; top_time=""
top_commit() {
  local slug=$1 dir=$2
  if [ -z "${tops[$slug]+set}" ]; then
    tops[$slug]=$(GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh} -o BatchMode=yes" \
      timeout 30 git -C "$dir" ls-remote origin HEAD 2> /dev/null | awk 'NR == 1 { print $1 }')
    if [ -z "${tops[$slug]}" ]; then
      [ -z "$token" ] && token=$(github_token)
      if api "repos/$slug/commits/HEAD"; then tops[$slug]=$(jq -r '.sha // empty' <<< "$answer"); fi
    fi
  fi
  top_sha=${tops[$slug]}
}

# when that commit was made, in seconds since 1970 (slug, folder, commit): from the clone when
# it has the commit, else from the API. Puts it in top_time, nothing when it cannot
commit_time() {
  local slug=$1 dir=$2 sha=$3 when="" text
  if [ -z "${tops_time[$slug]+set}" ]; then
    when=$(git -C "$dir" log -1 --format=%ct "$sha" 2> /dev/null)
    if [[ ! "$when" =~ ^[0-9]+$ ]]; then
      when=""
      [ -z "$token" ] && token=$(github_token)
      if api "repos/$slug/commits/$sha"; then
        text=$(jq -r '.commit.committer.date // empty' <<< "$answer")
        [ -n "$text" ] && when=$(date -d "$text" +%s 2> /dev/null)
      fi
    fi
    tops_time[$slug]=$when
  fi
  top_time=${tops_time[$slug]}
}

# how bad a check result is: -1 none, 0 OK, 1 NOTE, 2 WARNING, 3 ERROR (and anything else)
severity() {
  case "$1" in
    ''|-) echo -1 ;;
    OK) echo 0 ;;
    NOTE) echo 1 ;;
    WARNING) echo 2 ;;
    *) echo 3 ;;
  esac
}
# its color
severity_color() {
  case "$1" in
    0) printf '%s' "$green" ;;
    1|2) printf '%s' "$yellow" ;;
    3) printf '%s' "$red" ;;
    *) printf '%s' "$grey" ;;
  esac
}

# the packages: the repository on GitHub, from the remote origin, and so the universe
slugs=(); universes=(); nogithub=()
for i in "${!dirs[@]}"; do
  dir=${dirs[$i]}
  url=$(git -C "$dir" remote get-url origin 2> /dev/null); url=${url%/}
  slug=""
  [[ "$url" =~ github\.com[:/]+([^/]+)/([^/]+)$ ]] && slug="${BASH_REMATCH[1]}/${BASH_REMATCH[2]%.git}"
  slugs[i]=$slug
  if [ -z "$slug" ]; then
    universes[i]=""; nogithub+=("${shorts[$i]}")
  elif [ -n "$fixed" ]; then
    universes[i]=$fixed
  else
    owner=${slug%%/*}; universes[i]=${owner,,}
  fi
done

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT

problems=(); looks=(); no_universe=(); unread=0; seen=0

# the universes, one part each
for universe in $(printf '%s\n' "${universes[@]}" | awk 'NF' | sort -u); do
  host="$universe.r-universe.dev"
  banner "$host"

  # what R-universe built: one question for all the packages of the universe
  get "https://$host/api/packages?fields=Package,Version,_status,_commit,_jobs,_buildurl,_failure,_created"
  built_file="$tmp/$universe.json"
  if [ "$code" = 200 ] && jq -e 'type == "array"' <<< "$body" > /dev/null 2>&1; then
    printf '%s' "$body" > "$built_file"
  elif [ "$code" = 404 ] && [ -z "$fixed" ]; then
    echo "${grey}No R-universe for the owner $universe${reset}"
    for i in "${!dirs[@]}"; do [ "${universes[$i]}" = "$universe" ] && no_universe+=("${shorts[$i]}"); done
    continue
  else
    reason="could not read https://$host/api/packages"
    [ "$code" = 404 ] && reason="there is no R-universe $universe"
    [ "$code" != 000 ] && [ "$code" != 404 ] && reason+=" (answer $code)"
    echo "${red}$reason${reset}"
    for i in "${!dirs[@]}"; do
      [ "${universes[$i]}" = "$universe" ] && problems+=("${shorts[$i]} (could not read $host)")
    done
    unread=1; continue
  fi

  # its registry: the packages R-universe was asked to build (the pushed one, else the clone here)
  registry=""
  get "https://raw.githubusercontent.com/$universe/$host/HEAD/packages.json"
  if [ "$code" = 200 ] && jq -e 'type == "array"' <<< "$body" > /dev/null 2>&1; then
    registry=$(jq -r '.[].package' <<< "$body")
  elif [ -f "$root/$host/packages.json" ]; then
    registry=$(jq -r '.[].package' "$root/$host/packages.json" 2> /dev/null)
  else
    echo "${grey}The registry of $universe could not be read${reset}"
  fi

  # one row for each package: what is shown, and under it the details
  r_label=(); r_rank=(); r_commit=(); r_commit_color=(); r_build=(); r_build_color=(); r_when=()
  r_lv=(); r_uv=(); r_cells=(); r_cell_colors=(); r_other=(); r_det=()
  not_registered=(); not_local=()
  vw=11; uw=8
  for i in "${!dirs[@]}"; do
    [ "${universes[$i]}" = "$universe" ] || continue
    name=${names[$i]}; dir=${dirs[$i]}; short=${shorts[$i]}; slug=${slugs[$i]}
    local_version=$(awk -F': *' '$1 == "Version" { sub(/[ \t\r]+$/, "", $2); print $2; exit }' "$dir/DESCRIPTION")
    rank=3; det=()

    # what the universe has of it
    version=""; status=""; sha=""; created=""; buildurl=""; failure=""; subject=""
    jobs=()
    while IFS=$'\t' read -r tag a b c d e f g; do
      case "$tag" in
        S) version=$a; status=$b; sha=$c; created=$d; buildurl=$e; failure=$f; subject=$g ;;
        J) jobs+=("$a"$'\t'"$b"$'\t'"$c") ;;
      esac
    done < <(jq -r --arg name "$name" '
      first(.[] | select(.Package == $name)) |
      (["S", (.Version // "-"), (._status // "-"), (._commit.id // "-"), (._created // "-"), (._buildurl // "-"),
        ((._failure // "-") | tostring | gsub("[\t\n]"; " ")),
        ((._commit.message // "-") | split("\n")[0] | gsub("\t"; " "))] | join("\t")),
      ((._jobs // [])[] | ["J", (.config // "-"), (.check // "-"), ((.job // "-") | tostring)] | join("\t"))' "$built_file")

    if [ -z "$status" ]; then
      # not built
      if grep -qxF -- "$name" <<< "$registry"; then
        rank=1; build="none"; build_color=$red
        det+=("The registry lists it, but R-universe has no package of it: the first build may have failed, or is waiting: https://github.com/r-universe/$universe/actions")
        det+=("A build whose log ends after * DONE failed on R-universe's side: report it at https://github.com/r-universe-org/help/issues")
        r_label+=("${labels[$i]}"); r_rank+=("$rank"); r_commit+=("-"); r_commit_color+=("$grey")
        r_build+=("$build"); r_build_color+=("$build_color"); r_when+=("-")
        r_lv+=("$local_version"); r_uv+=("-"); r_cells+=("-|-|-|-|-"); r_cell_colors+=("$grey|$grey|$grey|$grey|$grey")
        r_other+=(""); r_det+=("$(printf '%s\n' "${det[@]}")")
        [ ${#local_version} -gt $vw ] && vw=${#local_version}
        problems+=("$short (not built)"); seen=$((seen + 1))
      else
        not_registered+=("$short")
      fi
      continue
    fi
    [ "$version" = "-" ] && version=""
    [ "$sha" = "-" ] && sha=""
    [ ${#local_version} -gt $vw ] && vw=${#local_version}
    [ ${#version} -gt $uw ] && uw=${#version}
    reasons=(); notes=()

    # the latest pushed commit, against the one that was built
    top_commit "$slug" "$dir"
    if [ -z "$top_sha" ]; then
      commit="unknown"; commit_color=$red; rank=1; reasons+=("commit unknown")
      det+=("The commit at the top of origin could not be read, so it is not known if R-universe has it")
    elif [ "$top_sha" = "$sha" ]; then
      commit="current"; commit_color=$green
    else
      # after a push R-universe needs time (often an hour): a day is allowed
      commit="behind"
      built_text="R-universe built ${sha:0:7}${subject:+ ($subject)}; the top of origin is ${top_sha:0:7}"
      commit_time "$slug" "$dir" "$top_sha"
      if [ -n "$top_time" ] && [ $(( $(date +%s) - top_time )) -ge 86400 ]; then
        commit_color=$red; rank=1; reasons+=("behind")
        det+=("$built_text, pushed more than 24 hours ago: the build of it may have failed")
      else
        commit_color=$yellow; [ $rank -eq 3 ] && rank=2; notes+=("behind")
        if [ -n "$top_time" ]; then
          det+=("$built_text, pushed less than 24 hours ago: R-universe may not have caught up yet")
        else
          det+=("$built_text, pushed at a time that could not be read: R-universe may not have caught up yet, or the build of it failed")
        fi
      fi
    fi

    # the build, and its jobs by group
    if [ "$status" = success ]; then
      build="success"; build_color=$green
    else
      build=$status; build_color=$red; rank=1; reasons+=("$status")
    fi
    group_names=(source linux windows macos wasm)
    declare -A worst=() worst_text=()
    for group in "${group_names[@]}"; do worst[$group]=-1; worst_text[$group]="-"; done
    other=""; other_shown=""; other_warn=(); any_error=0; errors=(); warnings=()
    for job in "${jobs[@]}"; do
      IFS=$'\t' read -r config check jobid <<< "$job"
      case "$config" in
        source) group=source ;;
        linux-*) group=linux ;;
        windows-*) group=windows ;;
        macos-*|mac-*) group=macos ;;
        wasm*) group=wasm ;;
        *) group=other ;;
      esac
      level=$(severity "$check")
      if [ "$group" = other ]; then
        if [ "$check" != OK ]; then
          other+="${other:+, }$config $check"
          other_shown+="${other_shown:+, }$(severity_color "$level")$config $check$reset"
        fi
      elif [ "$level" -gt "${worst[$group]}" ]; then
        worst[$group]=$level; worst_text[$group]=$check
      fi
      if [ "$level" -ge 3 ]; then
        any_error=1; errors+=("$config $check: ${buildurl}/job/$jobid")
      elif [ "$level" -eq 2 ]; then
        warnings+=("$config $check: ${buildurl}/job/$jobid")
        [ "$group" = other ] && other_warn+=("$config WARNING")
      fi
    done
    if [ ${#other_warn[@]} -gt 0 ]; then
      [ $rank -eq 3 ] && rank=2
      notes+=("${other_warn[@]}")
    fi
    cells=""; cell_colors=""
    for group in "${group_names[@]}"; do
      cells+="${cells:+|}${worst_text[$group]}"
      cell_colors+="${cell_colors:+|}$(severity_color "${worst[$group]}")"
      [ "${worst[$group]}" -ge 3 ] && reasons+=("$group")
      if [ "${worst[$group]}" -eq 2 ]; then
        [ $rank -eq 3 ] && rank=2
        notes+=("$group WARNING")
      fi
    done
    [[ "$other" == *ERROR* || "$other" == *FAIL* ]] && { any_error=1; reasons+=("other job"); }
    [ $any_error -eq 1 ] && rank=1
    unset worst worst_text

    # the links to the logs of what failed, and the guess for a build that failed without a job
    [ ${#errors[@]} -gt 0 ] && det+=("${errors[@]}")
    if [ "$status" != success ]; then
      det+=("Build: $buildurl")
      [ -n "$failure" ] && [ "$failure" != "-" ] && det+=("Reason: $failure")
      if [ $any_error -eq 0 ]; then
        det+=("No job reports an error: if the log ends after * DONE, R-universe failed, not the package: report it at https://github.com/r-universe-org/help/issues")
      fi
    fi
    [ ${#warnings[@]} -gt 0 ] && det+=("${warnings[@]}")

    # the versions, which differ when a change is not pushed yet (or R-universe is behind)
    if [ "$local_version" != "$version" ] && [ "$commit" = current ]; then
      [ $rank -eq 3 ] && rank=2
      det+=("DESCRIPTION here has version $local_version, R-universe built $version from the same commit: is the change pushed?")
      notes+=("version")
    fi
    # Git LFS: R-universe gets the pointer files, not the data
    if uses_lfs "$dir"; then
      [ $rank -eq 3 ] && rank=2
      det+=("Uses Git LFS: R-universe gets the pointer files, not the data")
      notes+=("LFS")
    fi
    seen=$((seen + 1))
    when="-"
    if [ "$created" != "-" ]; then
      when=$(date -d "$created" '+%d/%m %H:%M' 2> /dev/null) || when=${created:0:10}
    fi
    r_label+=("${labels[$i]}"); r_rank+=("$rank"); r_commit+=("$commit"); r_commit_color+=("$commit_color")
    r_build+=("$build"); r_build_color+=("$build_color"); r_when+=("$when")
    r_lv+=("$local_version"); r_uv+=("${version:--}"); r_cells+=("$cells"); r_cell_colors+=("$cell_colors")
    r_other+=("$other_shown"); r_det+=("$(printf '%s\n' "${det[@]}")")
    if [ $rank -eq 1 ]; then
      problems+=("$short ($(join_list "${reasons[@]}"))")
    elif [ $rank -eq 2 ]; then
      looks+=("$short ($(join_list "${notes[@]}"))")
    fi
  done

  # the table: the problems first, then what to look at, then the rest
  if [ ${#r_label[@]} -gt 0 ]; then
    printf '%s%-*s  %-8s  %-9s  %-11s  %-*s  %-*s  %-7s %-7s %-7s %-7s %-7s  %s%s\n' "$grey" "$width" package commit build built \
      "$vw" DESCRIPTION "$uw" universe source linux windows macos wasm other "$reset"
    for wanted_rank in 1 2 3; do
      for r in "${!r_label[@]}"; do
        [ "${r_rank[$r]}" -eq $wanted_rank ] || continue
        printf '%s  ' "$(pad "${r_label[$r]}" "$width")"
        printf '%s%-8s%s  %s%-9s%s  %-11s  ' "${r_commit_color[$r]}" "${r_commit[$r]}" "$reset" \
          "${r_build_color[$r]}" "${r_build[$r]}" "$reset" "${r_when[$r]}"
        lv_color=""; [ "${r_uv[$r]}" != "-" ] && [ "${r_lv[$r]}" != "${r_uv[$r]}" ] && lv_color=$yellow
        printf '%-*s  %s%-*s%s  ' "$vw" "${r_lv[$r]}" "$lv_color" "$uw" "${r_uv[$r]}" "$reset"
        IFS='|' read -r -a texts <<< "${r_cells[$r]}"
        IFS='|' read -r -a colors <<< "${r_cell_colors[$r]}"
        for g in 0 1 2 3 4; do
          printf '%s%-7s%s ' "${colors[$g]}" "${texts[$g]}" "$reset"
        done
        printf ' %s\n' "${r_other[$r]}"
        while IFS= read -r line; do
          [ -n "$line" ] && printf '    %s\n' "$line"
        done <<< "${r_det[$r]}"
      done
    done
  fi

  # the packages of the registry that are not here, and were not built (with --universe only the
  # packages of the folder count: the registry of another universe is not the folder's business)
  if [ -n "$registry" ] && [ -z "$fixed" ]; then
    while IFS= read -r name; do
      [ -n "$name" ] || continue
      wanted "$name" && not_local+=("$name")
    done < <(LC_ALL=C comm -23 <(LC_ALL=C sort -u <<< "$registry") \
      <({ printf '%s\n' "${names[@]}"; jq -r '.[].Package' "$built_file"; } | LC_ALL=C sort -u))
  fi
  if [ ${#not_local[@]} -gt 0 ]; then
    echo "${red}In the registry, but not built:${reset} $(join_list "${not_local[@]}"): https://github.com/r-universe/$universe/actions"
    for name in "${not_local[@]}"; do problems+=("$name (not built)"); done
  fi
  if [ ${#not_registered[@]} -gt 0 ]; then
    echo "${grey}Not in the universe, nor in its registry: $(join_list "${not_registered[@]}")${reset}"
  fi
done

banner "Summary"
if [ ${#nogithub[@]} -gt 0 ]; then
  echo "${grey}Not on GitHub, so not on R-universe: $(join_list "${nogithub[@]}")${reset}"
fi
if [ ${#no_universe[@]} -gt 0 ]; then
  echo "${grey}No R-universe for the owner of: $(join_list "${no_universe[@]}")${reset}"
fi
if [ ${#looks[@]} -gt 0 ]; then
  echo "${yellow}To look at (${#looks[@]}):${reset} $(join_list "${looks[@]}")"
fi
if [ ${#problems[@]} -gt 0 ]; then
  echo "${red}With a problem (${#problems[@]}):${reset} $(join_list "${problems[@]}")"
  exit 1
fi
if [ $unread -eq 1 ]; then exit 1; fi
if [ $seen -eq 0 ]; then
  echo "Nothing to look at: none of these packages is on R-universe"; exit 1
fi
if [ ${#looks[@]} -gt 0 ]; then
  [ $strict -eq 1 ] && exit 1
  echo "${green}No problems${reset}"
else
  echo "${green}Every package is built on R-universe from its latest commit, and its checks passed${reset}"
fi
