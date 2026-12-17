#!/usr/bin/env bash
# Sets up tmux on this computer as this repository keeps it. It installs tmux, git (which
# gets the plugins) and, where there is a desktop, the program tmux-yank copies to the
# clipboard with (xclip, and wl-clipboard for a Wayland session). It puts the settings kept
# next to it, setup/tmux.conf, in ~/.tmux.conf, and gets the plugins these settings list
# (TPM, the tmux plugin manager, among them) from GitHub into ~/.tmux/plugins, as TPM would.
# It shows what it would do and asks first. A ~/.tmux.conf that differs is shown as a diff,
# and kept next to it (~/.tmux.conf.2026-12-17_164300.bak) before it is replaced; one that
# is a link (into a folder of dotfiles, say) is left alone, and gets the plugins it lists.
#   setup/tmux_setup.sh             asks first
#   setup/tmux_setup.sh --yes       without asking
#   setup/tmux_setup.sh --dry-run   only shows what it would do
# Running it again changes nothing; tmux_update_plugins.sh updates the plugins. The sessions
# that tmux-resurrect saved are not copied: they belong to the computer that saved them.
# When you change ~/.tmux.conf, copy it to setup/tmux.conf too, so that the next computer
# gets the change. The exit code is 1 if a step failed.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

dry_run=0; yes=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=1 ;;
    --yes)     yes=1 ;;
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    *)         echo "Unknown option: $arg (see --help)"; exit 1 ;;
  esac
done

# the settings kept in this repository, and where tmux and TPM look for theirs. tmux reads
# both ~/.tmux.conf and ~/.config/tmux/tmux.conf when both are there, and TPM then puts the
# plugins in ~/.config/tmux/plugins, not in ~/.tmux/plugins, where these settings run it
settings="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/tmux.conf"
tmux_config="$HOME/.tmux.conf"
xdg_config="${XDG_CONFIG_HOME:-$HOME/.config}/tmux/tmux.conf"
plugins="$HOME/.tmux/plugins"
if [ ! -f "$settings" ]; then
  echo "The settings are missing: $settings"; exit 1
fi

# a path as it is shown: with ~ for the home folder
shown() { if [[ "$1" == "$HOME"/* ]]; then echo "~${1#"$HOME"}"; else echo "$1"; fi; }

# the plugins a settings file asks for, one per line, as written: set -g @plugin 'owner/name'
# (or a git URL, or owner/name#branch), read as tmux_update_plugins.sh reads them
plugin_specs() {
  sed -nE "s/^[[:space:]]*set(-option)?[[:space:]]+(-g[[:space:]]+)?@plugin[[:space:]]+['\"]([^'\"]+)['\"].*/\3/p" "$1"
}
# the folder name of a plugin: the last part of its name, without #branch and .git
plugin_name() { local spec=${1%%#*}; spec=${spec%.git}; echo "${spec##*/}"; }

echo "Comparing the tmux of this computer with $(shown "$settings")"
[ $dry_run -eq 1 ] && echo "Dry run: nothing is changed"

# the programs, as program:package:what it is for; a clipboard program only where there is
# a desktop to copy to, xclip for X11 sessions and wl-copy for Wayland ones
programs=("tmux:tmux:runs the sessions" "git:git:gets the plugins")
compgen -G '/usr/share/xsessions/*.desktop' > /dev/null && programs+=("xclip:xclip:tmux-yank copies with it, X11")
compgen -G '/usr/share/wayland-sessions/*.desktop' > /dev/null && programs+=("wl-copy:wl-clipboard:tmux-yank copies with it, Wayland")
packages=()
echo
banner "${bold}Programs${reset}"
for entry in "${programs[@]}"; do
  IFS=: read -r program package purpose <<< "$entry"
  if command -v "$program" > /dev/null; then
    printf '  %-8s %-36s %s\n' "$program" "($purpose)" "${green}installed${reset}"
  else
    printf '  %-8s %-36s %s\n' "$program" "($purpose)" "${yellow}missing: package $package${reset}"
    packages+=("$package")
  fi
done
[ ${#programs[@]} -eq 2 ] && echo "  no desktop here, so no clipboard program for tmux-yank"

# what becomes of ~/.tmux.conf: nothing (the same, or a link), made, replaced, or a problem
# to solve by hand first
echo
banner "${bold}Settings${reset}"
if [ -e "$xdg_config" ]; then
  settings_do='problem'
  echo "  ${red}$(shown "$xdg_config") is there too:${reset} tmux would read it as well as"
  echo "  ~/.tmux.conf, and TPM would look for the plugins in $(shown "${xdg_config%/*}/plugins")."
  echo "  Move it away (put what you need of it in $(shown "$settings")), then run this again."
elif [ -L "$tmux_config" ]; then
  settings_do='link'
  echo "  $(shown "$tmux_config") is a link to $(readlink -f -- "$tmux_config"): left alone"
elif [ ! -e "$tmux_config" ]; then
  settings_do='make'
  echo "  $(shown "$tmux_config") is missing: it is made from $(shown "$settings")"
elif [ ! -f "$tmux_config" ]; then
  settings_do='problem'
  echo "  ${red}$(shown "$tmux_config") is not a file:${reset} move it away, then run this again"
elif cmp -s -- "$settings" "$tmux_config"; then
  settings_do='none'
  echo "  $(shown "$tmux_config") is as in $(shown "$settings")"
else
  settings_do='replace'
  echo "  $(shown "$tmux_config") differs (- what it has, + what it gets):"
  changes=$(diff -u -- "$tmux_config" "$settings" | tail -n +3 | grep -v '^@@')
  head -n 40 <<< "$changes" | sed 's/^/    /'
  lines=$(grep -c '' <<< "$changes")
  [ "$lines" -gt 40 ] && echo "    ... ($lines lines in all)"
  echo "  It is replaced, and the old one kept as $(shown "$tmux_config").<date and time>.bak"
fi

# the plugins of the settings tmux is going to read, and the ones that are missing
echo
banner "${bold}Plugins${reset}  (in $(shown "$plugins"))"
specs=(); missing=()
if [ "$settings_do" = problem ]; then
  echo "  none installed until the settings are solved"
else
  if [ "$settings_do" = link ]; then source_file=$tmux_config; else source_file=$settings; fi
  mapfile -t specs < <(plugin_specs "$source_file")
  for spec in "${specs[@]}"; do
    name=$(plugin_name "$spec")
    if [ -d "$plugins/$name" ]; then
      printf '  %-18s %s\n' "$name" "${green}installed${reset}"
    else
      printf '  %-18s %s\n' "$name" "${yellow}missing: from $spec${reset}"
      missing+=("$spec")
    fi
  done
  [ ${#specs[@]} -eq 0 ] && echo "  the settings list no plugins"
fi

# the steps there is something to do in, and the step that cannot be done
todo=()
[ ${#packages[@]} -gt 0 ] && todo+=(programs)
case $settings_do in make|replace) todo+=(settings) ;; esac
[ ${#missing[@]} -gt 0 ] && todo+=(plugins)
problems=0; [ "$settings_do" = problem ] && problems=1

if [ ${#todo[@]} -gt 0 ] && [ $dry_run -eq 0 ] && [ $yes -eq 0 ]; then
  echo
  if [ ! -t 0 ]; then
    echo "Not a terminal, so nothing can be asked: add --yes to set it up"; exit 1
  fi
  yes_no "Set up tmux as above?" || { echo "Nothing was changed"; exit 0; }
fi

# the steps that went well and those that failed, for the table at the end; and whether
# the settings or the plugins changed, which tmux takes in when it starts
good=0; bad=0; changed=0
# the settings put in place: written next to ~/.tmux.conf first and then moved over it, so
# that it is never half written; the one it replaces is copied first
write_settings() {
  local backup tmp
  if [ "$settings_do" = replace ]; then
    backup="$tmux_config.$(date +%Y-%m-%d_%H%M%S).bak"
    if ! cp -p -- "$tmux_config" "$backup"; then
      echo "  ${red}settings: could not keep a copy of $(shown "$tmux_config"): it is as it was${reset}"; return 1
    fi
  fi
  if tmp=$(mktemp -- "$tmux_config.XXXXXX") && cp -- "$settings" "$tmp" && chmod 644 -- "$tmp" && mv -- "$tmp" "$tmux_config"; then
    echo "  ${green}settings: $(shown "$tmux_config") is as in $(shown "$settings")${reset}"
    [ -n "${backup:-}" ] && echo "  the old one is in $(shown "$backup")"
    return 0
  fi
  [ -n "${tmp:-}" ] && rm -f -- "$tmp"
  echo "  ${red}settings: could not write $(shown "$tmux_config")${reset}"; return 1
}
# a plugin from GitHub, as TPM gets it: owner/name from github.com, a git URL as it is,
# #branch for another branch; never a question for a password. Not with TPM's own
# installer: it asks a running tmux where the plugins go (one without TPM's settings
# answers nothing, and it then clones into /), and starts tmux when none runs, which loads
# tmux-continuum and can bring back saved sessions
get_plugin() {
  local spec=$1 name branch url output
  name=$(plugin_name "$spec")
  branch=""; [[ "$spec" == *#* ]] && branch=${spec#*#}
  url=${spec%%#*}
  [[ "$url" =~ ^[^/:@]+/[^/:@]+$ ]] && url="https://github.com/$url"
  if output=$(GIT_TERMINAL_PROMPT=0 git clone -q --single-branch --recursive ${branch:+--branch "$branch"} -- "$url" "$plugins/$name" 2>&1); then
    echo "  $name: from $url"
  else
    output=$(grep . <<< "$output" | tail -n 1)
    # GitHub answers a name it does not have by asking who you are, which is turned off here
    [[ "$output" == *"could not read Username"* ]] && output="not on GitHub, or private"
    echo "  ${red}$name: could not get it from $url: $output${reset}"; return 1
  fi
}

if [ ${#todo[@]} -gt 0 ] && [ $dry_run -eq 0 ]; then
  echo
  banner "${bold}Setting up${reset}"
  if [ ${#packages[@]} -gt 0 ]; then
    if ! command -v apt-get > /dev/null; then
      echo "  ${red}programs: install ${packages[*]} with the package manager of this system${reset}"; bad=$((bad + 1))
    elif sudo apt-get install -y "${packages[@]}"; then
      echo "  ${green}programs: installed ${packages[*]}${reset}"; good=$((good + 1))
    else
      echo "  ${red}programs: apt could not install ${packages[*]}${reset}"; bad=$((bad + 1))
    fi
  fi
  if [[ " ${todo[*]} " == *" settings "* ]]; then
    if write_settings; then good=$((good + 1)); changed=1; else bad=$((bad + 1)); fi
  fi
  if [ ${#missing[@]} -gt 0 ]; then
    if ! command -v git > /dev/null; then
      echo "  ${red}plugins: git is needed to get them${reset}"; bad=$((bad + 1))
    else
      failed=0
      mkdir -p -- "$plugins" || failed=1
      for spec in "${missing[@]}"; do get_plugin "$spec" || failed=1; done
      if [ $failed -eq 0 ]; then
        echo "  ${green}plugins: $(count ${#missing[@]} plugin) installed${reset}"; good=$((good + 1)); changed=1
      else
        echo "  ${red}plugins: not all could be installed${reset}"; bad=$((bad + 1))
      fi
    fi
  fi
fi

echo
banner "${bold}Summary${reset}"
if [ ${#todo[@]} -eq 0 ] && [ $problems -eq 0 ]; then
  echo "tmux is set up as in $(shown "$settings"): nothing to do"
elif [ $dry_run -eq 1 ]; then
  echo "Dry run: nothing was changed"
elif [ $changed -eq 1 ]; then
  # tmux reads its settings, and TPM loads the plugins, when tmux starts
  if [ -n "${TMUX:-}" ] || tmux has-session 2> /dev/null; then
    echo "tmux is running: tmux source-file ~/.tmux.conf loads the settings and plugins"
  else
    echo "The settings and plugins load when tmux starts"
  fi
fi
echo "tmux_update_plugins.sh updates the plugins"
echo
# three steps: programs, settings, plugins; in a dry run, those there is something to do in
if [ $dry_run -eq 1 ]; then
  totals steps ${#todo[@]} $problems $((3 - ${#todo[@]} - problems)) "would do"
else
  totals steps $good $((bad + problems)) $((3 - good - bad - problems))
fi
[ $((bad + problems)) -eq 0 ]
