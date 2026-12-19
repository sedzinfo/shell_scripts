#!/usr/bin/env bash
# Runs a command, or a script of this computer, on every machine of your list
# (~/.ssh/machines.txt, the list of setup/ssh_setup_keys.sh, with the same format), and
# shows what each machine printed and whether it worked there:
#   ssh_run_all.sh 'sudo apt update && sudo apt dist-upgrade -y && sudo apt autoremove -y'
#   ssh_run_all.sh 'df -h /'
#   ssh_run_all.sh uptime
#   ssh_run_all.sh --script setup/apt_upgrade_daily.sh
# It shows the command and the machines, and asks before running it. One machine
# after the other (the default) the command can ask you things, such as the
# password of sudo or a question of apt; with --parallel all machines run at the
# same time and nothing can be asked (a sudo that needs a password fails), and
# what each machine printed is shown when all are done. The logins must not ask
# for a password: setup/ssh_setup_keys.sh sets that up, and a machine that asks is
# skipped.
#   ssh_run_all.sh [options] command      (the options before the command)
#   --list ~/servers.txt   another list of machines
#   --parallel             all machines at the same time
#   --yes                  runs without asking first
#   --script file [arguments]   instead of a command, a script of this computer, which
#                          bash runs there (no copy of it is needed there). The last
#                          option: the words after the file are the script's arguments
# What each machine printed stays in ~/.cache/ssh_run_all until the next run.
# The exit code is 1 if the command failed on a machine, or a machine could not
# be reached or asked for a password.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/lib/helpers.sh" || exit 1

file="$HOME/.ssh/machines.txt"; parallel=0; yes=0; command_words=(); script=""; script_args=()
# the options come first; from the first other word on, everything is the command
# (ssh_run_all.sh df -h / runs df -h /), and after --script file the script's arguments
while [ $# -gt 0 ]; do
  if [ ${#command_words[@]} -gt 0 ]; then
    command_words+=("$1"); shift; continue
  fi
  case "$1" in
    --list)     file=${2:-}; shift ;;
    --parallel) parallel=1 ;;
    --yes)      yes=1 ;;
    --script)   [ $# -lt 2 ] && { echo "--script needs a file (see --help)"; exit 1; }
                script=$2; script_args=("${@:3}"); break ;;
    -h|--help)  sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    --)         shift; command_words+=("$@"); break ;;
    -*)         echo "Unknown option: $1 (see --help)"; exit 1 ;;
    *)          command_words+=("$1") ;;
  esac
  shift
done

if [ -n "$script" ]; then
  if [ ! -f "$script" ]; then
    echo "No such script: $script"; exit 1
  fi
  command=$(remote_script "$script" "${script_args[@]}")
  shown="$script${script_args[*]:+ ${script_args[*]}}  (a script of this computer, run there with bash)"
else
  command="${command_words[*]}"
  shown=$command
fi
if [ -z "$command" ]; then
  echo "Which command? For example: ssh_run_all.sh 'df -h /'  (see --help)"; exit 1
fi
if [ ! -f "$file" ]; then
  echo "No list of machines: $file (setup/ssh_setup_keys.sh --help says how to write it)"; exit 1
fi

read_machines "$file"
if [ ${#m_lines[@]} -eq 0 ]; then
  echo "No machines in $file"; exit 1
fi

if [ -n "$script" ]; then
  echo "Script:   ${bold}$shown${reset}"
else
  echo "Command:  ${bold}$shown${reset}"
fi
echo "Machines: ${m_names[*]}"
[ $parallel -eq 1 ] && echo "All at the same time (--parallel): the command cannot ask anything"
if [ $yes -eq 0 ]; then
  if [ ! -t 0 ]; then
    echo "Not a terminal, so nothing can be asked: add --yes to run it"; exit 1
  fi
  yes_no "Run it on these ${#m_lines[@]} machines?" || { echo "Nothing was run"; exit 0; }
fi

logs="${XDG_CACHE_HOME:-$HOME/.cache}/ssh_run_all"
rm -rf "$logs"; mkdir -p "$logs"

# runs the command on machine number $1, with what it prints in its log; the
# exit code is the command's, or 255 when ssh could not log in
run_on() {
  local index=$1 tty=(-T)
  parse_line "${m_lines[$index]}"
  [ $parallel -eq 0 ] && [ -t 0 ] && tty=(-t)
  # LogLevel=ERROR: without "Connection to ... closed." after each machine
  ssh "${tty[@]}" -o BatchMode=yes -o ConnectTimeout=10 -o LogLevel=ERROR "${login_args[@]}" "$destination" "$command"
}

# file name of a machine's log
log_of() { echo "$logs/${1//\//_}.log"; }

# what happened on machine number $1, from its exit code. 255 is the code of ssh
# when it cannot log in, but a command can end with it too: a second login,
# without the command, tells them apart, and says why ssh could not log in
ok=(); failed=(); asks=(); unreachable=()
outcome() {
  local label=${m_names[$1]} status=$2 seconds=$3 probe
  if [ "$status" -eq 0 ]; then
    echo "  ${green}done in ${seconds}s${reset}"; ok+=("$label"); return
  fi
  if [ "$status" -eq 255 ]; then
    parse_line "${m_lines[$1]}"
    if probe=$(ssh -n -o BatchMode=yes -o ConnectTimeout=10 -o LogLevel=ERROR "${login_args[@]}" "$destination" exit 2>&1); then
      :   # it logs in, so the 255 is the command's
    elif grep -qE "Permission denied|No more authentication methods" <<< "$probe"; then
      echo "  ${yellow}asks for a password: skipped (setup/ssh_setup_keys.sh sets up the key)${reset}"; asks+=("$label"); return
    elif grep -q "Host key verification failed" <<< "$probe"; then
      echo "  ${yellow}not known yet: log in once with ssh to confirm its fingerprint${reset}"; unreachable+=("$label"); return
    else
      echo "  ${red}cannot reach it: $(grep . <<< "$probe" | tail -n 1 | tr -d '\r')${reset}"; unreachable+=("$label"); return
    fi
  fi
  echo "  ${red}failed with exit code $status, after ${seconds}s${reset}"; failed+=("$label ($status)")
}

if [ $parallel -eq 0 ]; then
  for i in "${!m_lines[@]}"; do
    echo
    banner "${bold}${m_names[$i]}${reset}"
    start=$SECONDS
    # in a terminal the command can ask you things; otherwise it reads nothing
    if [ -t 0 ]; then
      run_on "$i" 2>&1 | tee "$(log_of "${m_names[$i]}")"
    else
      run_on "$i" 2>&1 < /dev/null | tee "$(log_of "${m_names[$i]}")"
    fi
    status=${PIPESTATUS[0]}
    outcome "$i" "$status" $((SECONDS - start))
  done
else
  declare -A pid_of=() started=()
  for i in "${!m_lines[@]}"; do
    run_on "$i" > "$(log_of "${m_names[$i]}")" 2>&1 < /dev/null &
    pid_of[$!]=$i; started[$i]=$SECONDS
  done
  echo "Running on $(count "${#m_lines[@]}" machine)..."
  declare -A status_of=() seconds_of=()
  for _ in "${!m_lines[@]}"; do
    wait -n -p done_pid; status=$?
    i=${pid_of[$done_pid]}
    status_of[$i]=$status; seconds_of[$i]=$((SECONDS - ${started[$i]}))
    echo "  ${m_names[$i]} finished ($((${#status_of[@]})) of ${#m_lines[@]})"
  done
  for i in "${!m_lines[@]}"; do
    echo
    banner "${bold}${m_names[$i]}${reset}"
    cat "$(log_of "${m_names[$i]}")"
    outcome "$i" "${status_of[$i]}" "${seconds_of[$i]}"
  done
fi

echo
banner "${bold}Summary${reset}"
[ ${#ok[@]} -gt 0 ] && echo "${green}Done on: ${ok[*]}${reset}"
[ ${#failed[@]} -gt 0 ] && echo "${red}Failed on: ${failed[*]}${reset}"
[ ${#asks[@]} -gt 0 ] && echo "${yellow}Ask for a password, skipped: ${asks[*]}${reset}"
[ ${#unreachable[@]} -gt 0 ] && echo "${red}Could not reach: ${unreachable[*]}${reset}"
echo "What each machine printed: $logs"
echo
totals machines ${#ok[@]} $((${#failed[@]} + ${#asks[@]} + ${#unreachable[@]})) 0
[ ${#failed[@]} -eq 0 ] && [ ${#unreachable[@]} -eq 0 ] && [ ${#asks[@]} -eq 0 ]
