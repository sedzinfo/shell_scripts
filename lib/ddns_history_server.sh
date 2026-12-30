#!/usr/bin/env bash
# The part of monitor/ddns_history that runs on the machine whose log is read: ddns_history.sh and
# ddns_history.ps1 send it over ssh. Read-only.
#   ddns_history_server.sh LOG DAYS    the log (a pattern: the newest file that fits it), and how
#                                      many days back to look (0: all of it)
# It prints one line per line to show, as line|LEVEL|TEXT (level g grey, r red, y yellow, or
# empty), and then the numbers of the summary, as
#   sum|disconnections|time offline|IP changes|addresses|last address
# or, when there is nothing to read, problem|TEXT. The address of the update has a key in it that
# lets anyone change the DNS name, so no line of the log itself is ever printed.

export LC_ALL=C
pattern=${1/#\~\//$HOME/}; days=${2:-0}
# the pattern is not split at spaces, only filled in
IFS= ; set +f
log=""
for file in $pattern; do
  [ -f "$file" ] || continue
  if [ -z "$log" ] || [ "$file" -nt "$log" ]; then log=$file; fi
done
unset IFS
if [ -z "$log" ]; then echo "problem|no log $1 there"; exit 0; fi
if [ ! -r "$log" ]; then echo "problem|$log cannot be read by $(id -un)"; exit 0; fi
since=""
[ "$days" -gt 0 ] && since=$(date -d "$days days ago" '+%Y-%m-%d %H:%M:%S')

awk -v log_name="$log" -v since="$since" -v now="$(date '+%Y-%m-%d %H:%M:%S')" '
# a time such as 2026-12-29 15:29:48 in minutes, to subtract one from another (mktime is not in
# every awk)
function minutes(t,    y, m, d) {
  y = substr(t, 1, 4) + 0; m = substr(t, 6, 2) + 0; d = substr(t, 9, 2) + 0
  d += 367 * y - int(7 * (y + int((m + 9) / 12)) / 4) + int(275 * m / 9)
  return d * 1440 + substr(t, 12, 2) * 60 + substr(t, 15, 2)
}
function short(t) { return substr(t, 1, 16) }
# minutes as 2d 4h, 5h 30m or 7m
function age(n) {
  if (n >= 1440) return int(n / 1440) "d " int(n % 1440 / 60) "h"
  if (n >= 60) return int(n / 60) "h " n % 60 "m"
  return n "m"
}
function count(n, word) { return n " " word (n == 1 ? "" : "s") }
function show(level, text) { print "line|" level "|" text }
# the end of the disconnection that is open: back at this time, or last seen offline then
function back(t, how) {
  lasted = at[t] - at[open] + (how == "" ? 0 : every)
  if (lasted < 0) lasted = 0   # the clock went back
  offline += lasted
  drops[++dropped] = sprintf("  %s   %-16s   %s", short(time[open]), how == "" ? short(time[t]) : how, age(lasted))
  open = 0
}

{ sub(/\r$/, "") }
# wget starts each check with its time and the address it asks; a second try is the same check
/^--[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] / {
  if ($3 ~ /^\(try:/) next
  t = substr($1, 3) " " substr($2, 1, 8)
  reading = (t >= since)
  if (reading) time[++n] = t
  next
}
!reading { next }
/ connected\.$/ { reached[n] = 1 }
/failed: |unable to resolve/ { failed[n] = 1 }
# the two answers of FreeDNS: both say the address that the check came from
/^Updated .* to [0-9a-f]/ { for (i = 2; i < NF; i++) if ($i == "to") address[n] = $(i + 1) }
/Address [0-9a-f.:]+ has not changed/ { for (i = 1; i < NF; i++) if ($i == "Address") address[n] = $(i + 1) }

END {
  # a last check without an answer or an error is still running
  if (n > 0 && !(n in address) && !(n in failed)) n--
  if (n == 0) { print "problem|no checks in " log_name (since == "" ? "" : " since " short(since)); exit }

  # the time between two checks: the most common one
  for (i = 1; i <= n; i++) at[i] = minutes(time[i])
  every = 1; most = 0
  for (i = 2; i <= n; i++) {
    gap = at[i] - at[i - 1]
    if (gap > 0 && ++times[gap] > most) { most = times[gap]; every = gap }
  }

  for (i = 1; i <= n; i++) {
    day = substr(time[i], 1, 10)
    if (day != days[ndays]) days[++ndays] = day
    checks[day]++
    if (i > 1 && at[i] - at[i - 1] > 3 * every) {
      if (open) back(i - 1, "not known")
      gaps[++ngaps] = sprintf("  no checks from %s to %s: the machine was off or asleep, or cron did not run", short(time[i - 1]), short(time[i]))
    }
    if (i in address) {
      if (open) back(i, "")
      a = address[i]
      if (last != "" && a != last) { changes++; day_changes[day]++; if (a in seen) returns++ }
      if (!(a in seen)) { list[++naddresses] = a; first_seen[a] = time[i]; if (length(a) > width) width = length(a) }
      seen[a]++; last_seen[a] = time[i]; last = a
    } else if ((i in reached) && !(i in failed)) {
      if (open) back(i, "")
      unanswered++
    } else if (!open) {
      open = i; disconnections++; day_drops[day]++
    }
  }
  if (open) back(n, "not yet")

  show("", "  " count(n, "check") (most ? ", one every " every " min" : "") ", from " short(time[1]) " to " short(time[n]) " (" log_name ")")
  if (most && minutes(now) - at[n] > 3 * every)
    show("y", "  the last check is " age(minutes(now) - at[n]) " old: the update does not run any more")
  for (i = 1; i <= ngaps; i++) show("y", gaps[i])
  if (unanswered) show("", "  " count(unanswered, "check") " reached FreeDNS but got no answer: not counted, as the line was up")

  show("", "")
  show("g", "  day          checks   disconnections   IP changes")
  for (i = 1; i <= ndays; i++) {
    day = days[i]
    show("", sprintf("  %s   %6d   %14d   %10d", day, checks[day], day_drops[day], day_changes[day]))
  }
  if (dropped) {
    show("", "")
    show("g", "  disconnected at    back at            for about")
    for (i = 1; i <= dropped; i++) show("r", drops[i])
  }
  if (naddresses) {
    if (width < 14) width = 14
    show("", "")
    show("g", sprintf("  %-" width "s   first seen         last seen          checks", "public address"))
    for (i = 1; i <= naddresses; i++) {
      a = list[i]
      show("", sprintf("  %-" width "s   %s   %s   %6d", a, short(first_seen[a]), short(last_seen[a]), seen[a]))
    }
  }
  if (returns) show("y", "  " returns " of the " count(changes, "IP change") " went back to an address it had before")
  print "sum|" disconnections + 0 "|" (offline > 0 ? age(offline) : "-") "|" changes + 0 "|" naddresses + 0 "|" (last == "" ? "-" : last)
}' "$log"
