# shell_scripts

Small bash scripts: looking after many git repositories at once, and keeping an eye on the machine and on the websites and their apps.
The git scripts work on `~/GitHub` by default; if that folder does not exist, they ask for one
(Tab completes paths, `~` works, an empty answer quits). Each one except `hw_traffic.sh`,
`machine_new.sh`, `tmux_setup.sh`, `tmux_update_plugins.sh`, `history_dedup.sh`,
`apt_upgrade_daily.sh` and `app_archive_install.sh` also comes as a PowerShell script for
Windows (`.ps1`); see [Windows](#windows). One is a Python script, `lan_watch.py`, which runs on
both as it is.

The scripts that are run once, to set up a computer or to leave it, are in [`setup/`](setup):
`machine_new.sh`, `machine_leave.sh`, `ssh_setup_keys.sh`, `path_add.sh`,
`shiny_server_install.sh`, `shiny_server_https.sh`, `tmux_setup.sh`,
`app_archive_install.sh` and `apt_upgrade_daily.sh`. The scripts for
git repositories (`git_*.sh`) are in [`git/`](git), those for R packages and Shiny apps
(`r_*.sh`) in [`r/`](r), those for PDF files (`pdf_*.sh`) in [`pdf/`](pdf),
and those that watch the machine and the network
(`hw_traffic.sh`, `hw_watch.sh`, `hw_disks.sh`, `speed_disk.sh`, `speed_lan.sh`,
`lan_devices.sh`, `lan_watch.py`, `ssh_health_all.sh`, `ddns_check.sh`, `ddns_history.sh`) in
[`monitor/`](monitor); the rest stay in this folder. A new script in `git/` starts with `git_`, one in `r/` with `r_` and one
in `pdf/` with `pdf_`: all these
folders are on the PATH together, so two scripts with the same name would clash, and the
shell would silently run the first one it finds. `path_add.sh` puts this folder, `git/`,
`r/`, `monitor/` and `pdf/` on the PATH, so that
the other scripts run by name from any folder; `setup/` stays off it, so its scripts are run
with their path, such as
`~/GitHub/shell_scripts/setup/machine_new.sh`.

The functions that several scripts share, such as the question that offers to install a
missing program, are in [`lib/`](lib): [`helpers.sh`](lib/helpers.sh) for the bash scripts and
[`helpers.ps1`](lib/helpers.ps1) for the PowerShell ones. The scripts load them from there
(like `setup/`, `lib/` stays off the PATH). So a script runs from this folder, or from a copy
of all of it: one copied on its own stops, saying that `lib/helpers.sh` (or
`lib/helpers.ps1`) is not there.

Every script asks before it deletes, overwrites, pushes or installs anything, after
showing what that is. Where a script has `--yes` (`-Yes` on Windows), that answers
the question in advance; without a terminal to ask in (cron), such a script does
nothing unless given `--yes`. Colors are used only on a terminal: in a file or the
mail of cron the text is plain. A script that takes a folder and names (of
repositories or packages) takes the folder as a path, such as `~/GitHub`, `.` or
`../work`: a plain word is a name, even when a folder of that name is where it runs.

A script that works through several things, such as repositories, packages or machines, ends
with a table of how many succeeded, how many failed and for how many nothing was done, with
the names of what failed above it:

```text
Summary
  repositories   succeeded   failed   nothing done
            24           3        1             20
```

The exit code is 1 when anything failed. Nothing is done for what needs nothing, such as a
repository that is up to date, and for what the script skips. With `--dry-run` or `--check`
the second column is what it would do, such as *would push*. The scripts that only report,
such as `git_status_all.sh`, `r_actions_all.sh` and `r_universe_all.sh`, have no such table:
they end with 1 when they find a problem (red). Some also find warnings (yellow), which leave
the exit code 0 unless `--strict` is given: `hw_disks.sh`, `ssh_health_all.sh`,
`r_universe_all.sh` and `pdf_fonts.sh`.

A script started from the file manager (a double-click, then *Run in Terminal*; on Windows,
*Run with PowerShell*) runs in a window of its own, which would close as soon as the script
ends. There it waits for Enter first, so that you can read what it did; on Linux, Ctrl+C
still closes it at once. In a terminal, from cron and when one script runs another, it does
not wait. To never wait, set `SHELL_SCRIPTS_NO_PAUSE=1`.

When a program a script needs is missing (`lm-sensors`, `alsa-utils`, `pciutils`,
`curl`, `jq`, `fio`, `smartmontools`, `dnsutils`, `poppler-utils`, `mupdf-tools`,
`ghostscript`, R), the script says what it is for and asks before installing it with
`sudo apt install`. Answer no and it goes on with what it can (`git_clone_all.sh`
stops, since it cannot work without `curl` and `jq`). Graphics drivers such as
NVIDIA's are never offered. On Windows, missing programs are installed without asking (see
[Windows](#windows)).

## Which script does what

One row per script. On Linux, run `name.sh`; on Windows, `name.ps1` where the last column
says yes ("over ssh": the `.ps1` runs the `.sh` on a Linux machine). Each name links to its
section below, which shows how to use it. Every script also explains itself:
`name.sh --help` on Linux, `name.ps1 -?` (or `Get-Help name.ps1`) on Windows.

**[`git/`](git): every git repository in `~/GitHub` at once**

| Script | What it does | Windows |
|---|---|---|
| [`git_status_all`](#git_status_allsh) | What is not on GitHub yet, one line per repository | yes |
| [`git_pull_all`](#git_pull_allsh) | Pulls every repository (fast-forward only) | yes |
| [`git_push_prepared_all`](#git_push_prepared_allsh) | Pushes every repository, once the R packages its commits change are prepared (help pages, website, manifest), committed and pass R CMD check; or as it is, without checking anything | yes |
| [`git_clone_all`](#git_clone_allsh) | Clones the repositories of a GitHub user that are not here yet | yes |
| [`git_actions_all`](#git_actions_allsh) | The latest GitHub Actions run of every workflow of every repository, problems first | yes |
| [`git_large_files_all`](#git_large_files_allsh) | Finds the files that GitHub would refuse or warn about, and the files for Git LFS | yes |
| [`git_lfs_prune_all`](#git_lfs_prune_allsh) | Frees the disk space of old Git LFS versions | yes |
| [`git_branches_all`](#git_branches_allsh) | Lists the local branches that are merged, deleted on GitHub or only here, and deletes the merged ones | yes |
| [`git_emails_all`](#git_emails_allsh) | Finds the email addresses in the files (text, PDF, Office) and commits of every repository, so that none of yours is public by mistake | yes |

**[`r/`](r): R packages and Shiny apps**

| Script | What it does | Windows |
|---|---|---|
| [`r_prepare_all`](#r_prepare_allsh) | Makes every R package ready to push, step by step: help pages, install, R CMD check, website, manifests, PDF manual and tarball | yes |
| [`r_document_all`](#r_document_allsh) | Updates the help pages and NAMESPACE from roxygen, as `devtools::document()` does | yes |
| [`r_install_all`](#r_install_allsh) | Installs every R package from its folder, as `devtools::install()` does | yes |
| [`r_cmd_check_all`](#r_cmd_check_allsh) | Runs R CMD check on every package and lists the errors, warnings and notes | yes |
| [`r_pkgdown_all`](#r_pkgdown_allsh) | Builds the pkgdown website of every package, or only the ones that are out of date, or lists which are | yes |
| [`r_manifest_update_all`](#r_manifest_update_allsh) | Regenerates the `manifest.json` of the Shiny apps, which Posit Connect Cloud deploys from, or checks that each lists every file its app needs | yes |
| [`r_pdf_all`](#r_pdf_allsh) | Makes the PDF reference manual of every package | yes |
| [`r_screenshots_all`](#r_screenshots_allsh) | Takes clean screenshots of the Shiny apps for their READMEs, one per tab, desktop and phone | yes |
| [`r_article_caches_stale_all`](#r_article_caches_stale_allsh) | Finds the knitr caches of articles that are older than the functions they use | yes |
| [`r_actions_all`](#r_actions_allsh) | Did the latest GitHub Actions build and check of every R package pass? | yes |
| [`r_universe_all`](#r_universe_allsh) | Is every R package built on R-universe from its latest commit, and did its checks pass? | yes |
| [`r_install_dependencies`](#r_install_dependenciessh) | Installs what the R code of one repository needs: system packages, then R packages | yes |
| [`r_install_dependencies_all`](#r_install_dependencies_allsh) | Installs what all the R packages and Shiny apps need, for all users, here or on another machine | over ssh |
| [`r_shiny_deploy_all`](#r_shiny_deploy_allsh) | Copies the Shiny apps to a machine with Shiny Server, over ssh | yes |

**[`monitor/`](monitor): this machine and the network**

| Script | What it does | Windows |
|---|---|---|
| [`hw_watch`](#hw_watchsh) | Live view of the RAM, CPU, GPUs, temperatures and fans; a tone when RAM runs low. On a Raspberry Pi also the power supply and throttling | yes |
| [`hw_traffic`](#hw_trafficsh) | Live graphs of what each network adapter sends and receives | no |
| [`hw_disks`](#hw_diskssh) | The health of every drive: SMART result, temperature, hours, wear, bad sectors, errors and the last self-test, with what the problems mean | yes |
| [`speed_disk`](#speed_disksh) | Reading and writing speed of every drive, as CrystalDiskMark measures it | yes |
| [`speed_lan`](#speed_lansh) | Network speed to another machine, with iperf3 | yes |
| [`lan_devices`](#lan_devicessh) | The devices on the local network: address, maker and name | yes |
| [`lan_watch`](#lan_watchpy) | Warns when a new device joins the local network | yes |
| [`ssh_health_all`](#ssh_health_allsh) | The health of every machine of `~/.ssh/machines.txt` in one table: reachable, load, RAM, disks, reboot, updates, failed services, services that keep restarting, a start that never finished, temperature, Raspberry Pi power, clock, Shiny Server, Apache | yes |
| [`ddns_check`](#ddns_checksh) | Checks that dynamic DNS names point at the right public IP address, and that the forwarded ports answer from outside | yes |
| [`ddns_history`](#ddns_historysh) | How many times a machine lost its internet connection and how many times its public IP address changed, from its FreeDNS log | yes |

**[`pdf/`](pdf): PDF files**

| Script | What it does | Windows |
|---|---|---|
| [`pdf_compare`](#pdf_comparesh) | Puts two versions of a PDF (or two folders of them) side by side, page by page, with the changed pages marked | yes |
| [`pdf_comments`](#pdf_commentssh) | Lists the comments in PDF files (notes, highlights, ...) with their page, author, date and text | yes |
| [`pdf_grep`](#pdf_grepsh) | Searches many PDFs for words or phrases, ignoring case and Greek accents, and shows the page and line | yes |
| [`pdf_info`](#pdf_infosh) | The facts of PDF files, a card for each: size, pages, page sizes (A4, Letter, ...), rotation, version, title, author, dates, encryption, tags, forms, JavaScript, attached files | yes |
| [`pdf_fonts`](#pdf_fontssh) | Lists the fonts of PDF files and flags the ones that are not embedded or whose text cannot be searched; with many files, the fonts that only some use (a fallback font) | yes |
| [`pdf_compress`](#pdf_compresssh) | Makes PDF files smaller for e-mail, with the size before and after, and checks that pages, text, comments, links and fonts are still there | yes |

**[`setup/`](setup): run once, with their path**

| Script | What it does | Windows |
|---|---|---|
| [`machine_new`](#machine_newsh) | Sets up a new Linux Mint computer with the programs of the old one | no |
| [`machine_leave`](#machine_leavesh) | Before handing back a computer: checks that all is on GitHub, then removes your repositories and logins | yes |
| [`path_add`](#path_addsh) | Puts this folder, `git/`, `r/`, `monitor/` and `pdf/` on the PATH | yes |
| [`ssh_setup_keys`](#ssh_setup_keyssh) | Logins without a password to every machine of `~/.ssh/machines.txt` | yes |
| [`apt_upgrade_daily`](#apt_upgrade_dailysh) | Makes a Linux machine update itself every night (apt update, dist-upgrade and autoremove); on every machine with `ssh_run_all.sh --script` | with `ssh_run_all.ps1` |
| [`shiny_server_install`](#shiny_server_installsh) | Installs Shiny Server with R and typst, here or on another machine (a Raspberry Pi too) | over ssh |
| [`shiny_server_https`](#shiny_server_httpssh) | Puts Apache with https (Let's Encrypt) in front of Shiny Server | over ssh |
| [`tmux_setup`](#tmux_setupsh) | Installs tmux with the settings and plugins kept in `setup/tmux.conf` | no |
| [`app_archive_install`](#app_archive_installsh) | Installs a program that comes as an archive (such as the `.tar.gz` of VS Code) for your user, with its commands and a menu entry | no |

**This folder**

| Script | What it does | Windows |
|---|---|---|
| [`sites_check`](#sites_checksh) | Checks that the websites, all their pages and their Shiny apps are live and work | yes |
| [`ssh_run_all`](#ssh_run_allsh) | Runs a command, or a script of this computer, on every machine of `~/.ssh/machines.txt` | yes |
| [`history_dedup`](#history_dedupsh) | Removes the duplicate commands from the bash history | no |
| [`tmux_update_plugins`](#tmux_update_pluginssh) | Updates the tmux plugins without touching your settings | no |

## app_archive_install.sh

```bash
setup/app_archive_install.sh ~/Downloads/code-stable-x64-1797643138.tar.gz   # asks first
setup/app_archive_install.sh --dry-run FILE    # only shows what it would do
setup/app_archive_install.sh --yes FILE        # without asking
setup/app_archive_install.sh --name NAME FILE  # under another name
setup/app_archive_install.sh --remove vscode   # takes it away again
```

Installs a program that comes as an archive to unpack rather than as a package, for your user
alone, so no administrator rights are needed. It unpacks the archive into
`~/.local/opt/<name>`, links the commands of its `bin/` folder into `~/.local/bin`, which is on
the PATH, and puts it in the menu when the archive has an icon for it. The name comes from the
folder inside the archive: `VSCode-linux-x64` gives `vscode`. It first shows what it would do,
and asks:

```text
################################################################################
Archive  ~/Downloads/code-stable-x64-1797643138.tar.gz (347.5 MB)
  unpacking it to see what is in it...
  953.4 MB in VSCode-linux-x64

################################################################################
Folder
  ~/.local/opt/vscode is made

################################################################################
Commands  (links in ~/.local/bin)
  code           -> ~/.local/opt/vscode/bin/code
    code is also /usr/bin/code (package code): two copies, one name
    typing code runs this new copy, as ~/.local/bin comes first on the PATH
  code-tunnel    -> ~/.local/opt/vscode/bin/code-tunnel

################################################################################
Menu
  "VSCode" in the menu, from ~/.local/share/applications/vscode.desktop, starts ~/.local/opt/vscode/bin/code
  with the icon resources/app/resources/linux/code.png

Install vscode as above? [y/N]:
```

Run it again with a newer archive to update the program: the old copy is replaced, and
removed once the new one is in place. A `data/` folder in it, where a portable VS Code keeps
its settings and extensions, moves into the new copy. A file in `~/.local/bin` or a menu
entry of the same name that this script did not make is left alone, and that step fails. A
command that is also elsewhere on the PATH is shown, as above, with the copy that runs when
you type its name.

When the program also comes as a package that updates itself, as VS Code does with apt from
Microsoft's repository, the package is the better choice: apt updates it with the rest of the
system, and this script makes a second copy that only it updates.

## apt_upgrade_daily.sh

```bash
ssh_run_all.sh --script setup/apt_upgrade_daily.sh            # every machine of ~/.ssh/machines.txt
ssh_run_all.sh --script setup/apt_upgrade_daily.sh --check    # only shows what it would change
ssh_run_all.sh --script setup/apt_upgrade_daily.sh --remove   # takes it away again
setup/apt_upgrade_daily.sh                                    # on the machine itself
```

Makes a Linux machine with apt (Raspberry Pi OS, Debian, Ubuntu, Linux Mint) update itself
every night, as `sudo apt update && sudo apt dist-upgrade -y && sudo apt autoremove -y` would.
It puts in a systemd timer, `apt-dist-upgrade.timer`, which runs these as root at 04:00, at a
random moment in the hour after; a machine that was off then runs them within an hour of
starting. It shows what it would change and asks first (`--yes` answers in advance). sudo asks
for its password on the machines that need one, once, to put the timer in; the runs need none.
From Windows: `ssh_run_all.ps1 -Script setup\apt_upgrade_daily.sh`.

The runs ask nothing: a configuration file you changed is kept (the package's new one is put
next to it, ending in `.dpkg-dist`), other questions get their default answer, and apt waits
up to half an hour for another apt to finish. An upgrade that stopped halfway, such as at a
power cut, is finished first, and downloaded packages are deleted once installed, as `apt`
does. The machine is not restarted: `ssh_health_all.sh` shows when an update needs that, and a
run that failed as a failed unit. What the runs printed: `journalctl -u apt-dist-upgrade`;
when the next one is: `systemctl list-timers apt-dist-upgrade`.

It is a timer, not a cron job, so that a failed run shows in `ssh_health_all.sh` (the machines
cannot mail what cron prints), and a machine that was off at 04:00 catches up. Running the
script again changes the timer only where it differs from this version, and shows the
difference first. On a machine whose start never finished (`systemctl is-system-running` says
`starting`), no timer runs, and the script says what systemd waits for. A release whose support
ended, such as Debian 10, gets no updates: its packages come only from `archive.debian.org` (or
`old-releases.ubuntu.com` for Ubuntu), so the script says so and changes nothing there. The exit
code is 1 if the timer could not be put in or taken away, cannot start, or its last run failed.

## ddns_check.sh

```bash
ddns_check.sh                                 # the DNS names of ~/.ssh/machines.txt
ddns_check.sh myhost.example.com              # this name (or several)
ddns_check.sh --ports 5000,5003,80 myhost.example.com
ddns_check.sh --from 'me@myhost.example.com -p 5000' myhost.example.com
ddns_check.sh --from myhost.example.com       # the network of that machine of the list
ddns_check.sh --list ~/servers.txt            # another list of machines
ddns_check.sh --timeout 10                    # seconds a port has to answer (default 5)
```

Checks that dynamic DNS names (a FreeDNS name for the router of a house, for example) point at
the right public IP address, and that the forwarded ports answer from outside. It has three
parts:

- **Public address**: the address the names should point at. By default that of this network,
  from `api.ipify.org` (`ipv4.icanhazip.com` when that does not answer). With `--from` it is
  that of another network, asked over ssh: the machine there runs `curl` against the same
  services. `--from` takes a login as you would type it after `ssh` (`'me@myhost.example.com
  -p 5000'`), or the host name of a line of `~/.ssh/machines.txt`. To check a house from outside
  it, use a machine on another network.
- **DNS**: for each name, the A record from the resolver of this system and from the name's own
  name server (the first of its zone's name servers that answers; a server that refuses,
  fails or only refers to another one is skipped), so that a stale cache shows. A name with
  many addresses shows one and how many more, such as `203.0.113.7 (+3)`. The names are looked
  up 8 at a time. The verdict is **ok** when both have the public address; **STALE CACHE** when the
  resolver answers something else (or an old record) and the name server has the right address;
  **WRONG IP** when the name points elsewhere; **NO ADDRESS** when it does not resolve;
  **NS NO ANSWER** when no name server answers; **UNKNOWN** when the public address could not be
  found.
- **Ports**: a TCP connection with a timeout: **open**, **refused** (the machine answers that
  nothing listens) or **no answer** (nothing came back in time, or there is no route). The
  ports are tried at the public address, so that they test the router, also when the name
  points elsewhere; only when the public address is unknown, at the first address the resolver
  gives. The part says which: a line under the table. All ports are tried at the same time.
  A port or name given twice is checked once.

```text
################################################################################
Public address
  203.0.113.7   this network, from api.ipify.org
################################################################################
DNS
  verdict       name                  system resolver   name server    asked
  ok            myhost.example.com    203.0.113.7       203.0.113.7    ns1.example.com
  STALE CACHE   other.example.com     198.51.100.4      203.0.113.7    ns1.example.com
################################################################################
Ports
  verdict     name                address        port
  open        myhost.example.com  203.0.113.7    5000
  open        myhost.example.com  203.0.113.7    5003
  no answer   myhost.example.com  203.0.113.7      80
  tried at the public address 203.0.113.7, whatever the names resolve to
################################################################################
Summary
With a problem (2):
  other.example.com: the resolver answers 198.51.100.4, the name server 203.0.113.7
  myhost.example.com: port 80 no answer
```

Without `--ports`, the ports of a name are the ssh port of its line in the list (as `ssh -G`
resolves it, so `~/.ssh/config` applies), and 80 and 443. Without names, the names are the DNS
names of the list (the format of [`ssh_setup_keys.sh`](#ssh_setup_keyssh)): not IP addresses,
not `.local` names, not names without a dot, and not machines behind a jump host. The list is
optional when names are given.

A check from inside the network that the name points at depends on the router's loopback
(hairpin NAT): a router without it does not answer its own public address from inside, so a
port that works from outside shows *no answer*. Check from another network, or with `--from`
from a machine there. To use other services for the public address, set `DDNS_IP_SERVICES` to
their addresses, separated by spaces.

The name server is asked with `dig` (offered as `dnsutils` when missing; without it that column
says *not checked* and is no problem); on Windows with `Resolve-DnsName`. `curl` is needed here,
and `ssh` for `--from` and the list. It only reports and never changes anything. The exit code is
1 when a name does not resolve, points elsewhere, a port does not answer, or the public address
is unknown, and also for a wrong option or name.

## ddns_history.sh

```bash
ddns_history.sh                                  # every machine of ~/.ssh/machines.txt
ddns_history.sh myhost.example.com:5000          # this machine (or several)
ddns_history.sh 'me@myhost.example.com -p 5000'  # a login as you type it after ssh, in quotes
ddns_history.sh --days 2                         # only the last 2 days
ddns_history.sh --log '~/freedns.log'            # another log (default /tmp/freedns_*.log)
ddns_history.sh --list ~/servers.txt             # another list of machines
```

Shows how many times a machine lost its internet connection, and how many times its public IP
address changed. It logs in over ssh and reads the log of the cron job that keeps the machine's
FreeDNS name up to date. Every few minutes that job asks FreeDNS, which answers with the address
it was asked from; a check that could not reach FreeDNS is a disconnection. Checks that fail one
after the other are one disconnection.

```text
################################################################################
me@myhost.example.com:5000
  14 checks, one every 5 min, from 2026-12-30 10:37 to 2026-12-30 11:42 (/tmp/freedns_myhost_example_com.log)

  day          checks   disconnections   IP changes
  2026-12-30       14                2            3

  disconnected at    back at            for about
  2026-12-30 10:47   2026-12-30 11:02   15m
  2026-12-30 11:22   2026-12-30 11:27   5m

  public address   first seen         last seen          checks
  203.0.113.7      2026-12-30 10:37   2026-12-30 11:42        5
  198.51.100.4     2026-12-30 11:02   2026-12-30 11:17        3
  192.0.2.15       2026-12-30 11:27   2026-12-30 11:32        2
  1 of the 3 IP changes went back to an address it had before
################################################################################
Summary
  machine                      disconnections   time offline   IP changes   addresses   last address
  me@myhost.example.com:5000                2            20m            3           3   203.0.113.7
```

What to know when you read it:

- The checks are minutes apart. A shorter disconnection shows only when a check falls in it, or
  as an IP change, and the times are as exact as the checks.
- It is what that machine saw. When two machines of one network do not agree, the trouble is in
  the network or the machine, not in the internet line.
- Many changes back to an address it had before mean that the machine reaches the internet
  through two addresses in turns.
- A log in `/tmp`, where the cron line of FreeDNS puts it, starts again when the machine does. To
  keep it, write it somewhere else in the crontab and give that file with `--log`.
- Two things are shown but not counted as disconnections: a time without checks, as when the
  machine was off, and a check that reached FreeDNS but got no answer. It also says when the log
  is no longer written.

The log is the one of the cron line with `wget` that freedns.afraid.org gives for a name. The
machines are those of `~/.ssh/machines.txt` (the format of
[`ssh_setup_keys.sh`](#ssh_setup_keyssh)), named by host, `host:port`, `user@host` or
`user@host:port`, or any login in quotes; the list is optional when machines are named. They are
read 8 at a time, and the logins must not ask for a password. It only reads. The log has the key
of the DNS name in it, so the machine counts by itself
([`lib/ddns_history_server.sh`](lib/ddns_history_server.sh)) and sends only the results. The exit
code is 1 when a machine cannot be reached or has no such log, and for a wrong option or name.

## git_actions_all.sh

```bash
git_actions_all.sh [owner ...] [--problems]
```

Asks GitHub for the repositories of each `owner`, a user or an organization
(default `sedzinfo`; archived ones are left out), and, 8 repositories at a time,
for their runs. It shows the latest run of
each of their workflows, one line each, with its result, branch, date and link:

- **failure**, **cancelled**, **timed_out**, ...: first, these are the problems
- **in_progress**, **queued**: still running
- **success** (or skipped): last

At the end it says how many repositories have no Actions at all, and lists those
whose runs it could not read, with the reason, and those with a problem. The exit
code is 1 if any repository is in one of these two lists, so it can run from cron.
`--problems` leaves out the lines that passed. Only the latest run of a workflow
counts: a failure that a later run fixed is not shown.

```bash
git_actions_all.sh sedzinfo myorg         # your repositories and an organization's
git_actions_all.sh --problems             # only what failed or is still running
```

Without a token only public repositories are listed, and GitHub allows 60
requests an hour, one per repository. With the GitHub CLI logged in
(`gh auth login`) its token is used by itself; otherwise pass one for that run
(classic, `repo` scope, from <https://github.com/settings/tokens>; for the
private repositories of an organization, the token of a member):

```bash
GITHUB_TOKEN=ghp_... git_actions_all.sh sedzinfo myorg
```

It never changes anything. Needs `curl` and `jq`.

## git_branches_all.sh

```bash
git_branches_all.sh                         # every repository in ~/GitHub
git_branches_all.sh rwf pwf                 # only these
git_branches_all.sh /var/www/html           # a folder that is one repository
git_branches_all.sh --delete-merged         # deletes the merged branches, after asking
git_branches_all.sh --delete-merged --yes   # ... without asking
git_branches_all.sh --no-fetch              # without fetching, e.g. without internet
```

Lists the local branches of every repository, except the current one and the long-lived
ones (the default branch, `develop`, `main`, `master` and `staging`), with the date of their
last commit and their state:

- **merged**: all their commits are in origin's default branch, or in `origin/develop`,
  `origin/main`, `origin/master` or `origin/staging`; it says into which
- **upstream gone**: the branch was deleted on GitHub, often after a pull request was merged
- **on GitHub**: not merged, but all their commits are on origin
- **only here**: some commits are on no branch of origin; it says how many
- **in worktree**: checked out in another worktree, which git cannot delete

The ones that can go come first, the oldest first within each state. A repository with no
other branch is not shown. The remote branches are fetched first, 8 repositories at a time
as in `git_status_all.sh`, and the local copies of the branches deleted on GitHub are pruned
(`git fetch --prune`), so that *upstream gone* shows. A folder that is another worktree of a
repository in the same folder is left out, as its branches are the same.

```text
################################################################################
alpha  (main)
  branch         last commit  state          details
  hotfix-1       15/01/2026   merged         into origin/main
  feature/login  01/02/2026   merged         into origin/develop
  gone-merged    10/02/2026   merged         into origin/develop
  fix/ελληνικά   17/12/2026   merged         into origin/develop
  merged-same    17/12/2026   merged         into origin/develop
  tweak          20/02/2026   upstream gone  origin/tweak was deleted, 1 commit not on GitHub
  wip-report     01/03/2026   on GitHub
  local-only     06/03/2026   only here      2 commits not on GitHub
  in-tree        10/03/2026   in worktree    ~/GitHub/alpha-wt

################################################################################
Summary
9 branches in 1 repository of 1
5 merged, 1 upstream gone, 1 on GitHub, 1 only here, 1 in worktree
Add --delete-merged to delete the 5 merged branches
```

With `--delete-merged` it lists the merged branches, asks `[y/N]` and deletes only those:
their commits are safe on GitHub. Each is shown with the commit it was on, so that
`git branch name commit` brings it back. Without a terminal it deletes only with `--yes`. It
uses `git branch -D`, after checking itself, right before, that the branch is merged into the
origin branch (`git branch -d` refuses a branch that is merged into `origin/develop` but not
into the branch you are on). It never deletes anything on GitHub, the current branch, a branch
in a worktree, a branch with commits that are not on GitHub, or anything in a repository that
could not be fetched. It does not go with `--no-fetch`, as GitHub may have changed since the
last fetch. A branch with no commits of its own yet (the same commit as the target) counts as
merged. It ends with a table of how many branches were deleted, failed or were kept; without
`--delete-merged` it only reports, and has no table. The exit code is 1 if a branch could not
be deleted.

A branch merged on GitHub with *Squash and merge* or *Rebase and merge* does not show as
merged, as its commits are not in the target: it shows as *upstream gone* (when the branch was
deleted there) or *on GitHub*, and is never deleted.

## git_clone_all.sh

```bash
git_clone_all.sh [folder] [user]
```

Asks GitHub for the repositories owned by `user` (default `sedzinfo`) and runs
`git clone` (over SSH) for each one that is not in the folder yet. Folders that
already exist are skipped and never touched, so it is safe to run again; to
update them, use `git_pull_all.sh`. It only checks the folder name.

Without a token only public repositories are listed. To include private ones,
create a token (classic, `repo` scope) at <https://github.com/settings/tokens>
and pass it for that run only; do not write it in the script (private ones are
listed only when `user` is the token's owner):

```bash
GITHUB_TOKEN=ghp_... git_clone_all.sh
```

Needs `curl` and `jq`.

## git_emails_all.sh

```bash
git_emails_all.sh                 # every repository in ~/GitHub
git_emails_all.sh rwf pwf         # only these
git_emails_all.sh ~/work          # another folder
```

Finds the email addresses in your repositories, so that none of your own is in a public
repository by mistake. Nothing is changed. It looks in every file that git tracks:

- text files, line by line
- PDF files: the text of each page, the targets of links (`mailto:`), comments and metadata
  such as Author. A PDF is compressed, so a plain `grep` misses these; `mutool` reads them
  (offered with `sudo apt install mupdf-tools`)
- Office and OpenDocument files (docx, xlsx, pptx, odt, ods, odp), part by part (`unzip`)

Other binary files and Git LFS pointer files are skipped, and it says how many. An address
needs a domain with a dot and a top-level domain of letters, so `pi@192.168.2.17` and
`user@host` (ssh logins) are not addresses; `git@github.com` and names such as `logo@2x.png`
are left out too. It does not find an address that Word splits into two parts inside a file
(after a change of format in the middle of it), one in a picture, such as a scanned page of a
PDF, or one in a text file in UTF-16, which counts as binary.
Only repositories whose origin is on your own GitHub account are looked
at; the others, such as an organization's, are listed as skipped.

Your addresses are not in the script (the repository is public). They are in a private file
outside any repository, `~/.config/shell_scripts/emails.txt` (the same path under your home
folder on Windows), one entry on a line, `#` starts a comment:

```text
ok anna@example.com       the one address that may appear in a repository
anna@example.org          any other address of yours: it must not appear
skip some_repository      a repository that is not looked at
owner anna                the GitHub account (default sedzinfo)
```

With the file, an address of the second kind in a tracked file is a problem: the script
prints where (the file and line, the page of a PDF, the part of an Office file) and exits
with 1. Every other address (other people's, noreply addresses) is listed apart, for
information. Without the file every address found is listed, grouped by address, with where
it was found, and nothing is a problem. A PDF or Office file that cannot be read, or that was
not searched because `mutool` or `unzip` is missing, also makes the exit code 1, and then the
line that all is well is not printed.

For each repository it also shows the addresses of the authors and committers of
`git log --all`, with counts, and the `user.email` that new commits get. These are for
information and never problems: changing the history is a separate decision.

```text
################################################################################
alpha
  Must not appear:
    Where                           Address
    README.md:2                     anna.old@example.org
    données café.txt:2              anna.old@example.org
    b.pdf, metadata Author          anna.old@example.org
    b.pdf, page 2                   anna.old@example.org
    b.pdf, XMP metadata             anna.old@example.org
    letter.docx, word/document.xml  anna.old@example.org
  Other addresses in files:
    Places  Address                         Where
         2  nikos@example.net               README.md:3; b.pdf, page 2, link
         1  123+x@users.noreply.github.com  README.md:4
         1  anna.test@example.org           a.pdf, page 1
         1  link@example.com                a.pdf, page 1, link
  Commit addresses (git log --all):
    Authored  Committed  Address
           1          2  anna@example.com      (your allowed address)
           1          0  anna.old@example.org  (on your list: must not appear)
  user.email for new commits: anna@example.com
  Not searched: 1 binary file, 1 Git LFS pointer file

...

################################################################################
Summary
Looked at 3 repositories of ~/GitHub
Skipped 1 repository, as only the GitHub account anna is looked at:
  orgrepo  (origin is someorg's)
Not searched: 1 binary file, 1 Git LFS pointer file
Addresses that must not appear: 8 places in alpha, beta
```

## git_large_files_all.sh

```bash
git_large_files_all.sh                  # every repository in ~/GitHub
git_large_files_all.sh rwf worldbank    # only these
git_large_files_all.sh --size 20M       # also smaller files (default 50M)
git_large_files_all.sh --history        # also the largest files ever committed
```

GitHub warns about a file over 50 MB and refuses a push with a file over
100 MB, even one that a later commit deletes again. For each repository this
lists, largest first:

- files over 100 MB in commits not pushed yet: the push would fail
- files over the size without Git LFS, committed or not yet (`git add` would add them)
- files that `.gitattributes` puts in LFS but that were committed without it
  (usually before `git lfs install`)
- LFS files whose content was never downloaded (`git lfs pull` fetches them)

```text
rscripts_repo  (main)
     54.0 MB  scoring/tirt_scoring/models/model_scores_parallel_response_patterns.csv in git, not in LFS: GitHub warns
    git lfs migrate import --no-rewrite FILE moves a committed file to LFS in a new commit (older commits keep it)
```

Under each repository it says which command fixes what it found. `--history`
also shows what makes `.git` big: the files ever committed, each with its
versions added up, which stay in `.git` after they are deleted (taking them out
means rewriting the history with `git filter-repo`), and the local copies of
old LFS versions, which `git lfs prune` deletes (GitHub keeps them):

```text
golemworldbank  (main)
  .git is 6.0 GB: 252.0 MB of commits, 5.8 GB of LFS copies
  largest files ever committed:
    282.9 MB  worldbankmodular_0.0.1.tar.gz  (4 versions)
    taking them out of .git means rewriting the history (git filter-repo), which changes every commit since
    git lfs prune would free 5.5 GB: the local copies of 142 old LFS versions (GitHub keeps them)
```

Nothing is changed; the exit code is 1 if GitHub would refuse a push.
[`git_lfs_prune_all.sh`](#git_lfs_prune_allsh) frees the space of the LFS copies.

## git_lfs_prune_all.sh

```bash
git_lfs_prune_all.sh                  # every repository in ~/GitHub
git_lfs_prune_all.sh rwf worldbank    # only these
git_lfs_prune_all.sh --dry-run        # only shows what would be freed
git_lfs_prune_all.sh --yes            # prunes without asking
```

Git LFS keeps in `.git/lfs` a copy of every version of an LFS file it ever
downloaded, so a file that changed often can take more space there than all the
commits. Only old commits need the old versions: GitHub keeps every one, and
`git lfs` downloads one again when a checkout needs it. This shows how much
`git lfs prune` would free in each repository, and deletes nothing until you
answer yes:

```text
  rscripts_repo               652 MB of    940 MB  (267 old versions)
  rwf                         126 MB of    138 MB  (1434 old versions)
  nothing to free in 21 other repositories

Total: 778 MB
Delete them? Git asks origin first that it has them [y/N]:
```

It keeps what `git lfs prune` keeps: the files of the current checkout, the
stashes, the other worktrees, the branches with a commit in the last 10 days,
and the commits not pushed yet. Before deleting, git asks origin whether it has
the versions that commits still use (`--verify-remote`); if one is missing there,
nothing of that repository is deleted. Versions that only the reflog still knows
(from before a `git commit --amend` or a rebase) are deleted too. A repository
without an `origin` keeps everything, and one with its own LFS storage
(`lfs.storage`), which others may share, is skipped. The exit code is 1 if a
repository could not be pruned.

## git_pull_all.sh

```bash
git_pull_all.sh [folder]
```

Fetches every repository and moves it forward to match GitHub (`git merge --ff-only`,
as `git pull --ff-only` does), so a repository is never merged or rebased. The
fetching comes first, 8 repositories at a time, as in `git_status_all.sh`.

When that fails (local commits that are not on GitHub, or uncommitted changes
that clash with the incoming ones), it lists what would be lost and asks:

```
git reset --hard origin/main? This DELETES the above [y/N]:
```

- **y / yes**: the repository becomes exactly the GitHub version; the listed
  local commits and changes are lost. Files git does not track are kept, except
  those that the GitHub version also has, which it lists separately and replaces
- anything else, or Enter: the repository is left as it is

Repositories on a detached HEAD or without an upstream branch are skipped, and a
reset is never offered when GitHub could not be reached. At the end it lists what
was pulled and what was not; the exit code is 1 if anything was not pulled.

## git_push_prepared_all.sh

```bash
git_push_prepared_all.sh                    # every repository in ~/GitHub
git_push_prepared_all.sh golemcrypto rwf    # only these repositories
git_push_prepared_all.sh --dry-run          # only shows what it would do
git_push_prepared_all.sh --strict           # notes also stop a push
git_push_prepared_all.sh --yes              # pushes without asking first
git_push_prepared_all.sh --as-is            # pushes without preparing or checking anything
```

Pushes the commits that are not on GitHub yet, as `git push` in each repository would, but
first makes the R packages those commits change ready, as `r_prepare_all.sh` would, and
checks them. For each such package it:

1. updates the help pages and NAMESPACE (`r_document_all.sh`), when the package uses roxygen
2. builds the pkgdown website (`r_pkgdown_all.sh`, which first deletes the stale caches of its
   articles), when the repository keeps it; a website that GitHub Actions builds (its folder
   ignored by git, as in rsnp and rghcard) is left to them
3. updates the `manifest.json` of a Shiny app that has one (`r_manifest_update_all.sh`), after
   the website, as it lists the app's files with their checksums

Then it commits what these changed, those files only, as `Update the help pages, the pkgdown
website and manifest.json` (naming only what changed), runs `R CMD check`
(`r_cmd_check_all.sh`) on a clean copy of that commit, and pushes the repository only when its
packages pass: no errors or warnings, and with `--strict` no notes either. The PDF manual and
the tarball are not made here: git does not keep them, and the build-tarball workflow makes
them on GitHub after the push.

It fetches every repository first (8 at a time, as in `git_status_all.sh`), then lists the
repositories with commits to push and asks before it changes anything (`--yes` does not ask,
and without a terminal to ask in, it does nothing unless given `--yes`):

```text
################################################################################
Repositories
Looking for commits not on GitHub yet in /home/dimitrios/GitHub

Not pushed: their help pages, website or manifest would be made from uncommitted files
(commit or stash them, then run it again):
  dirtypkg                         R/add.R scratch.txt

Commits to push, once the R packages they change are prepared and pass the check:
  repository                       branch       commits
  appok                            main               1
  warnpkg                          main               1
Prepare and check them, and push the ones that pass? [y/N]: y

################################################################################
appok  (main, 1 commit to push)
  eeebfd9 Add compute_double()
  preparing appok: help pages, website, manifest
  help pages: updated 2 files: man/compute_double.Rd NAMESPACE
  website: built, 8 changed files
  manifest: updated
  committed 11 files as 05ec892: Update the help pages, the pkgdown website and manifest.json
  checking appok on a clean copy of the last commit
  appok 0.0.1  (appok)
    OK
  pushed (committed 11 files; checked: appok OK)

################################################################################
warnpkg  (main, 1 commit to push)
  95aca7b Swap the order
  preparing warnpkg: help pages
  help pages: updated 1 file: NAMESPACE
  committed 1 file as bdcbbeb: Update the help pages
  checking warnpkg on a clean copy of the last commit
  warnpkg 0.0.1  (warnpkg)
    1 WARNING
      WARNING: for code/documentation mismatches
          Codoc mismatches from Rd file 'g.Rd':
          g
            Code: function(x, y)
            Docs: function(x)
      log: /home/dimitrios/.cache/git_push_prepared_all/cache/r_cmd_check_all/warnpkg/warnpkg.Rcheck/00check.log
  not pushed: warnpkg 1 WARNING (what preparing changed stays committed here)
```

Preparing writes into the repository's folder, from the files there, so a package with
uncommitted changes is not prepared, and its repository is not pushed: these are listed before
the question, with their files (as dirtypkg above); commit or stash them, then run it again.
Only what preparing makes anew (`man/`, `NAMESPACE`, the website, `manifest.json`) may be
uncommitted, and files of the repository outside its packages (as `working/` next to
`rwf/rwf/`) do not count. The commit has only the files that preparing writes (those, and
`DESCRIPTION`, where roxygen notes its version): other changes, staged or not, stay as they are
and are not pushed (the uncommitted column of the list, shown when there are any).

Only the commits that were listed, and the one made here, are checked and pushed, to the
branch's upstream. A repository that got other commits or was switched to another branch while
the question waited, or while it was prepared (a commit in RStudio, say), is not pushed: run it
again. Commits made while the check runs wait for the next run. The check runs on a clean copy
of the commit (a git worktree in `~/.cache/git_push_prepared_all`), exactly what is pushed, so
uncommitted or untracked files neither help nor spoil it.

When a step fails, its messages are shown, nothing is committed and the repository is not
pushed; the files the step changed are left as they are. When the check fails, the commit that
preparing made stays here, not pushed, so the next run has nothing new to commit and checks
again. A repository whose commits change no R package, or only its website, is pushed without
preparing, and one whose commits (with what preparing added) change nothing that goes into the
built package, such as files that `.Rbuildignore` leaves out, is pushed without a check.

A repository that is behind GitHub is not pushed (pull first, with `git_pull_all.sh`), and one
on a detached HEAD or without an upstream branch is skipped. A name that matches no repository
stops it before anything is fetched. With `--dry-run` it fetches, lists and says what it would
prepare in each repository, but changes and pushes nothing. At the end, a summary table
(repository, branch, commits, time, result) of what happened to each repository, where time is
how long its preparing, check and push took. The logs of the steps, the checks and the pushes
are in `~/.cache/git_push_prepared_all`. The exit code is 1 if any repository with commits to
push was not pushed. Needs R, and the scripts it runs in the `r` folder next to `git`.

With `--as-is` it pushes the commits as they are, as `git push` in each repository would:
nothing is prepared, committed or checked, and a repository whose packages have uncommitted
changes is pushed too. It lists the repositories with their commits, and asks:

```text
Commits to push:
  repository                       branch       commits uncommitted
  golemcrypto                      main               1
    a8834f3 Update TODO.md
  sedzinfo                         main               1           2
    20d3ec1 Fix typo in function naming guidance
Push them? [y/N]:
```

Uncommitted changes (the uncommitted column, shown when there are any) stay here. Only the
commit that was listed is pushed, so commits made while it runs wait for the next run. For a
push that fails, the summary shows git's reason (such as a rule on GitHub that rejects it).

## git_status_all.sh

```bash
git_status_all.sh [folder] [--no-fetch]
```

Shows, under a grey line of column titles, for each repository: its branch, how many
files are uncommitted (empty when everything is committed), one or more of the notes
below, and last the date and the time of the newest uncommitted change:

- **clean** (green): everything is committed and on GitHub
- **uncommitted** (red), after their number: changed or new files not yet committed
- **N to push** (red): commits that are not on GitHub yet
- **N to pull** (yellow): commits on GitHub that are not here yet
- **N other branches not on GitHub** (red): local branches with commits that are on no
  branch of GitHub
- **N stashed** (red): changes put aside with `git stash`
- **no upstream branch** / **detached HEAD** / **not fetched** (yellow); not fetched:
  GitHub could not be reached, so the counts may be out of date

It fetches from GitHub first so the counts are current; `--no-fetch` skips that
(faster, or when offline). It fetches 8 repositories at a time, asking nothing; one
that needs a password, a passphrase or a new host key is then fetched again on its
own, where it can be typed. It never changes any files. Handy before leaving
work, to see what was forgotten.

## history_dedup.sh

```bash
history_dedup.sh                  # removes the duplicates from ~/.bash_history, after asking
history_dedup.sh --dry-run        # only shows how many there are
history_dedup.sh --yes            # without asking
history_dedup.sh ~/old_history    # another history file
history -a; history_dedup.sh; history -c; history -r   # this terminal's commands too
```

Removes the duplicate commands from the bash history, `~/.bash_history` (or the file in
`$HISTFILE`, when that is exported). `HISTCONTROL=ignoredups` (part of `ignoreboth`) only
drops a command typed twice in a row, and with `shopt -s histappend` each terminal adds its
commands to the file when it closes, so the same `ssh` and `git` commands pile up and
`history | grep ssh` lists them over and over. Of each command it keeps the last copy, the one
that Ctrl+R and the up arrow find first, and the other commands stay in their order. Commands
are compared exactly as typed: `ssh pi` and `ssh pi ` (with a space at the end) are two
commands. It shows the counts and asks before it changes anything (`--dry-run` stops there):

```text
################################################################################
Bash history
History:        /home/dimitrios/.bash_history
Entries before: 1873
Entries after:  1461
Duplicates:     412
Remove the duplicates? [y/N]: y

################################################################################
Summary
Backup:         /home/dimitrios/.bash_history.2026-11-28_203015.bak
Done: the duplicates are removed
Open terminals keep the old list in memory (closing them adds only their new commands).
To load the clean list into one, run in it:  history -a; history -c; history -r
```

The file is first copied next to itself, with the date and time in its name. Each run leaves
such a copy, with everything the history held (a password typed on a command line too), so
delete the old ones once you no longer need them. The cleaned history goes into a new file
next to it, which then takes its place (`mv`), so that it is never half written, and it keeps
the permissions of the old one (600). If a terminal closes and adds its commands while the
question waits, nothing is changed: run it again. A history file that is a link (into a
folder of dotfiles, say) stays a link, and the file it points to is cleaned.

The timestamps that bash writes when `HISTTIMEFORMAT` is set (a line such as `#1700000000`
before each command) stay with their commands: the copy that is kept keeps its own. A last
line without a newline gets one, as bash would add the next command to the end of it. With
both `shopt -s lithist` and `HISTTIMEFORMAT`, bash keeps a command of several lines as one
entry, but this script compares its lines one by one, so a line of it that comes again later
(such as `done`) is removed from it.

A script cannot change the list of commands that a terminal keeps in memory: each terminal
reads the file when it opens, and adds only its new commands when it closes. So the terminals
that are open still show the old list, and what was typed in them is not cleaned yet. In the
terminal you are in, `history -a; history_dedup.sh; history -c; history -r` does all of it:
`history -a` saves its commands to the file first, and `history -c; history -r` loads the
clean list. In another open terminal, `history -a; history -c; history -r` loads the clean
list there; without `history -a`, `history -c` would drop the commands typed there before
they reach the file. The exit code is 1 if the file could not be cleaned.

## hw_disks.sh

```bash
hw_disks.sh                   # every drive
hw_disks.sh sda nvme0n1       # only these (the names lsblk shows)
hw_disks.sh --strict          # warning signs and unread drives are an error too
sudo hw_disks.sh              # with smartctl, as root, for everything
```

The health of every drive of this machine, one row per drive, read with SMART: the kind (NVMe,
SSD, HDD, USB, SD card), the size and model, the overall SMART result, the temperature and the
hours on; the wear (the share of the rated writes used, and the spare blocks left), the
reallocated, pending and uncorrectable sectors, the media errors of an NVMe drive or the
interface (CRC) errors of a SATA drive, and the result of the last self-test. No serial numbers
are shown. Problems are red or yellow in the tables, and the part **Problems** says in a line
what each one means and what to do. It only reports, and changes nothing on a drive: the exit
code is 1 when a drive fails, so that cron notices. Warning signs, and drives that could not be
read, leave it 0 unless `--strict` is given. A drive is asked for 60 seconds at most: a drive
that does not answer in time shows `unread`.

```text
################################################################################
Drives
drive      kind        size  SMART     temp C   hours  model
nvme0n1    NVMe      476.9G  PASSED        38   10143  INTEL SSDPEKNU512GZ
sda        SSD       931.5G  PASSED        36   18000  Samsung SSD 870 EVO 1TB
sdb        HDD         1.8T  PASSED        52   41200  ST2000DM008-2FR102
mmcblk0    SD card    29.7G  no SMART       -       -  -
################################################################################
Wear and errors
drive      used %  spare %  realloc  pending   uncorr  errors  last self-test
nvme0n1         6      100        -        -        -       0  passed
sda             4      100        0        0        0       0  passed
sdb             -        -       24        8        2       5  failed
mmcblk0         -        -        -        -        -       -  -
################################################################################
Problems
sdb        Sectors waiting to be moved: 8. Their data cannot be read now. Back it up and replace the drive.
sdb        Sectors that cannot be read or corrected: 2. Back it up and replace the drive.
sdb        The last self-test failed. Back up its data and replace the drive.
sdb        It is at 52 C, hotter than it should be. Check the airflow and the fans.
sdb        Sectors moved to spare ones: 24. Watch it: when the number grows, replace the drive.
sdb        Interface errors: 5, on the cable and not on the surface. Check the cable and the port.
################################################################################
Summary
  4 drives, 2 healthy, 0 with a warning, 1 failing, 1 without SMART
  mmcblk0: an SD card has no SMART, so its health cannot be read.
  Read with smartctl (sudo)
```

Where the data comes from:

- **smartctl** (`smartmontools`, with `jq` to read its `--json` answer) needs root. The script
  uses it when it runs as root, or when `sudo` asks no password (`sudo -n`: a password typed a
  moment ago, or none set). It does not run itself again with sudo: type `sudo hw_disks.sh`.
  When it is not root and some drive shows `unread`, the Summary has one line that says so.
- **Without root** it asks **udisks** (`udisksctl`, `busctl`), which GNOME Disks uses too and
  which answers without a password: the SMART result, temperature, hours, wear, spare blocks,
  media errors and, on SATA drives, the sector counts the drive lists. It gives no USB drives
  (they show `unread` in yellow) and only a rough result of the last self-test. The Summary
  says which source was used.
- A USB drive for which smartctl gives no SMART is asked again with `-d sat`, as most USB
  bridges need. A drive that still gives none shows `no SMART`.
- An SD card or eMMC chip (`mmcblk`) has no SMART: it is listed, with a line that says so.
- Wear of a SATA SSD is `100 - value` of the attribute smartctl names for it (231, 233, 202, 177
  or 169, such as `Wear_Leveling_Count`, `SSD_Life_Left`, `Media_Wearout_Indicator`); a drive
  whose attribute smartctl does not name (a KIOXIA, for one) shows `-`.

**Red** (the drive is failing): SMART result FAILED; an NVMe critical warning; wear of 90% or
more; spare blocks at or below the drive's own limit; 100 or more reallocated sectors; any
pending or uncorrectable sector; any NVMe media error; a failed last self-test; 60 C or more on
a hard disk, 80 C or more on an SSD. **Yellow** (a warning sign): wear of 80% or more; spare
blocks below 80%; 1 to 99 reallocated sectors; any interface (CRC) error of a SATA drive; 50 C
or more on a hard disk, 70 C or more on an SSD; a drive that could not be read. A drive without
SMART (an SD card) is no problem.

Options: the names of the drives (`sda`, `nvme0n1`, `/dev/sdb`; a name given twice counts once);
`--strict`; `-h`/`--help`. Exit code: 0 unless a drive fails (red); with `--strict` 1 also when
a drive shows a warning sign (yellow) or could not be read; 1 too when no drive is found, a name
is not a drive or an option is wrong.

## hw_traffic.sh

```bash
hw_traffic.sh                # one or two columns, as the terminal fits; Ctrl+C to quit
hw_traffic.sh --columns 2    # always two columns (1: always one)
```

Live graphs of how fast every network adapter sends and receives, drawn by
`speedometer`: every adapter in `/sys/class/net`, so also the loopback `lo` and the
virtual ones of Docker. With many adapters, or in a short terminal, one column leaves
each graph only a few lines: when it would leave fewer than 8, the script uses two, with
what the adapters send on the left and what they receive on the right, a row for each
adapter. When `speedometer` is missing, it offers to install it
(`sudo apt install speedometer`), as the other scripts do with the programs they need.

## hw_watch.sh

```bash
hw_watch.sh     # Ctrl+C to quit
```

Every 5 seconds (updating in place, without flashing) shows the available and the total RAM (MB), the CPU speed, the Intel graphics
(speed and how busy they are), the NVIDIA GPU temperature (only
on machines with an NVIDIA card), all temperatures and the fan speeds. When less
than 3000 MB of RAM is available it plays a tone of 1,000 Hz for a second with `speaker-test`
(as `hw_watch.ps1` does on Windows).
Temperatures and fans come from `lm-sensors` (`sudo apt install lm-sensors`).

It fits the screen to the terminal, also a small tmux pane:

- the cores of the CPU, which share the limits of its package line, are packed into a
  grid of core:degrees (`0:37 4:39 ...`), as wide as the terminal, instead of a line each;
- the limits of a reading take one line, also when `sensors` gives them two;
- each temperature is named by its chip (`CPU`, `NVMe 1`, `NVMe 2`, `Wi-Fi`, `ACPI`, ...)
  instead of the names `sensors` gives, which repeat (`temp1`, `Composite`); a chip of a
  kind the script does not know keeps those names;
- the temperatures are in color, by how far they are below the high limit of their chip
  (the `high` that `sensors` gives, or 80°C): for a CPU whose limit is 80°C, blue below
  40°C, light blue in the 40s, no color in the 50s, orange in the 60s, dark orange in the
  70s and bold red from 80°C (in a terminal of 8 colors: blue, cyan, yellow, red, bold red);
- a line wider than the terminal is cut, and when the screen is taller than the terminal
  it shows what fits and how many lines are left out, so that the top never scrolls away.

On a Raspberry Pi it shows what a Pi has instead, in the same layout, and so it does on
other boards whose device tree names them (in `/proc/device-tree/model`), such as the ASUS
Tinker Board:

- available RAM (it beeps below 10% of the RAM, as a Pi has 1 to 16 GB; the
  terminal bell too, since a Pi often has no speakers)
- CPU speed, cores and model; GPU (VideoCore) speed and memory
- the chip temperature (it slows down at 80°C, and more at 85°C), on a Pi 4 or 5 the
  power chip too, the core voltage
- the temperatures of the other chips the kernel reads, named as on a PC: on a Pi 5 the
  NVMe drive (`NVMe`, with its limits, and `NVMe Sensor 1` and `2`) and the RP1 chip (`RP1`)
- **Power**: OK, or what is wrong now (under-voltage, speed capped, throttled,
  temperature limit) and what has happened since the Pi started. Under-voltage
  means a weak power supply or cable, the most common cause of a slow Pi.
- the fan speed (the official Pi 5 fan, or any fan the kernel knows)

The Pi lines need `vcgencmd` (on Raspberry Pi OS; the user must be in the
`video` group). Without it the script still shows RAM, CPU, temperatures and fans. A board
needs no `lm-sensors`. On a board that is not a Pi the temperatures of the chip come with
the limits the kernel keeps for it (its trip points) instead of those of a Pi: on the Tinker
Board, "slows down at 70°C and 80°C, shuts down at 115°C".

## lan_devices.sh

```bash
lan_devices.sh                       # one scan of the network of the default route
lan_devices.sh 192.168.2.0/24        # this network instead (or several, or a range a-b)
lan_devices.sh --interface wlan0     # the network of this adapter
lan_devices.sh --watch               # a scan every 30 seconds; Ctrl+C to stop
lan_devices.sh --watch 60            # a scan every 60 seconds
lan_devices.sh --watch --log FILE    # also add the lines of what came and went to FILE
lan_devices.sh --file scan.txt       # show what arp-scan wrote to a file (no scan, no sudo)
```

The devices on the local network, found by `arp-scan`: a line for each IP and MAC,
sorted by IP, with the maker of the network card and a name from DNS or else Avahi
(`name.local`), looked up all at once and for at most three seconds (a DNS answer that
is only the IP again, as some routers give, is no name); this machine is in the list
too. An IP that answers from several MACs gets a line for each, the IP only on
the first: mostly a machine on cable and Wi-Fi at the same time. With `--watch` the table
is drawn again after each scan, with `new` by what came after the first scan and `gone`
by what went, and under it a line with the time for each; a device is gone only after
two scans without it, since arp-scan misses a reply now and then. A name still missing
is asked for again at each of the next five scans, as an answer can get lost (mostly
over Wi-Fi); a device that goes and comes back is asked afresh. It runs itself with
sudo (it asks for the password), as arp-scan needs root, and offers to install
`arp-scan` and `avahi-utils` when they are missing.

## lan_watch.py

```bash
lan_watch.py                            # watch in this window; Ctrl+C to stop
lan_watch.py --autostart                # watch in the background, now and after every login
lan_watch.py --no-autostart             # stop that
lan_watch.py --every 30                 # look every 30 seconds instead of 60
lan_watch.py --network 192.168.2.0/24   # this network instead of the one it finds itself
```

On Windows, in PowerShell:

```powershell
python "$HOME\Documents\GitHub\shell_scripts\monitor\lan_watch.py" --autostart
```

Warns when a new device joins the local network. It is one Python script for Linux and Windows,
and needs only Python 3.8 or later: no packages, no sudo and no administrator.

The first time it trusts every device that is on the network: it looks for them for a minute,
shows them and writes them to a list. From then on it looks every minute. When a device that is
not in the list is there, a warning stays on the screen, with its name, maker, IP address and
MAC address, until you answer it:

- *OK* (on Linux *Trust it*) adds the device to the list.
- *Cancel* (on Linux *Do not trust it*) does not, and you are warned again when the device comes
  back after 10 minutes or more.

The list is `trusted.txt`, a text file with a line for each device. Add the MAC address of a
device, and you are not warned about it any more; take a line out, and you are warned about that
device; delete the file, and it trusts what is on the network then. The warnings are also in
`log.txt`. Both are in `~/.config/lan_watch`, or `%LOCALAPPDATA%\lan_watch` on Windows.

On Linux the warning is a window of `zenity`, or a notification (`notify-send`) without it. Where
there is no desktop, as on a server, it is only in the log.

A device of yours can look new:

- It was off or away the first time. Trust it once.
- A phone uses a private MAC address, which it can change.
- A computer on cable and Wi-Fi has two network cards, and the second one can show up later. The
  warning says so when a device of the list had the same IP address.

It sees only the network that the computer is on, not a guest Wi-Fi, for example, and only while
the computer is on. A device is known by its MAC address, which can be copied: it tells you about
new devices, but does not keep them out.

## machine_leave.sh

```bash
setup/machine_leave.sh --check            # only the report, nothing is removed
setup/machine_leave.sh [folder] [user]    # default ~/GitHub and sedzinfo
```

For the day you hand back a computer. First it shows, for each of your
repositories (the ones whose origin is github.com/`user`), whether it is
**completely on GitHub**: nothing uncommitted, nothing to push on any branch,
tag or detached HEAD, nothing stashed. It fetches all of them at once first.
Files that git ignores are listed (up to 10, then how many more), since they go
with the folder. Only what R, Python and the builds make again is left out of
the list and does not keep a repository: `.Rproj.user`, `.Rhistory`, `renv/library`,
`node_modules`, `__pycache__`, `_site`, `_freeze`, `*.Rcheck` and the like, and a
`report_files/` or `report_cache/` folder only next to its `report.Rmd` or `.qmd`.
A saved workspace (`.RData`) counts as your data. A repository folder that is a
link to one elsewhere is left alone.

Then, one step at a time and only after a `y`:

1. Deletes the repositories that are completely on GitHub. The others are kept,
   and so are other people's repositories (your employer's) and ones without a remote.
2. Deletes the SSH keys of this computer that are on your GitHub account
   (GitHub lists them at `github.com/USER.keys`). Other keys, such as the ones
   for work servers, are left alone.
3. Makes git forget the GitHub passwords and tokens it saved, and logs the
   GitHub CLI out.
4. Deletes lines with tokens or keys (`GITHUB_PAT`, `COINMARKETCAP_APIKEY`, ...)
   from `~/.Renviron`, `~/.bashrc` and similar files and from the shell and R
   history, after showing them with the values hidden.
5. Removes the shinyapps.io / Posit Connect logins that `rsconnect` saved.

At the end it lists what only you can do on the websites: delete the key from
your GitHub account (it shows the fingerprint), sign out the other sessions,
revoke tokens, and the token of shinyapps.io. Run it before deleting the key on
GitHub, as it needs GitHub to check the repositories. Running `--check` a few
days before shows what still needs a commit or a push; the exit code is 1
while any repository is not completely on GitHub, including one without a remote,
or when one could not be deleted completely.

## machine_new.sh

```bash
setup/machine_new.sh          # asks before each step
setup/machine_new.sh --yes    # every step, without asking
setup/machine_new.sh --list   # only shows the steps and what they install
```

Sets up a new computer with the latest Linux Mint (22 and later; Ubuntu 24.04
and later too) with the programs used on the old one, from apt repositories
and from the .deb files of their makers, never from Flatpak (on Ubuntu itself,
not Mint, apt installs Firefox and Thunderbird as snaps). One step at a
time, it shows what the step installs and asks before installing it; a step
that fails does not stop the others, and at the end it lists what was
installed, skipped and failed. Apps from their makers are always their newest
version.

- **System updates** (`apt full-upgrade`)
- **NVIDIA driver**, only on a computer with an NVIDIA card: the driver Mint's
  Driver Manager recommends, `nvidia-settings`, and fan control in it
  (Coolbits 4, written to `/etc/X11/xorg.conf`). On a computer that also has
  another GPU it asks about fan control again, as that `xorg.conf` leaves the
  screen of a laptop with PRIME blank; `--yes` leaves it out there
- **Tools**: htop, tmux, git, Git LFS, gh, git-cola, meld, rclone, ffmpeg,
  ImageMagick, the SSH server, ...
- **System and hardware tools**: lm-sensors, fio, smartmontools, nvme-cli,
  cpu-x, ... (what `hw_watch.sh` and `speed_disk.sh` need)
- **Programming**: compilers, Java, Lisp, Node.js, Rust, PostgreSQL, the MySQL
  client, Python (pip, venv, pipx) and the libraries programs compile against
- **Python 3.12 with pyenv**, in `~/.pyenv` (for virtual environments such as
  pwf's); `~/.bashrc` is not changed, so the system Python stays the default
- **R** from CRAN (the newest R, not the older one of Ubuntu), the libraries
  that the R packages of your repositories need, and shiny, rmarkdown, rJava,
  SparseM and rgl for all users
- **RStudio**; **Shiny Server** and **RStudio Server**
  (<http://localhost:3838>, <http://localhost:8787>);
  [`shiny_server_install.sh`](#shiny_server_installsh) installs Shiny Server alone, also on a
  Raspberry Pi
- **LaTeX** (TeX Live with Greek, TeXmaker); **Docker**
- **Apps**: calibre, VLC, GIMP, Inkscape, Audacity, LyX, pdfarranger,
  VirtualBox with its Extension Pack (free only for personal and educational
  use), the Microsoft fonts, ...; **Games**: Steam, Hedgewars, Neverball,
  Solitaire
- From their makers: **VS Code** with your extensions, **Sublime Text**,
  **Chrome**, **Edge**, **Slack**, **Discord**, **Zoom**, **Viber**,
  **Dropbox**, **Insync**, **Surfshark**, **TeamViewer**, **PowerShell**,
  **AWS CLI**, **Agent DVR**, **AfterShot Pro 3**
- **Network tools**: nmap, arp-scan, Wireshark (captures as your user),
  aircrack-ng, wifite, macchanger
- **Security checks**: ClamAV, rkhunter, chkrootkit, debsums (rkhunter and
  chkrootkit bring the postfix mail server for their reports, set to deliver
  on this computer only)

RealVNC Viewer (no download link a script can use) and Mplus (license) are left
to do by hand. Afterwards restart (for the NVIDIA driver), or log out and in
(for the `docker`, `vboxusers` and `wireshark` groups). Then `git_clone_all.sh`
downloads your repositories and `r_install_dependencies.sh` the R packages each one
needs; [`tmux_setup.sh`](#tmux_setupsh) gives tmux the settings and plugins kept in
`setup/tmux.conf`.

## path_add.sh

```bash
~/GitHub/shell_scripts/setup/path_add.sh
```

Adds the shell_scripts folder and its `git/`, `r/`, `monitor/` and `pdf/` folders to your PATH, so that
their scripts run by name from any folder: `git_status_all.sh` instead of
`~/GitHub/shell_scripts/git/git_status_all.sh`, and `hw_watch.sh` instead of `~/GitHub/shell_scripts/monitor/hw_watch.sh`. It adds one line to
`~/.bashrc`, which every new terminal reads (and to `~/.zshrc`, if there is one):

```bash
export PATH="$HOME/GitHub/shell_scripts:$HOME/GitHub/shell_scripts/git:$HOME/GitHub/shell_scripts/r:$HOME/GitHub/shell_scripts/monitor:$HOME/GitHub/shell_scripts/pdf:$PATH"
```

It adds the folder above `setup/`, wherever that is, and running it again changes nothing;
after an older run that added only some of these folders (before `git/` and `r/` existed, for
instance), it adds a line with the missing ones alone. A script cannot change the terminal it was started from: open a new one, or run
`source ~/.bashrc` in it. To undo it, delete the lines it added from `~/.bashrc`.

## pdf_comments.sh

```bash
pdf_comments.sh report.pdf               # the comments of one file
pdf_comments.sh a.pdf b.pdf              # several files, a banner for each
pdf_comments.sh --tsv *.pdf > notes.tsv  # one line for each comment, to open in a spreadsheet
```

Lists the comments (annotations) in PDF files as readable text, such as the sticky notes a
client adds when reviewing a report, which often hold requests that the ticket text lacks. For
each comment it shows the page, the kind (note, text box, highlight, underline, strike-out,
drawing, stamp, ... and any other kind by its PDF name), the author, the date and the text. For
a highlight, underline or strike-out it also shows the words it marks on the page, which is
often what the comment is about. A reply is indented under the comment it answers. Comments
come in the order of reading: by page, then from top to bottom. Popups (they only show another
comment), links and form fields are not comments, so they are not listed. The date is the one
written in the file, with no change for the time zone. Greek prints correctly, on Linux and in
Windows consoles. A file without comments says so. With `--tsv` it prints one line for each
comment instead, separated by tabs (file, page, kind, author, date, marked text, text, reply),
with the titles on the first line. A report with a highlight, and a note that has a reply:

```text
3 comments in 'report.pdf', 1 of them a reply:

Page 1, highlight, Ελένη Π., 2026-12-09 09:05
  Marked text: 12%
  Πρέπει να γίνει 14%

Page 1, note, Anna, 2026-12-11 08:00
  Add the chart of the second quarter

    Reply by Nikos, 2026-12-12 10:00
      Έγινε, στη σελίδα 2
```

It needs `mutool`, from MuPDF: on Linux it offers to install it (`sudo apt install
mupdf-tools`), and on Windows `pdf_comments.ps1` installs it with winget
(`ArtifexSoftware.mutool`). The exit code is 1 if a file is missing, is not a PDF or cannot be
read.

## pdf_compare.sh

```bash
pdf_compare.sh before.pdf after.pdf            # makes after_compare.pdf, next to after.pdf
pdf_compare.sh before.pdf after.pdf diff.pdf   # into diff.pdf (a folder gets NAME_compare.pdf)
pdf_compare.sh before after                    # two folders: into after/compare/
pdf_compare.sh before after out                # ... or into the folder out
pdf_compare.sh --changed-only before.pdf after.pdf   # only the pages that changed
pdf_compare.sh --text before.pdf after.pdf     # also prints the lines that changed
pdf_compare.sh --labels "ΠΡΙΝ,ΜΕΤΑ,ΑΛΛΑΓΗ" before.pdf after.pdf   # other words on the pages
pdf_compare.sh --yes before.pdf after.pdf      # replaces an existing output without asking
```

Puts two versions of a PDF side by side, page by page, so that a change can be seen at a
glance: each page of the output has the page of the first file on the left and that of the
second on the right, at the same scale, with a label above each side, the file names and the
page numbers. A page that changed has a red frame and the mark `Changed`. A change is looked
for in the text (`pdftotext`) and in the look (the pages are drawn small and compared), as many
changes of a report are only a color, the length of a bar or a legend. For each pair the
terminal says which pages changed, and how: text, look, or both.

The pages are lined up by their content, not by their numbers, so one inserted page does not
mark every page after it: a page that was added or removed has an empty box with `no page` on
the missing side, and a page that moved shows as `2>3` (its number before and after). The
labels are five words, in this order: Before, After, Changed, Page, no page (English unless
given; the first ones can be given alone). Two folders are paired by file name; the PDFs found
on one side only are listed, and the run ends with a `Summary` and the table of how many pairs
were made, failed or needed no output (`--changed-only` makes none for a file without
changes). An output file that is there already is listed and replaced only after a `y`;
without a terminal, only with `--yes`. Two folders, where page 2 of `sales.pdf` looks
different and `ετήσια έκθεση.pdf` (a Greek name, with a space) has a new page 3:

```text
################################################################################
sales.pdf
  Pages:         6 before, 6 after
  Compared:      6 pages, 1 changed
  Look:          2
  Output:        after/compare/sales_compare.pdf

################################################################################
staff.pdf
  Pages:         6 before, 6 after
  Compared:      6 pages, none changed
  Output:        after/compare/staff_compare.pdf

################################################################################
ετήσια έκθεση.pdf
  Pages:         6 before, 7 after
  Compared:      7 pages, 1 changed
  Added:         3
  Output:        after/compare/ετήσια έκθεση_compare.pdf

################################################################################
Summary
  With changes:     sales.pdf, ετήσια έκθεση.pdf
  Without changes:  staff.pdf
  Only in before:   old.pdf
  Only in after:    new.pdf

  pairs   succeeded   failed   nothing done
      3           3        0              0
```

With `--text`, each pair also prints the text that changed, after its other lines: for each
page whose text changed (not the pages that changed only in look), the lines removed (`-`)
and added (`+`), in reading order. The heading is the page of the second file, with its
number in the first file when the page moved. A page that was added or removed whole gets
one line saying so, not its text. A line is a line of the page as `pdftotext -layout` gives it,
so in a table, or a page with columns, a change in one cell shows the whole row. At most 20
lines are shown for a page, and the heading says
how many more there are. When the changed part of a page is very long (over a million pairs
of lines to match), its lines are shown all removed, then all added. The output PDF is the
same with or without `--text`. Two files, where the Greek text of page 3 changed and a page
was inserted as page 2:

```text
################################################################################
report_v1.pdf -> report_v2.pdf
  Pages:         4 before, 5 after
  Compared:      5 pages, 2 changed
  Text and look: 3>4
  Added:         2
  Output:        report_v2_compare.pdf

  Page 2: added
  Page 4 (before 3):
    - Η ανάπτυξη ήταν 12% το τρίτο τρίμηνο. Ένα άλλο πλάτος.
    + Η ανάπτυξη ήταν 14% το τρίτο τρίμηνο. Ένα άλλο πλάτος.
```

It needs `typst`, which draws the output, and `pdfinfo`, `pdftotext` and `pdftoppm` from
`poppler-utils`. On Linux it offers to install poppler with apt; typst is not an apt package
of Linux Mint 22, so it says where to get it (github.com/typst/typst/releases, or `cargo
install --locked typst-cli`). On Windows it installs both with winget (`Typst.Typst` and
`oschwartz10612.Poppler`). The exit code is 1 if a file could not be read or an output could
not be made; changes between the files are not an error.

## pdf_compress.sh

```bash
pdf_compress.sh report.pdf                     # makes report_compressed.pdf, next to report.pdf
pdf_compress.sh a.pdf b.pdf reports            # files and folders (the PDFs in them) together
pdf_compress.sh --quality screen report.pdf    # smaller still, for the screen only
pdf_compress.sh --folder small *.pdf           # the copies go into the folder small
pdf_compress.sh --yes report.pdf               # replaces an existing copy without asking
```

Makes PDF files smaller, so that they can be sent by e-mail, and shows the size before and
after for each file. The original is never touched: the smaller copy is written next to it as
`NAME_compressed.pdf`, or into the folder given with `--folder`. Ghostscript rewrites the file
with smaller images; text, fonts and drawings are not changed.

`--quality` is how much the images lose: `screen` (72 dpi, the smallest), `ebook` (150 dpi, the
default: good on a screen and in a print for the office), `printer` or `prepress` (300 dpi).
A higher level is not always bigger: try another one when a file does not shrink. A report
with large photos went from 10.3 MB to 85 KB with `ebook` and to 37 KB with `screen`; a report
of mostly vector graphics lost 50%; a book that is mostly text lost 2% (and grew by 10% with
`printer`). A lossless level (`mutool clean`) was tried and left out: it saved under 0.2% of
real reports, and made one file bigger.

Every copy is checked against the original: the same number of pages, the same words (so the text
can still be searched, in Greek too: the words are compared, not their order), the same number of
comments, links and form fields, and no more fonts left out of the file than before. A copy that
fails a check is not kept and counts as failed (with the reason). Ghostscript breaks the text of
some PDFs, such as letters drawn together ("ffi") or math signs in files made by LaTeX, and no
option of it prevents that: these fail the text check every time. A copy is also kept only when it
is at least 10% smaller than the original: otherwise the file counts as nothing done ("only 4%
smaller: not kept"). Two things Ghostscript does not keep, and the line `Lost:` says so: the tags
for screen readers of an accessible PDF, and the encryption of a PDF that opens without a password
but forbids copying, say (anything is allowed in the copy). With one file there is no banner and no
Summary; with several, each gets a banner and the Summary comes last. The PDFs of a folder are
those directly in it, without the `*_compressed.pdf` of an earlier run and without links (a link
and its file would give two copies). A copy that exists is listed and replaced only after a `y`;
without a terminal, only with `--yes`. Two files that would get the same copy (`--folder` with two
`x.pdf`) stop the run before anything is made.

One file prints only its own lines:

```text
  Size:          4.8 MB -> 1.1 MB (-77%)
  Checked:       12 pages, text, 3 comments, 25 links, same as before
  Output:        reports/sales_compressed.pdf
```

Several files:

```text
################################################################################
reports/sales.pdf
  Size:          4.8 MB -> 1.1 MB (-77%)
  Checked:       12 pages, text, 3 comments, 25 links, same as before
  Output:        reports/sales_compressed.pdf

################################################################################
reports/ετήσια έκθεση.pdf
  Size:          1.8 MB -> 2.0 MB (+10%)
  Output:        none (not smaller)

################################################################################
reports/memo.pdf
  Size:          312 KB -> 299 KB (-4%)
  Output:        none (only 4% smaller: not kept)

################################################################################
reports/scan.pdf
  Size:          3.1 MB -> 952 KB (-70%)
  Failed:        links: 25 before, 0 after
  Output:        none (a check failed)

################################################################################
Summary
  Sizes:   4.8 MB -> 1.1 MB (-77%)
  Failed:  reports/scan.pdf

  files   succeeded   failed   nothing done
      4           1        1              2
```

It needs `gs` (ghostscript), `mutool` (counts the comments and links) and `pdfinfo`,
`pdftotext` and `pdffonts` (poppler). On Linux it offers to install them with apt
(`ghostscript`, `mupdf-tools`, `poppler-utils`). On Windows it installs mutool and poppler with winget
(`ArtifexSoftware.mutool`, `oschwartz10612.Poppler`). Ghostscript has no winget package, so
it tells where to download it (ghostscript.com) and finds `gswin64c.exe` in
`C:\Program Files\gs`, as its installer does not put it on the PATH. The exit
code is 1 if a file could not be compressed; a file that does not get smaller is not an error.

## pdf_fonts.sh

```bash
pdf_fonts.sh report.pdf                # the fonts of one file
pdf_fonts.sh a.pdf folder              # several files and folders, a banner for each file
pdf_fonts.sh --tsv *.pdf > fonts.tsv   # one line for each font, to open in a spreadsheet
pdf_fonts.sh -- -odd.pdf               # -- ends the options: for a file name that starts with a dash
pdf_fonts.sh --strict *.pdf            # text that cannot be searched is an error too
```

Lists the fonts of PDF files and flags the two that cause trouble. For each font it shows the
name (without the `ABCDEF+` that marks a subset), whether it is embedded, whether its text can
be searched, whether it is a subset and its type. A font that is not embedded is not in the
file: the PDF looks different, or wrong, on a computer without that font, and print shops
refuse such files. Text that cannot be searched comes out as nonsense when it is copied or
searched, which matters for Greek: the font has no ToUnicode map, and its encoding does not
tell the letters either (a font in a plain Latin encoding, such as WinAnsi, is fine without
one). A subset holds only the letters the file uses: that is normal, and good. It takes files
and folders (the PDFs in a folder, not those in the folders inside it). Several files get a
banner each, and the Summary names the files with problems. From 3 files on it also lists the
fonts that only some of the files use: in a batch made from one template that can be a
fallback font, which typst takes for letters the main font lacks (information only). With `--tsv`
it prints one line for each font instead, separated by tabs (file, font, type, embedded, subset, searchable), with the
titles on the first line; a file without fonts (a scan) gets one line too, with `-` in the other
columns, and a file that cannot be read gets none. A folder with three reports, one of them sent
to print with its fonts left out:

```text
################################################################################
reports/offer.pdf
font          embedded   searchable   subset   type
Helvetica     no         yes          no       Type 1
Times-Roman   no         yes          no       Type 1

Not embedded: Helvetica, Times-Roman
  The PDF looks different, or wrong, on a computer without these fonts, and print shops refuse it.

################################################################################
reports/summary.pdf
font         embedded   searchable   subset   type
DejaVuSans   yes        yes          yes      CID TrueType

################################################################################
reports/ετήσια έκθεση.pdf
font                   embedded   searchable   subset   type
DejaVuSans             yes        yes          yes      CID TrueType
DejaVuSerif-Bold       yes        yes          yes      CID TrueType
NotoSansThai-Regular   yes        yes          yes      CID TrueType

################################################################################
Summary
  3 files read, 6 fonts
  Not embedded:       reports/offer.pdf (Helvetica, Times-Roman)
  Fonts used by only some files:
    DejaVuSans (2 of 3 files), not in: reports/offer.pdf
    Helvetica (1 of 3 files): reports/offer.pdf
    Times-Roman (1 of 3 files): reports/offer.pdf
    DejaVuSerif-Bold (1 of 3 files): reports/ετήσια έκθεση.pdf
    NotoSansThai-Regular (1 of 3 files): reports/ετήσια έκθεση.pdf
```

The last list is information only and does not change the exit code. For each font it shows
how many of the files use it, and the files that use it when they are fewer than half
(otherwise the files that lack it), at most 5 names and then `+N more`, and at most 10 fonts
and then `+N more fonts`. A file without fonts (a scan) is not counted.

It needs `pdffonts`, from `poppler-utils`: on Linux it offers to install it (`sudo apt install
poppler-utils`), and on Windows `pdf_fonts.ps1` installs Poppler with winget
(`oschwartz10612.Poppler`). The exit code is 1 if a font is not embedded, or a file is
missing, is not a PDF or cannot be read. A font whose text cannot be searched is shown in
yellow and named in the Summary, but does not make it 1, as a file can have a symbol font of
its own (a chart, say) and be fine; `--strict` makes it 1.

## pdf_grep.sh

```bash
pdf_grep.sh Έκθεση report.pdf           # the lines with the word, for each page
pdf_grep.sh "annual report" reports/    # the PDFs of a folder, and of its subfolders
pdf_grep.sh 'έκθεση|αναφορά' *.pdf      # several patterns, with | between: any one of them
pdf_grep.sh -c Έκθεση reports/          # only how many matches each file has
pdf_grep.sh -L Έκθεση reports/          # also lists the files without matches
pdf_grep.sh -w art reports/             # whole words only: art, not part or smart
pdf_grep.sh --exact Έκθεση reports/     # the same case and accents only
pdf_grep.sh 'A\|B' table.pdf            # \| is a | itself: finds A|B
```

Searches for words or phrases in many PDF files at once and shows where they are: for each
file with matches, the page and the line, with the match marked in color on a terminal. It
exists because `pdfgrep` cannot ignore Greek accents. By default it ignores case and accents,
Greek ones included: `Έκθεση`, `ΕΚΘΕΣΗ`, `εκθεση` and `έκθεσή` all match one another, `σ` and
`ς` are the same letter, and so are `é`, `e` and `E`. A ligature counts as its letters (`ﬁ` as
`fi`), and other forms of letters and digits as the plain ones (`m²` as `m2`, `Ａ` as `a`).
`--exact` (`-x`) turns this off. It
helps to prove that a word was replaced everywhere in a few hundred rendered reports (no
report still says `Έκθεση`: the exit code is 1), or to find which reports contain a phrase.

A folder means all the PDFs in it **and in the folders inside it**, sorted by name: a report
in a subfolder must not be missed, as that would make the proof of absence false. A file given
by name is searched whatever its extension. The pattern is plain text, not a regular
expression; spaces of any kind and any number match each other, and `|` separates several
patterns (`\|` is a `|` itself; `-e PATTERN` is for a pattern that starts with a dash). Each
line is searched on its own, as `pdftotext -layout` gives it: **a phrase that the page
breaks over two lines is not found**, nor is a word split with a hyphen, and a scanned PDF
without text has no matches. `-w` (`--word`) matches whole words only. `-c` (`--count`) prints
only the number of matches of each file, and `-L` (`--missing`) also lists the files without
matches. The run ends with a `Summary`: how many files were searched, in how
many of them something was found, and the files that could not be read. With `-L`, on a folder
that holds a file that is not a PDF:

```text
################################################################################
reports/annual.pdf
  Page 1:  Ετήσια Έκθεση
  Page 1:  Η έκθεσή μας: ΕΚΘΕΣΗ και εκθεση. Το Πρόγραμμα.

################################################################################
reports/branch/north.pdf
  Page 1:  tiny page. ΕΚΘΕΣΗ one.

################################################################################
reports/branch/notes.pdf
Error: 'reports/branch/notes.pdf' cannot be read as a PDF.

################################################################################
Files without matches
  reports/staff.pdf

################################################################################
Summary
  Searched:        3 files
  With matches:    2 files (5 matches)
  Without matches: 1 file
  Could not read:  reports/branch/notes.pdf (not a PDF, or it has a password)
```

It needs `pdftotext` from `poppler-utils`, and `perl` with its module `Unicode::Normalize`
(it is in the `perl` package): on Linux it offers to install poppler with apt, and on Windows
`pdf_grep.ps1` installs it with winget (`oschwartz10612.Poppler`; it needs no perl there). On
Windows the options are `-Exact`, `-Word`, `-Count`, `-Missing` and `-Pattern TEXT`, and the
short `-x`, `-w`, `-c`, `-L` and `-e` of the bash script work too. A link to a PDF is searched
like the PDF (one that points nowhere is a file not found); a link to a folder is not followed.
A file whose name starts with a dash is given after `--` (bash) or as `./name` (both). The exit
code is like that of grep: 0 when something was found, 1 when nothing was found, and 2 when a
file could not be read (missing, not a PDF, protected by a password) or another error
happened, even if something was found in the other files. On Windows an option that does not
exist gives 1, as PowerShell refuses it before the script starts.

## pdf_info.sh

```bash
pdf_info.sh report.pdf              # the card of one file
pdf_info.sh a.pdf b.pdf folder      # several files (a folder stands for the PDFs in it), a banner for each
pdf_info.sh --tsv *.pdf > info.tsv  # one line for each file, to open in a spreadsheet
```

(`pdf_info.ps1` expands `*.pdf` itself, since PowerShell does not do it for a script.)

Shows the facts of PDF files, a card for each: the size of the file and the number of pages;
the page sizes, each size with the pages that have it, named when it is a standard paper (A0 to
A6, B4, B5, Letter, Legal, Tabloid, Executive) and with its orientation, in points, inches,
millimeters and centimeters; the rotation of the pages; the PDF version; the title, author,
subject, keywords, creator (the program that made it), producer and the dates it was created
and modified; whether the file is encrypted and what that forbids (printing, copying, changing,
adding notes); whether it is tagged (made for screen readers); and whether it has form fields,
JavaScript and attached files. A page turned by 90 or 270 degrees counts with its sides
swapped, as it shows on the screen; a page within 1 point of the first page of a size is of that
size, and sizes within 2 points of a standard paper get its name.
What the file does not say shows as `-`. The dates are the ones written in the file. Greek
prints correctly on Linux (it is meant to in Windows consoles too). Several files get a banner each,
and a Summary at the end names the files that could not be read. With
`--tsv` it prints one line for each file instead, separated by tabs (file, bytes, pages, page
sizes, rotation, version, title, author, subject, keywords, creator, producer, created,
modified, encrypted, forbidden, tagged, form fields, JavaScript, number of attached files), with
the titles on the first line. A report with two sizes, one page turned, and a password to change
it:

```text
  File:           annual.pdf
  Size:           1.8 MB (1902996 bytes)
  Pages:          6
  Page sizes:     A4 portrait (pages 1-2, 4)
                    595.28 x 841.89 pt, 8.27 x 11.69 in, 210.00 x 297.00 mm, 21.00 x 29.70 cm
                  Letter portrait (page 3)
                    612.00 x 792.00 pt, 8.50 x 11.00 in, 215.90 x 279.40 mm, 21.59 x 27.94 cm
                  A4 landscape (pages 5-6)
                    841.89 x 595.28 pt, 11.69 x 8.27 in, 297.00 x 210.00 mm, 29.70 x 21.00 cm
  Rotation:       90 degrees: pages 6
  PDF version:    1.7
  Title:          Ετήσια έκθεση 2026
  Author:         Ελένη Π., Anna
  Subject:        -
  Keywords:       report, ετήσια
  Creator:        Typst 0.15.1
  Producer:       -
  Created:        2026-12-10 14:30:00Z
  Modified:       2026-12-10 14:30:00Z
  Encrypted:      yes (AES)
  Forbidden:      copying, changing, adding notes
  Tagged:         yes
  Form fields:    no
  JavaScript:     no
  Attached files: 1 (data.csv)
```

It does not count the comments or the form fields; `pdf_comments.sh` lists the comments. It
needs `pdfinfo` and `pdfdetach`, from `poppler-utils`: on Linux it offers to install them
(`sudo apt install poppler-utils`), and on Windows `pdf_info.ps1` installs them with winget
(`oschwartz10612.Poppler`). The exit code is 1 if a file is missing, is not a PDF, needs a
password to open or cannot be read (also when `pdfdetach` cannot list its attached files), or a
folder has no PDF files. A symbolic link to a PDF in a folder counts as a PDF file.

## r_actions_all.sh

```bash
r_actions_all.sh                   # every R package in ~/GitHub
r_actions_all.sh golemcat rwf      # only these (package or folder names)
r_actions_all.sh ~/Projects        # another folder
```

The same as `git_actions_all.sh`, but only for the R packages, and only their build and their
check. For each R package (a folder with a `DESCRIPTION`, also one folder down as in
`rwf/rwf`), it finds its repository on GitHub from the remote `origin`, and the workflows of
that repository that build it or check it, told apart by what they run: **build** runs
`R CMD build` (`build-tarball.yml`), **check** runs R CMD check, with the tests
(`R-CMD-check.yaml`, or `r.yml` in rwf). Then it asks GitHub for the latest run of each on
the default branch (`main`); runs on other branches and of pull requests do not count. One
line per package, with the result of each and when it started:

```text
################################################################################
Packages
4 R package(s) in /home/dimitrios/GitHub: the latest run on GitHub of their build and check

package        build                     check
covid          success     20/11 10:58   no workflow
golemcat       success     19/11 20:13   success     20/11 11:09
golemcrypto    failure     12/11 14:32   in_progress 20/11 11:12
    build failure: https://github.com/sedzinfo/golemcrypto/actions/runs/43218886139
      build: Build PDF manual
rsnp           success     19/11 20:24   no runs on main
    check: R-CMD-check.yaml runs only on the branches [master], not on main

################################################################################
Summary
No check workflow: covid
Still running, run this again in a few minutes: golemcrypto (check)
With a problem (2): golemcrypto (build), rsnp (check)
```

- **success** (green): it went fine
- **failure**, **cancelled**, **timed_out** (red): with the link to the run, and for a
  failure the job that failed and the step it failed at
- **in_progress**, **queued** (yellow): still running, as after a push; run it again in a
  few minutes
- **no runs on main** (red): the workflow never ran there; when its `on:` names other
  branches only (`master`, after the default branch was renamed), it says so
- **not on GitHub** (red): the workflow is in the folder but not pushed yet
- **no workflow** (gray): the repository has none that builds, or checks

The build workflows run only when the package itself changes (their `paths:`), so the latest
build can be days older than the latest check. At the end it lists the packages still
running and those with a problem; the exit code is 1 if any has a problem, so it can run
from cron. `r_cmd_check_all.sh <package>` runs the same check here, with all of R's messages.

With the GitHub CLI logged in (`gh auth login`) its token is used by itself, or
`GITHUB_TOKEN=ghp_... r_actions_all.sh`. Without a token it sees only public repositories,
and GitHub allows 60 requests an hour, about 3 per package. It takes about 20 seconds for a
dozen packages, as it asks GitHub one question at a time. It never changes anything. Needs
`curl` and `jq`.

## r_article_caches_stale_all.sh

```bash
r_article_caches_stale_all.sh                  # every package in ~/GitHub with cached articles
r_article_caches_stale_all.sh rwf              # only this one
r_article_caches_stale_all.sh --clean          # deletes the stale caches, after asking
r_article_caches_stale_all.sh --clean --yes    # without asking
r_article_caches_stale_all.sh --accept         # records every cache as up to date (after building
                                     # the articles anew, with their caches deleted)
```

knitr runs a cached chunk again only when the chunk's own code changes, not when a
function it calls does. So after a fix in the package, an article can go on showing
what the old version printed, without any error, and a lazy build
(`pkgdown::build_site(lazy = TRUE)`, which rebuilds only the articles whose `.Rmd`
changed) does not even look. This finds those caches: for every article with a
cache (`vignettes/**/<article>_cache`) it reads which functions of the package its
chunks call, and also the functions those call, at any depth (also in their default
arguments, the operators such as `%+%`, and the methods of a generic such as
`print.myclass`), and checks whether any of them changed after the cache was written:

```text
vignettes/articles/EXPLORE_ASSUMPTIONS.rmd   stale (cache of 2026-10-29 16:54; by git): report_normality_tests (committed since)
vignettes/articles/FUNCTIONS_RECODE.rmd      stale: changed since the cache of 2026-10-29 16:54: change_data_type
vignettes/articles/GLM_FRIEDMAN.rmd          up to date  (cache of 2026-10-29 16:56, 1 function)
```

Only changes to what a function does count, not comments or layout, `=` for `<-`, or
braces around a single expression. `--clean` lists the stale caches and asks, then
deletes them and touches their articles (their date only, not their content), so that
the next lazy build rebuilds exactly those (`--yes` does not ask, and without a
terminal to ask in, nothing is deleted unless given `--yes`). `--accept` records the
caches as they are, so use it only after building the articles anew with their caches
deleted, as a full build reuses the stale ones. With `--clean` and `--accept` it also keeps, in each cache
folder, a fingerprint of the functions the article uses (`r_article_caches_stale_all.txt`, so
it goes wherever the cache goes, and git ignores it as it ignores the cache), which says from then on exactly which function
changed; a record older than the cache, or a function it names that the package no
longer has, sends it back to git. A cache without that record is compared through git:
each function as it was in the last commit before the cache was written (in any file of
`R/`, as a function may have moved since), against the function now, committed or not.
The cache is as old as its oldest result, leaving out those of chunks that were renamed or
deleted, which knitr keeps. The old result of a chunk that is no longer cached (`cache=FALSE`)
still counts, so such an article can be called stale when it is not.
The exit code is 1 if a stale cache is left, also when one could not be deleted because a
program has a file of it open, and 0 for packages without cached articles, so it can run
before every build. `r_pkgdown_all.sh` runs it by itself, with `--clean` before a build and
with `--accept` after it. For a build of your own:

```bash
r_article_caches_stale_all.sh rwf --clean && Rscript -e 'pkgdown::build_site("~/GitHub/rwf/rwf", lazy = TRUE)'
```

## r_cmd_check_all.sh

```bash
r_cmd_check_all.sh                     # every R package in ~/GitHub
r_cmd_check_all.sh rwf mleirt          # only these (package or folder names)
r_cmd_check_all.sh ~/Projects          # another folder
r_cmd_check_all.sh --as-cran           # as CRAN checks a submission
r_cmd_check_all.sh --manual            # also the PDF manual (needs LaTeX)
```

Runs `R CMD check` on each R package (a folder with a `DESCRIPTION`, also one
folder down as in `rwf/rwf`), one after the other: first `R CMD build`, as for
CRAN (`.Rbuildignore` applied, vignettes built), then the check of the tarball.
For each package it shows the result and the checks that were not OK; an error
with its last lines, where R's error message is:

```text
rrlpm 0.1.0  (rrlpm)
  1 ERROR, 1 WARNING, 1 NOTE
    NOTE: dependencies in R code
    WARNING: Rd \usage sections
        Undocumented arguments in Rd file 'plot_item.Rd'
    ERROR: examples
        Error in plot_item(items, labels = seq_along(items), ncol = 3,  :
          unused argument (labels = seq_along(items))
```

At the end, a table of all packages (version, time, result) and the lists of
the ones with errors and with warnings. The exit code is 1 if any package has
errors; one with only warnings or notes counts as succeeded.

The repositories are not changed: everything is built and checked in
`~/.cache/r_cmd_check_all/<package>`, where the full logs stay until the next run.
The same package in two folders (`crypto` and `golemcrypto`) is checked once.
Unlike CRAN, a suggested package that is not installed does not stop a check,
and the tests marked `skip_on_cran()` run (as with `devtools::check()`);
`--as-cran` keeps CRAN's rules. `r_install_dependencies.sh` installs what a package
needs.

## r_document_all.sh

```bash
r_document_all.sh                      # every R package in ~/GitHub
r_document_all.sh rwf mleirt           # only these (package or folder names)
r_document_all.sh --check              # only list the ones out of date
r_document_all.sh --yes                # without asking first
```

Updates the help pages (`man/*.Rd`) and `NAMESPACE` of each R package from its
roxygen comments with `roxygen2::roxygenise()`, which is what
`devtools::document()` does for one package. `r_cmd_check_all.sh`,
`r_pkgdown_all.sh` and `r_pdf_all.sh` use `man/` as it is, so run this first;
otherwise a help page whose comments changed since it was last written is
checked and published as it was.

It lists the packages and asks before it writes anything (`--yes` does not
ask). For each package it lists the files that changed and roxygen's warnings
(such as a topic skipped for having no title); at the end, the repositories with
changes, to commit and push. With `--check` roxygen runs on a copy of each
package, so nothing changes, and it lists the packages whose help pages or
`NAMESPACE` no longer match their comments:

```text
Out of date in 2: covid mleirt
  r_document_all.sh covid mleirt updates them; git diff then shows what changed
```

Roxygen also writes its own version into `DESCRIPTION`; `--check` ignores that
line, and when a package was last documented with another major or minor
roxygen2 version (covid with 7.3.2), it says that some differences may only be
layout. Mirror repositories are each documented, and packages without roxygen
comments are skipped. Roxygen loads each package, so what it uses must be
installed (`r_install_dependencies.sh`). Nothing is committed or pushed; the logs
are in `~/.cache/r_document_all`. The exit code is 1 if any failed, or with
`--check` if any is out of date. Needs R and roxygen2 (it offers to install it).

## r_install_all.sh

```bash
r_install_all.sh                       # every R package in ~/GitHub
r_install_all.sh rwf golemirt          # only these (package or folder names)
r_install_all.sh --yes                 # without asking first
```

Installs the R package of each repository from its folder with `R CMD INSTALL`,
which is what `devtools::install()` does for one package. A package that is
already installed is installed again, so after a change in its code,
`library(rwf)` loads the package as it is now, with the changes not yet
committed. It lists the packages and asks first (`--yes` does not ask):

```text
################################################################################
Packages
2 package(s) in /home/dimitrios/GitHub, to install into /home/dimitrios/R/x86_64-pc-linux-gnu-library/4.5:
  golemmarkets rghcard
  golemmarkets                         installed 0.1.0 (0m04s)
  rghcard                              installed 0.5.0 (0m03s)
```

It installs into the first library R uses, where `library()` looks first, or
into your own library when that one is a system library you cannot write to. A
package found in two folders (a copy of a repository) is installed once, from
the first by name. The packages each one needs must be installed already: when
one is missing, it says to run `r_install_dependencies.sh` on that repository.

An R session that has loaded a package keeps the old version until R is
restarted (in RStudio: Session > Restart R). A new function that the package
exports also needs its `NAMESPACE` written by roxygen first:
`r_prepare_all.sh --only document,install` does both. The logs are in
`~/.cache/r_install_all`; the exit code is 1 if any failed. Needs R.

## r_install_dependencies.sh

```bash
r_install_dependencies.sh ~/GitHub/rwf     # or with no folder: the current one
```

Installs what the R code of a repository needs, its dependencies, in two steps,
each one listed first and asked (`y`) before anything is installed:

1. **System packages** (apt) that the R packages need to compile, such as
   `libcurl4-openssl-dev`, `libxml2-dev` or `default-jdk` (for rJava).
   Worked out by the R package `pak`; on Linux Mint it uses the Ubuntu version
   Mint is built on. A Java or pandoc that is already there counts as installed.
   Only on Linux: on Windows (Git Bash) and macOS, R packages come ready built
   from CRAN, so this step is left out.
2. **R packages** not installed yet, into your own R library (no sudo):
   - for an R package (a `DESCRIPTION`, also one folder down as in `rwf/rwf`):
     its Depends, Imports, LinkingTo and Suggests
   - otherwise (analyses, Quarto sites such as `vignettes`): the packages the
     `.R`, `.Rmd` and `.qmd` files load

Packages already installed are not touched or upgraded. If R, the compilers (on
Linux) or `pak` are missing, it offers to install them first. The repository's own
package (for example rwf itself) is not installed here: at the end it says to
run `r_install_all.sh rwf`, which installs it, and again after each change. The
exit code is 1 if a package could not be installed.
`r_install_dependencies_all.sh` installs what all the R packages need at once, for all users.

## r_install_dependencies_all.sh

```bash
r_install_dependencies_all.sh                          # everything the R packages need, here
r_install_dependencies_all.sh --apps pi@192.168.2.17   # only what the Shiny apps need, there
r_install_dependencies_all.sh dimitrios@myhost.example.com -p 5000
r_install_dependencies_all.sh --check pi@192.168.2.17  # only shows what it would install
r_install_dependencies_all.sh --yes                    # installs without asking first
ROOT=~/Projects r_install_dependencies_all.sh
```

Installs the R packages that the R packages and Shiny apps of `~/GitHub` need, with the system
packages (apt) those need, into the library of all users, `/usr/local/lib/R/site-library`.
You and Shiny Server's user `shiny` both see that library, so one copy serves both. It installs
on this computer, or on another one over ssh, written as after `ssh` (a line of
`~/.ssh/machines.txt` works, and so does `user@host:port`); the options come before it. For
another machine it reads the DESCRIPTION files here and sends the list there, so that machine
needs no copy of the repositories. It checks the packages and all they need, shows the ones
that are missing or do not work, and asks before it installs or reinstalls them:

```text
################################################################################
Dependencies
14 R packages in /home/dimitrios/GitHub (Depends Imports LinkingTo Suggests): 95 R packages

################################################################################
gigabyte: Linux Mint 22.2, amd64, R 4.6.2
Checking the R packages and all they need, as Shiny Server's user (shiny) loads them (this takes a minute) ...
95 R packages needed, 300 with what they need: 12 to install or reinstall
  DiagrammeR           missing
  catR                 missing
  ...
  visNetwork           missing
  clock                does not load: undefined symbol: SET_GROWABLE_BIT
Working out the system packages they need ...
System packages they need, with apt (1):
  libglpk-dev
  ready built by Posit for noble
Install? [y/N]:
```

- **Which packages**: by default the Depends, Imports, LinkingTo and Suggests of every
  DESCRIPTION (three folders deep at most, as `rwf/rwf`). With `--apps`, only the Depends and
  Imports of the Shiny apps that are R packages (a folder with `app.R` and `DESCRIPTION`), and
  pkgload, which their `app.R` loads them with: what the golem apps of
  [`r_shiny_deploy_all.sh`](#r_shiny_deploy_allsh) need. Your own packages (rwf, ...) are left
  out: `r_install_all.sh` installs them. Repositories that are not R packages (analyses, Quarto
  sites) are not read: `r_install_dependencies.sh <folder>` installs what one of them loads.
- **What it checks**: these packages and all they need, at any depth (Depends, Imports and
  LinkingTo), as `shiny` loads them: from the libraries of all users, not from yours, so a
  package that is only in your own library is installed for all users too. A package is
  installed when it is missing, and installed again when it does not load (for pkgload: when
  `load_all()` fails), is too old for another package, or is in
  `/usr/local/lib/R/site-library` with compiled code built under another version of R, as
  after an upgrade of R. One that does not load only because a package it needs has a problem
  is not installed again. Packages that work are left as they are.
- **Afterwards** it checks them all again, and the Summary lists any that are still missing or
  do not work.
- **System packages** are worked out by the R package pak, for the packages to install and
  what they depend on. When R does not have pak, a ready-built copy is used from a temporary
  folder.
- **Where from**: ready built by Posit on a PC (amd64), compiled from CRAN's sources on a
  Raspberry Pi, which takes hours for many packages.

sudo asks for the password there (over ssh too, in the same terminal). On Windows the machine
is a Linux one, as Windows has no apt. The exit code is 1 if a package could not be installed
or still does not work.

## r_manifest_update_all.sh

```bash
r_manifest_update_all.sh              # every app in ~/GitHub that has a manifest.json
r_manifest_update_all.sh golemirt     # only the apps named (also makes a first manifest)
r_manifest_update_all.sh --yes        # without asking first
r_manifest_update_all.sh --no-push    # only writes them: no commit, no push
r_manifest_update_all.sh --check      # only checks them: nothing is changed
ROOT=~/Projects r_manifest_update_all.sh
```

Posit Connect (Cloud) installs an app from its `manifest.json`: the list of R
packages, with their versions, that the app uses. After updating packages in R,
the manifest is out of date. It lists the apps and asks first; then for each app
(a folder with `app.R`) it runs `rsconnect::writeManifest()` on the app's files,
without the ones git ignores (such as `.Renviron`, which would otherwise be
deployed with its secrets), and says whether the manifest was **updated** or
**unchanged**. It fails for an app that uses a package not installed here, as
`writeManifest()` would quietly leave the package out; the message says which
(install it in R and run again). Apps with an `app.R` but no `manifest.json` are
listed but not touched.

Posit Connect reads the manifest on GitHub, so each one that changed is committed on
its own and pushed, but only when that pushes nothing else: the branch must track one
on GitHub and have no commits that are not pushed yet. A branch behind GitHub first
catches up, fast-forward only. Your other changes stay as they are. With `--no-push`
the manifests are only written. The exit code is 1 if an app failed or its manifest
could not be pushed.

The versions written are the ones installed on the computer it runs on, so run
it where the apps work.

With `--check` nothing is written: it checks that each manifest lists the files its app needs.
Posit Connect Cloud deploys an app from GitHub with the files its `manifest.json` lists, so a
file the manifest leaves out is missing from the live app, which then fails at start or misses
a tab, and a file it lists but git does not track cannot be found. For each app it reports:
**missing**, files git tracks in `R/` and `inst/` (and `app.R`, `DESCRIPTION`, `NAMESPACE`)
that the manifest does not list, unless `.rscignore` leaves them out; **not on GitHub**, files
the manifest lists that git does not track; **deleted**, files the manifest lists that no
longer exist. It needs `jq` (it offers to install it), but not R. The exit code is then 1 if
any app has a problem.

## r_pdf_all.sh

```bash
r_pdf_all.sh                       # the manual of every R package in ~/GitHub
r_pdf_all.sh rwf mleirt            # only these (package or folder names)
r_pdf_all.sh --to ~/manuals        # all of them in one folder instead
r_pdf_all.sh --yes                 # without asking first
```

Makes the PDF reference manual of each R package, the one CRAN shows, with
`R CMD Rd2pdf`: every help page, with an index. By default it writes
`<package>.pdf` at the top of the repository (`rwf/rwf.pdf`,
`rrlpm/rrlpm.pdf`), where the build-tarball
workflows put it; they rebuild it on every push anyway, so this is for seeing
LaTeX errors before pushing. With `--to` all the manuals go in one folder,
one per package (of mirror repositories with the same package, the first by
name is made, `crypto`, and `golemcrypto` is skipped there), and the
repositories are not touched. It lists the manuals and asks first (`--yes` does
not ask). A PDF that could not be replaced (one open in a viewer that locks it)
counts as failed, not as written.

For each package it shows the pages and size of the PDF, or, when LaTeX
fails, LaTeX's first error with the line it is on (usually a `\eqn{}` or
special character in a help file). At the end, the list of failed manuals;
the exit code is 1 if any failed. The logs are in `~/.cache/r_pdf_all`.
Needs R and LaTeX with the inconsolata font: TinyTeX
(`tinytex::install_tinytex()`), or TeX Live with `texlive-fonts-extra`
(the LaTeX step of `machine_new.sh`); it offers what is missing.

## r_pkgdown_all.sh

```bash
r_pkgdown_all.sh                   # the site of every R package in ~/GitHub
r_pkgdown_all.sh rwf mleirt        # only these (package or folder names)
r_pkgdown_all.sh --no-examples     # without running the examples (quicker)
r_pkgdown_all.sh --yes             # without asking first
r_pkgdown_all.sh --check           # only lists which sites are out of date
r_pkgdown_all.sh --stale           # lists them, and builds only the ones out of date
```

Builds the pkgdown website of each R package that has a `_pkgdown.yml`, with
`pkgdown::build_site()`, into the folder GitHub Pages publishes it from:
`docs/`, or the `destination` in `_pkgdown.yml` (`../docs` for rwf). It lists the
sites and asks first (`--yes` does not ask).

Before each build it deletes the stale caches of the package's articles
(`r_article_caches_stale_all.sh`), which would show what old code printed, and
names those articles under the result:

```text
  built, 12 changed files
    stale article caches deleted first: EXPLORE_ASSUMPTIONS.rmd FUNCTIONS_RECODE.rmd
```

When a stale cache cannot be deleted, as a program has a file of it open, that
package is not built and counts as failed. After a build the caches are recorded as
up to date, unless code in `R/` was saved meanwhile.

For each package it says whether the build worked, how many files of the site changed,
pkgdown's warnings (such as missing alt-text), and the help pages whose
examples fail: pkgdown still builds those pages, with the error in them, so
they are easy to miss (also on the pages of the development version, in
`docs/dev/reference`). At the end it lists the failed builds, the examples
with errors, and the repositories whose site changed; after `--no-examples` it
says to build again before committing, as the help pages then show no examples:

```text
Examples with errors (the help page shows the error):
  rrlpm: compute_operation_sequence plot_item ...
Changed sites, to commit and push for GitHub Pages: rrlpm rsnp
```

Nothing is committed or pushed. Mirror repositories (`crypto` and
`golemcrypto`) each get their own site, as each publishes its own. Packages
without a `_pkgdown.yml` are listed and skipped (`pkgdown::use_pkgdown()` sets
one up). The logs are in `~/.cache/r_pkgdown_all`; the exit code is 1 if any
build failed. Needs R, pkgdown (it offers to install it) and pandoc.

### Sites that are out of date

`--check` finds the websites that no longer show what the package is, and changes nothing.
`--stale` lists the same and then builds only the sites that are stale or were never built.
For each package with a `_pkgdown.yml` they compare the site (`last_built` in `docs/pkgdown.yml`, or the last commit of `docs/` when later, since a
lazy build does not rewrite `last_built`) with what it shows: `R/`, `man/`, `README.md`, `DESCRIPTION`, `NEWS.md`, `_pkgdown.yml`,
`pkgdown/` and `vignettes/`. Changes are dated by their commits, not by the dates of the
files, which a pull or a clone rewrites: when the built site is committed, what was committed
after the commit that brought it counts (what was committed with it is in it); when it is built
but not committed, what was committed after it was built. Uncommitted files count by their
date. Each site is **up to date**, **stale** (with the files changed since), **never built**,
or **not pushed** (built, but `docs/` not committed, or committed and not pushed yet, so
GitHub shows the old one).
A site that is only not pushed is not built again: commit and push it.

Some sites are built on GitHub, not here: their `docs/` is in `.gitignore`, and a workflow
that runs pkgdown (`pkgdown.yaml` in rghcard and rsnp) builds and publishes the site on every
push, so `--stale` does not build them. For these the script asks GitHub for the latest successful run of that workflow on the
default branch, and compares the site with the commit that run built. Every uncommitted change
counts, since GitHub has none of them. Under a stale site it says what brings it up to date:
commit and push, push, or start the workflow (Run workflow). The latest run is also shown
when it failed, which counts, or is still running. Such a site can also be **behind** (GitHub
built a commit that this branch does not have: `git pull`) or **unknown** (GitHub could not
be asked):

```text
rghcard                      up to date (built 13/12/2026 12:52 on GitHub)
rsnp                         stale: built 13/12/2026 12:52 on GitHub, 1 file(s) changed since, the last 15/12/2026 07:29
    README.md (uncommitted)
    commit and push: pkgdown.yaml builds the site on GitHub
```

Asking GitHub needs `curl` and `jq` (offered when missing, only when there is such a site),
and for a private repository a token: `GITHUB_TOKEN`, or the GitHub CLI's (`gh auth login`).
With `--check` the exit code is 1 if any site needs attention, and R is not needed.

## r_prepare_all.sh

```bash
r_prepare_all.sh                          # every step, for every R package in ~/GitHub
r_prepare_all.sh golemcat golemirt        # only these (package or folder names)
r_prepare_all.sh golemcat --only pkgdown  # only these steps
r_prepare_all.sh --skip check,pdf         # without these steps
r_prepare_all.sh --yes                    # without asking first
```

Does in one go what `generate_package.R` does for one package, for every R package, step
by step:

| Step | What it makes | By |
|---|---|---|
| `document` | the help pages (`man/`) and `NAMESPACE`, from roxygen | `r_document_all.sh` |
| `install` | the package, installed in the R library | `r_install_all.sh` |
| `check` | R CMD check: the tests and the examples | `r_cmd_check_all.sh` |
| `pkgdown` | the website, for packages with a `_pkgdown.yml`, after deleting the stale caches of its articles | `r_pkgdown_all.sh` |
| `manifests` | `manifest.json`, for the Shiny apps that already have one | `r_manifest_update_all.sh` |
| `pdf` | the PDF manual, `<package>.pdf` | `r_pdf_all.sh` |
| `tarball` | `<package>_<version>.tar.gz` at the top of the repository, replacing an older one | `R CMD build --resave-data` |

Each step is the script that does it, so it does the same and reports the same; only the
tarballs are made here. It lists the packages and the steps and asks once, first; the steps
then run with `--yes`, and `manifests` also with `--no-push`, so the manifests are written but
not committed. With package names, only the named apps that already have a `manifest.json` get a new one (a first
manifest is made with `r_manifest_update_all.sh <app>`). A step that fails does not stop
the others. At the end it lists the repositories with changes to commit, and the table has a
row for each step; the exit code is 1 if any step failed:

```text
  step        packages   succeeded   failed   nothing done
  document           6           2        1              3
  install            6           5        1              0
  check              6           4        1              1
```

The logs of the tarballs are in `~/.cache/r_prepare_all`, and those of the other steps where
their scripts say. Not done here: the packages a
repository needs (`r_install_dependencies.sh`), and committing and pushing
(`git_push_prepared_all.sh` prepares only the packages its commits change, commits what that
changed, and pushes once R CMD check passes).

## r_screenshots_all.sh

```bash
r_screenshots_all.sh                  # every app in ~/GitHub, to a new dated folder
r_screenshots_all.sh golemcat         # only this app (package or folder name)
r_screenshots_all.sh --to ~/shots     # the pictures in that folder
r_screenshots_all.sh --dark           # also the dark mode pictures
r_screenshots_all.sh golemenviro --run-app "prometheus_url = 'http://pi:9090/api/v1/query_range'"
```

Takes the pictures for the READMEs of the Shiny apps. The apps are the packages with a
`run_app()`, found in the folder (not from a fixed list). Each app is started from its working
copy with `pkgload::load_all()` on a free port, never the live copy on shinyapps.io or Posit
Connect Cloud (opening that wakes it and uses your hours, and it may be older). One app at a
time, it is opened in headless Chrome (Edge on Windows without Chrome) at 1440x1000, the size
the READMEs use, and at a phone size, 390x844 at twice the pixels. It clicks through every tab
of the navigation bar (the items of a menu too), waits after each until Shiny has been idle
for 2 seconds, hides the toolbar of plotly, the notifications and the busy indicators, and
saves one PNG per tab and size. The app's R process stops when it is done, and on Ctrl+C or
a failure.

The pictures go to one folder outside the repositories, `~/Pictures/r_screenshots_all_<date
and time>` (the Pictures folder on Windows) or the one `--to` gives; copy the ones you want
into `man/figures`. The folder is made when the first picture is saved, so a run that makes
none leaves no folder (it ends with "No pictures were made"), and the default name has the
seconds, so two runs in one minute do not overwrite each other. The pictures are named
`<app>_<n>_<tab>_<desktop|phone>.png`, with `_dark` before the `.png` for the dark mode.
`--dark` takes the pictures a second time with the system set to dark, which bslib's dark
mode switch and `dark_mode.js` of the apps follow; an app that does not follow it is skipped
for the dark pictures. Only the visible part of the page is saved, as in the README pictures,
so a long phone page is cut at the bottom.

An app that does not start (the end of its log is shown), that crashes, or has a tab that
stays busy or shows an error, is failed: there is no picture of that tab, and the exit code is
1. An app with no tabs in a navigation bar is skipped. The apps need their packages and their
data, as when you run them: a key such as `COINMARKETCAP_APIKEY` is taken from the
environment, and the apps load their stylesheet and dark mode script from
sedzinfo.github.io, so they need the internet. An app whose `run_app()` needs an argument, as
golemenviro does, gets it from `--run-app`: what goes between the parentheses, as R code. Every
app of the run gets it, so name the app too. golemirt, with 13 tabs and all four kinds of
picture (52 pictures), takes about 2 to 3 minutes. It needs R with chromote, curl, httpuv,
jsonlite, pkgload and processx, and Chrome or Chromium.

```text
Taking the pictures of 1 app(s) of ~/GitHub in ~/shots

################################################################################
golemcat
  ok           desktop light  Take the test          golemcat_1_take_the_test_desktop.png
  ok           desktop light  About                  golemcat_2_about_desktop.png
  ok           phone light    Take the test          golemcat_1_take_the_test_phone.png
  ok           phone light    About                  golemcat_2_about_phone.png
  ok           desktop dark   Take the test          golemcat_1_take_the_test_desktop_dark.png
  ok           desktop dark   About                  golemcat_2_about_desktop_dark.png
  ok           phone dark     Take the test          golemcat_1_take_the_test_phone_dark.png
  ok           phone dark     About                  golemcat_2_about_phone_dark.png

################################################################################
Summary
  golemcat                         8 pictures

Pictures in ~/shots

  apps   succeeded   failed   nothing done
     1           1        0              0
```

## r_shiny_deploy_all.sh

```bash
r_shiny_deploy_all.sh dimitrios@myhost.example.com -p 5000      # every app, to that machine
r_shiny_deploy_all.sh --only golemirt,golemcat pi@192.168.2.17  # only these apps
r_shiny_deploy_all.sh --check pi@192.168.2.17     # only shows what it would copy
r_shiny_deploy_all.sh --yes pi@192.168.2.17       # answers yes to all it would ask
r_shiny_deploy_all.sh --no-test pi@192.168.2.17   # does not open the apps at the end
r_shiny_deploy_all.sh --test pi@192.168.2.17      # only opens the apps: copies and installs nothing
ROOT=~/Projects r_shiny_deploy_all.sh pi@192.168.2.17
```

Copies the Shiny apps of `~/GitHub` to a machine with Shiny Server, over ssh. An app is a folder
with `app.R`: the golem apps, which are R packages, and the launcher, a page that lists the apps
of the machine. Each app goes into `/srv/shiny-server`, the folder that Shiny Server serves apps
from, as a folder with the app's name, so `golemirt` is at
`http://<machine>/golemirt/`. The `app.R` of a golem app loads it with `pkgload::load_all()`,
so Shiny Server runs it from the folder, without installing it. The machine is written as
after `ssh` (a line of `~/.ssh/machines.txt` works, and so does `user@host:port`); the options
come before it. It first shows what is there and what it would do, and asks:

```text
################################################################################
gigabyte: Shiny Server 1.5.20.1002-2build1 (active), apps in /srv/shiny-server
  golemcat             unchanged
  golemcrypto          changed (its .Renviron is not copied)
  golemeurostat        new
R packages the apps need that are missing or do not work there (the apps run as the user shiny):
  eurostat             missing (golemeurostat)
  shinycssloaders      missing (golemcrypto, golemstockindices)
Each app is at http://100.100.242.66/<app>/ and https://gigabyte.tailfb26e9.ts.net/<app>/
Programs the apps need (SystemRequirements) that Shiny Server does not find there:
  typst                golemcat (for the PDF report)
  setup/shiny_server_install.sh installs typst
Copy 2 app(s), 3.1 MB packed, to gigabyte? [y/N]:
Install or reinstall 2 R package(s) there for all users (sudo asks for the password there)? [y/N]:
```

- **One folder on every machine**: where the settings of Shiny Server
  (`/etc/shiny-server/shiny-server.conf`) name another folder than `/srv/shiny-server` as
  `site_dir`, it offers to change that, with sudo. Everything in the old folder moves to
  `/srv/shiny-server`, also the apps that this script did not copy, but not the sample apps that
  came with Shiny Server. Then it changes `site_dir` and starts Shiny Server again, so the apps
  that are open close; their addresses stay the same. Links in `/srv/shiny-server` that lead
  nowhere are removed, as the list of the apps at `http://<machine>/` ends in an error because
  of one. If you could copy apps to the old folder without sudo, you become the owner of the new
  one. When both folders have something of the same name, nothing is changed, and when Shiny
  Server does not answer afterwards, everything goes back. If you answer no, the apps are copied
  to the folder that the settings name.
- **What it copies**: `app.R`, `DESCRIPTION`, `NAMESPACE`, `R/`, `inst/`, `data/` and `www/`,
  without the files git ignores, such as `.Renviron` and its secrets. Tests, articles and the
  site stay here, and so do other files next to `app.R`: an app without a DESCRIPTION keeps
  what its `app.R` needs in `R/`, which Shiny loads by itself, or in `www/`. An app that needs
  a key, such as golemcrypto, gets it by hand, once: on the server, put it in the `.Renviron`
  of the user `shiny` (`sudo -u shiny nano ~shiny/.Renviron`, then
  `sudo chmod 600 ~shiny/.Renviron`) and restart Shiny Server
  (`sudo systemctl restart shiny-server`). Not in the app's folder: a deploy replaces it.
- **The launcher**: `~/GitHub/launcher` is a single `app.R` that shows every app of the
  machine as a card, on a page with the look of https://sedzinfo.github.io/. It is copied as
  the other apps are, to `http://<machine>/launcher/`, and it looks for the apps at each visit,
  so a new app shows up there without copying the launcher again.
- **The first page**: a new Shiny Server shows a welcome page at `http://<machine>/`, which hides
  the apps. Where that page is still there, the script offers to list the apps at that address: an
  `index.html` in the folder of the apps opens the launcher. Where the launcher is not there, the
  welcome page only goes away, and Shiny Server lists the folders of the apps itself. A first page
  of your own stays as it is.
- **Only what changed**: an app's fingerprint (the SHA-256 of its files) is kept there in
  `.deploy_hash`, and an app that has not changed is not copied again. A new copy takes the
  place of the old folder at once, and Shiny Server starts the new app for new visitors.
- **R packages**: the apps run as the user `shiny`, which sees only the packages installed for
  all users. A golem app needs pkgload and the Imports and Depends of its DESCRIPTION. An app
  without a DESCRIPTION, such as the launcher, needs shiny and the packages that its `app.R`
  and the `.R` files of its `R/` load with `library()` or `require()`. A package used only as
  `pkg::fun()`, or loaded with `character.only = TRUE`, is not seen there: load it with
  `library()` too. It checks these and all they need, at any depth, as `shiny` loads them, and
  lists the ones that are missing there or do not work: they do not load, are too old for
  another package, or have compiled code built under another version of R. Before it copies
  the apps, it offers to install or reinstall them with sudo, as
  [`r_install_dependencies_all.sh`](#r_install_dependencies_allsh) does, with the system
  packages (apt) they need (ready built by Posit on a PC, compiled from CRAN on a Pi), and
  checks them again afterwards.
- **Programs**: it warns when a program that an app names in the SystemRequirements of its
  DESCRIPTION, such as typst for golemcat's PDF report, is not on the PATH that Shiny Server
  runs with (systemd's, not yours). It only warns, as an app can start without it.
  [`shiny_server_install.sh`](#shiny_server_installsh) installs typst.
- **The addresses**: the Tailscale address when the machine has one, without the port when a
  web server in front (Apache, nginx) passes port 80 on to Shiny Server, and the public address
  when Tailscale Funnel serves it.
- **At the end** it opens each app on the machine, as a visitor would, and says whether it
  starts. For one that does not, it says why (an HTTP error, no answer in 5 minutes, or nothing
  answering on the port) and shows the end of the log the app wrote meanwhile. The logs belong
  to the user `shiny`. Where you cannot read them, it reads them with sudo, if sudo needs no
  password there or already has it from the copy; otherwise it shows the command that reads
  one. Each app then keeps its own R running until it has been idle for a while
  (`app_idle_timeout`), so on a Pi with little RAM use `--no-test`. `--test` does only this,
  with nothing copied or installed: after you fix the packages of a machine, it shows whether
  the apps start now.

Where you cannot write in the folder of the apps (`/srv/shiny-server` belongs to root), it
copies with sudo, which asks for the password there. It logs in four times (twice to look, to
copy, to put the apps in place), and once more each to move the apps and to install packages, so
with a key (`setup/ssh_setup_keys.sh`) no password is typed for ssh. The parts that run on the machine,
[`lib/shiny_deploy_server.sh`](lib/shiny_deploy_server.sh) and, for the packages,
[`lib/r_dependencies_server.sh`](lib/r_dependencies_server.sh), are sent there over ssh, so the
machine needs no copy of them. The exit code is 1 if an app could not be copied or moved or does
not start, the welcome page could not be replaced, or a package could not be installed or still
does not work.

## r_universe_all.sh

```bash
r_universe_all.sh                       # every R package in ~/GitHub
r_universe_all.sh golemcat rwf          # only these (package or folder names)
r_universe_all.sh ~/Projects            # another folder
r_universe_all.sh --universe sedzinfo   # ask this universe, not that of each owner
r_universe_all.sh --strict              # a warning (yellow) makes the exit code 1 too
```

The same question as `r_actions_all.sh`, asked of R-universe instead of GitHub Actions: is the
package built there, and did it pass? For each R package (a folder with a `DESCRIPTION`, also
one folder down as in `rwf/rwf`) it takes the owner of the remote `origin`, and asks the universe
of that owner (`https://<owner>.r-universe.dev`) with one question for all its packages. It also
reads the registry of the universe (`packages.json` in the repository `<owner>.r-universe.dev`),
to tell a package that was not built from one that is not in the universe. One line per
package, the packages with a problem first:

```text
package      commit   build    built        DESCRIPTION  universe  source linux   windows macos   wasm     other
golemcrypto  behind   success  17/12 15:39  0.1.0        0.1.0     OK     OK      OK      OK      OK
    R-universe built c71db9f (manifest); the top of origin is 25be486, pushed less than 24 hours ago: R-universe may not have caught up yet
geotargets   current  failure  20/11 00:24  0.3.1        0.3.1.9001 ERROR WARNING WARNING WARNING OK       pkgdown ERROR
    source ERROR: https://github.com/r-universe/ropensci/actions/runs/44627641011/job/135925804656
    Build: https://github.com/r-universe/ropensci/actions/runs/44627641011
rwf/rwf      current  success  17/12 13:56  0.1.0        0.1.0     OK     OK      OK      OK      OK
Not in the universe, nor in its registry: golemmarkets, rrlpm
```

- **commit**: *current* (green) when the commit that R-universe built is the commit at the top
  of the default branch of origin (asked with `git ls-remote`, which costs none of GitHub's
  limit of requests, or with the GitHub API when that fails or takes 30 seconds); *behind* when
  it built an older one: yellow (a warning) while the commit at the top of origin is less than
  24 hours old, or its time is not known, as R-universe needs time after a push (often an hour);
  red (a problem) after that, as then the build of it probably failed. The time of that commit
  comes from the local clone when it has the commit, else from the API (one more request, only
  for a package that is behind). *unknown* (red) when the top of origin could not be read
- **build**: *success* (green), *failure* (red), or *none* (red): the registry lists the package
  but R-universe has no package of it, as when its first build failed
- **DESCRIPTION** and **universe**: the version here and the version on R-universe; yellow
  when they differ although the commit is current (a change that is not pushed?)
- **source**, **linux**, **windows**, **macos**, **wasm**: the worst result of the jobs of
  that group (OK, NOTE and WARNING in yellow, ERROR in red); any other job, such as `pkgdown`,
  is named at the end when it did not pass, in the same colors

Under a package that has a problem, a line for each job that failed (ERROR, in red) or has a
WARNING, with the link to its log (the page of the job on GitHub, in the repository
`r-universe/<owner>`), and the link to the whole build. A NOTE is shown in the table only; a
WARNING, also in a job such as `pkgdown`, puts the package under "To look at". When
the build failed but no job reports an error, it says so: if the log ends after `* DONE`, R-universe
failed, not the package; such a failure is reported at
https://github.com/r-universe-org/help/issues (the script does not fetch the log: it shows the
link). A package with files in Git LFS is flagged (the files of its folder that the
`.gitattributes` of the repository sends to the `lfs` filter), as R-universe gets the pointer
files, not the data, and the build may break. A `.gitattributes` with LFS patterns but no such
file does not count.

Below the table: the packages that the registry lists but that were not built and are not in
the folder (red), and the packages that are not in the universe, nor in its registry (gray; most
packages are not meant to be there). The Summary lists the packages with a problem, the
packages to look at (a WARNING, behind for less than a day, another version, Git LFS), the packages that are not on GitHub,
and the owners without a universe. A package in a repository with several packages is compared
with the latest commit of the repository.

`--universe NAME` asks one universe for all the packages, whatever the owner of their
repository. It only asks; it never changes anything, needs no token, and asks R-universe one
question per universe (about a second). With `--universe`, only the packages of the folder
are asked about: the rest of the registry of that universe is not reported. Needs `curl` and
`jq`.

The exit code is 1 when a package failed, was not built at all or from a commit older than a
day (and its commit time is known), or could not be read; and when none of the packages is on
R-universe. Warnings (yellow) leave it 0, unless `--strict` is given: then they make it 1 too.
It has no table of totals.

## shiny_server_install.sh

```bash
setup/shiny_server_install.sh                            # this computer
setup/shiny_server_install.sh pi@192.168.2.17            # another machine, over ssh
setup/shiny_server_install.sh dimitrios@myhost.example.com -p 5000
setup/shiny_server_install.sh --check pi@192.168.2.17    # only shows what it would install
setup/shiny_server_install.sh --yes pi@192.168.2.17      # installs without asking first
```

Installs Shiny Server, with R, the R packages shiny and rmarkdown, and typst, on a Linux
machine with apt: Linux Mint, Ubuntu, Debian or Raspberry Pi OS. Without a machine, it installs
on this computer. With a machine, written as after `ssh` (a line of `~/.ssh/machines.txt`
works, and so does `user@host:port`), it sends itself there over ssh and runs there, so that
machine needs no copy of it. The options come before the machine. It first shows what the
machine has and what it would install, and asks before installing:

```text
raspberrypi5: Debian GNU/Linux 13 (trixie), arm64, 8058 MB of RAM, 864G free on /
  R             not installed
  shiny         not installed (for all users)
  rmarkdown     not installed (for all users)
  pandoc        not installed
  typst         not installed
  Shiny Server  not installed
To do:
  from apt (531 packages, with what they need):
    r-base             4.5.0-3
    r-cran-shiny       1.10.0+dfsg-2
    r-cran-rmarkdown   2.29+dfsg-1
    pandoc             3.1.11.1+ds-2
    shiny-server       1.5.20.1002-4
  (Posit makes Shiny Server for PCs only; this is the one of the apt repositories, which
  apt updates with the rest of the system)
  typst 0.15.1 from GitHub, into /usr/local/bin (golemcat draws its PDF report with it)
Do it? [y/N]:
```

Where it comes from:

- **On a PC** (amd64): Shiny Server is Posit's newest version, as in `machine_new.sh`. shiny
  and rmarkdown are installed for all users, ready built from Posit's package manager when it
  has them for that release.
- **On a Raspberry Pi** (arm64, armhf): Posit makes Shiny Server for PCs only, but Debian
  has its own package, built for the Pi too. Shiny Server, R, shiny and rmarkdown then all
  come ready built from apt, so nothing is compiled. Debian 12 and later have it (Raspberry
  Pi OS bookworm and trixie), and so do Ubuntu 24.04 and later. Debian's Shiny Server is an
  older version (1.5.20), which apt updates with the rest of the system. Its package does
  not make the folder of the apps, `/srv/shiny-server`, so Shiny Server would answer every
  address with "Page not found": the script makes it, with the welcome page and the sample
  apps, as Posit's package does. On a Pi 5 the whole install takes about 8 minutes.
- **typst**, which golemcat draws its PDF report with, is not an apt package of Linux Mint 22
  or Debian 12 and 13. It is the newest release on GitHub, the build for the machine's
  processor, put in `/usr/local/bin`, where Shiny Server's apps find it. GitHub has one for
  PCs and for Pis with ARMv7 or newer, not for the ARMv6 of the Pi 1 and the first Pi Zero.
  A typst that the apps find elsewhere, such as one from apt, is left as it is.

apt leaves out the packages these only recommend: Debian's R packages recommend hundreds of
others, which would make 1368 packages instead of 531 on a Pi. Shiny Server starts at once and
with the computer, at `http://<machine>:3838/`; each app is a folder in `/srv/shiny-server` with
its `app.R`. The apps run as the user `shiny`, which sees only the R packages installed for all
users, not those in your own library: on a Pi, add more with `sudo apt install r-cran-<name>`.
On a machine with 1 GB of RAM or less, it warns that each open app runs its own R, of about
100 MB.

At the end it checks that Shiny Server runs an app, the sample app `hello`, not only that its
port answers. Running it again checks the same, makes a missing folder of the apps, starts a
stopped Shiny Server, and updates Shiny Server and typst when there is a newer version. On a
PC that has Ubuntu's older package, Posit's takes its place, and the apps in
`/srv/shiny-server` and the settings in `/etc/shiny-server` stay. sudo asks for the password on
the machine (over ssh too, in the same terminal). The exit code is 1 if Shiny Server cannot be
installed there (on an older system, such as Debian 10) or does not run at the end; when typst
cannot be installed, it only warns. To serve it over https, with Apache in front, run
[`shiny_server_https.sh`](#shiny_server_httpssh) afterwards.

## shiny_server_https.sh

```bash
setup/shiny_server_https.sh --name myhost.example.com                     # this computer
setup/shiny_server_https.sh --name myhost.example.com pi@192.168.2.17     # another machine, over ssh
setup/shiny_server_https.sh --name myhost.example.com --https-port 5003 dimitrios@myhost.example.com -p 5000
setup/shiny_server_https.sh --check --name myhost.example.com pi@192.168.2.17  # only shows what it would do
setup/shiny_server_https.sh --yes --name myhost.example.com pi@192.168.2.17    # does it without asking first
```

Puts Apache in front of a Shiny Server that is already installed (by
[`shiny_server_install.sh`](#shiny_server_installsh), for example), with https: a certificate
from Let's Encrypt for the machine's name on the internet (`--name`), which renews itself, and
http redirected to https. Like `shiny_server_install.sh`, it runs on this computer, or on
another machine over ssh, written as after `ssh` or as `user@host:port`. The options come
before the machine. It first shows what the machine has and what it would do, and asks before
doing it:

```text
gigabyte: Linux Mint 22.2; https://myhost.example.com:5003
  Shiny Server   1.5.20.1002-2build1, running, on port 3838
  Apache         2.4.58-1ubuntu8.21
  certbot        2.9.0-1
  certificate    none for myhost.example.com
  other sites    shiny, for myhost.example.com too
  port 80        http://myhost.example.com/ does not answer from here: is port 80 forwarded?
To do:
  turn off the site shiny, which serves myhost.example.com too
    (sudo a2ensite shiny turns it on again)
  the site shiny-server-https, in /etc/apache2/sites-available/shiny-server-https.conf:
    https (port 443): to Shiny Server (port 3838), websockets too
    http (port 80): http://myhost.example.com/ to https://myhost.example.com:5003/,
      except Let's Encrypt's checks
  a certificate for myhost.example.com from Let's Encrypt (certbot), which renews itself
  Let's Encrypt checks http://myhost.example.com/ from the internet, so the router must
  forward its port 80 to port 80 of this machine, now and at each renewal
Do it? [y/N]:
```

The router forwards two ports to the machine:

- **Port 80 to port 80.** Let's Encrypt checks the name over port 80 only, for the first
  certificate and for each renewal, which `certbot.timer` does on its own. No other port will
  do. (Let's Encrypt can check over DNS instead, but this script doesn't, and on the shared
  domains of FreeDNS, such as crabdance.com, that can't be automated.)
- **A port to port 443**: 443 itself, or another one, given with `--https-port`. With 5003,
  the apps are at `https://myhost.example.com:5003/`, and http for the name redirects there,
  also through any other port that the router forwards to port 80.

What it changes on the machine:

- It installs Apache and certbot with apt when they are missing, and turns on the Apache
  modules it needs (proxy, proxy_http, headers, rewrite, ssl). Apache must be 2.4.47 or later,
  for Shiny's websockets.
- It writes a site of its own, `shiny-server-https`. Other sites for the same name would
  clash, so it turns them off (`a2dissite`), without deleting them. Running it again writes the
  site again when it differs, so changes made to it by hand are lost.
- Only http for the name is redirected: the machine's address on the local network or a
  tailnet is left as it was. Shiny Server itself still answers on its own port (3838), without
  https, so the router should not forward that one.
- certbot gets the certificate without an email address: renewals are automatic, and Let's
  Encrypt no longer sends mail about certificates that expire. Until there is a certificate,
  http for the name still goes to Shiny Server, so a failed certificate breaks nothing: the
  script says what to check, and running it again tries again. Let's Encrypt allows 5 failed
  checks an hour for a name.

At the end it checks, on the machine, that https gives the same answer as Shiny Server itself,
with a certificate that curl trusts, and shows until when the certificate is valid. Running it
again with nothing to do checks the same. To go back to http only: `sudo a2dissite
shiny-server-https`, `sudo a2ensite` the sites it turned off, then `sudo systemctl reload
apache2`; `sudo certbot delete --cert-name myhost.example.com` deletes the certificate. sudo
asks for the password on the machine (over ssh too, in the same terminal). The exit code is 1
if there is no certificate, or https does not work at the end.

## sites_check.sh

```bash
sites_check.sh [app address ...] [--no-apps]
```

Checks that the websites and the Shiny apps are up and working, one line each:

- **Websites**: `https://sedzinfo.github.io/` and each site whose sitemap its
  `robots.txt` lists, itself or in a sitemap index. sedzinfo.github.io lists one index,
  its `sitemap.xml`, which a workflow there rebuilds every day, so a new site is checked
  once its sitemap is in it. Every page of each sitemap must answer; a page
  that fails is tried again 5 seconds later, and if it fails again the site is
  **BROKEN** and the page is listed with its HTTP status.
- **Apps**: the app each site links to with the *live app* button of its
  navigation bar (the `app` component with `aria-label: Open the live app` in its
  `_pkgdown.yml`), and any app address given. They are opened all at once in
  headless Chrome, which waits until Shiny has connected and drawn the first tab:
  **ok**, **ERRORS** (an output that failed, or an error notification),
  **CRASHED** (the gray screen), or **STILL BUSY** / **NOT STARTED** after 4
  minutes. An app asleep on Posit Connect Cloud is woken up, which takes a minute
  or two; an awake one is ready in seconds. The messages of `validate()`, such as
  *Pick a file first*, are shown but are not problems. Only the first tab is
  checked, as Shiny draws the others only when they are opened.

At the end it lists the problems; the exit code is 1 if there are any, so it can
run from cron. Opening an app wakes it, which counts towards its hours on Posit
Connect Cloud and shinyapps.io, so from cron once a day is plenty.

```bash
sites_check.sh --no-apps                                      # only the websites: seconds, no Chrome needed
sites_check.sh https://sedzinfo.shinyapps.io/golemworldbank/  # also an app no site links to
SITE=https://user.github.io/ sites_check.sh                   # someone else's sites
```

It never changes anything. Needs R with its `curl` and `chromote` packages, and
for the apps Chrome or Chromium (offered as `chromium` when missing).

## speed_disk.sh

```bash
speed_disk.sh                 # every drive
speed_disk.sh sda nvme0n1     # only these (the names lsblk shows)
speed_disk.sh --list          # only show the drives and how each would be tested
```

How fast each drive reads and writes, in MB/s, with the tests of CrystalDiskMark:
**SEQ1M Q8** (large files), **RND4K Q32** (many small reads and writes at once)
and **RND4K Q1** (one small read or write at a time: the slowest, and closest to
how fast a system disk feels). Works on a PC and on a Raspberry Pi (SD card, USB
drives, NVMe on a Pi 5).

- A drive with a mounted filesystem that has room is tested with a temporary file
  (`.speed_disk.<number>.tmp`) on its filesystem with the most free space, also
  inside LUKS or LVM: written, read, and deleted at the end, also on Ctrl+C. On a
  slow drive the file is written for at most 30 seconds, so it can be smaller than
  asked for.
- A drive with nothing mounted (another system's disk, BitLocker, a closed LUKS
  drive) is only read, straight from the drive, and its write column shows `-`.
  Nothing is ever written to a drive itself: fio runs there with `--readonly`.
- `--read-only` tests every drive that way, writing nothing at all.
- `--size 256M` makes the test file smaller (default `1G`), quicker on SD cards and
  USB sticks; `--time 10` runs each test longer (default 5 seconds).
- On a filesystem that cannot bypass the cache (some NTFS and exFAT drives, ZFS)
  the file is tested through the cache, emptied before each read; it says so, and
  the numbers are rougher.

It runs itself with sudo (it asks for the password), since reading a drive
directly and writing on `/` need root. Needs `fio`. A drive takes about half a
minute (6 tests of 5 seconds), one that is only read about 15 seconds.

## speed_lan.sh

```bash
speed_lan.sh user@host                 # 10 seconds each way, one connection
speed_lan.sh user@host --time 30       # seconds per test (default 10)
speed_lan.sh user@host --streams 4     # connections at once (default 1)
speed_lan.sh user@host --port 5202     # port of the iperf3 server (default 5201)
```

Upload and download speed to another machine, in Mbit/s, measured by `iperf3`: it
starts the iperf3 server on the other machine over ssh (so `user@host` can be an alias
in `~/.ssh/config`), runs a test each way and stops the server again. Unlike copying a
file with scp, only the network is measured: no disk, no ssh encryption. Gigabit
Ethernet gives about 940 Mbit/s. Needs `iperf3` on both machines (it offers to install
it here) and the port open on the other one.

## ssh_health_all.sh

```bash
ssh_health_all.sh                          # every machine of ~/.ssh/machines.txt
ssh_health_all.sh myhost.example.com pi    # only the machines named
ssh_health_all.sh --list ~/servers.txt     # another list
ssh_health_all.sh --strict                 # a yellow finding makes the exit code 1 too
```

One report on the health of every machine of `~/.ssh/machines.txt`, the list of
[`ssh_setup_keys.sh`](#ssh_setup_keyssh) (the same format, as for [`ssh_run_all.sh`](#ssh_run_allsh)),
or of the machines named (by host name, `user@host` or the line of the list). It only
reads: each machine gets one short read-only script over ssh, without `sudo`, which prints
what it finds, and nothing is changed or installed. The machines can be Linux Mint, Ubuntu,
Debian and Raspberry Pi OS. Up to 8 are asked at the same time. The logins must not ask for a
password (`ssh_setup_keys.sh` sets that up): a machine that asks is reported, not waited for,
and a machine that does not answer in 90 seconds is stopped.

The output is a table of all machines, with the problems colored (yellow: look at it, red:
act), then a part for each machine that has problems, then Summary:

```text
################################################################################
Machines
machine              status           up    load  RAM  disk  mount  reboot    updates  security  failed  looping  systemd  temp  power  ntp  shiny    apache
myhost.example.com   ok           12d 4h  0.30/4  25%   40%  /      no              0         0       0        0  running   45C  -      yes  -        running
pi.example.com:2222  9 problems    1d 3h  0.30/4  25%   40%  /      yes, 10d       30         2       2        1  stuck     83C  now    no   stopped  running
old.example.com      unreachable

################################################################################
pi.example.com:2222
  reboot required since 07/12/2026 (10 days), for: libc6 linux-image-6.1
  30 updates pending, 2 of them for security (from the last apt update)
  failed units: ssh-keygen.service foo.service
  failing and starting again: hostapd.service (48600 restarts)
  its start never finished, so no timer runs (log rotation, apt, cleanups): systemd waits for systemd-time-wait-sync.service
  temperature is 83 C
  power supply, now: under-voltage, throttled
  the clock is not synced (NTP)
  Shiny Server is not running (failed)

################################################################################
old.example.com
  cannot reach it: ssh: connect to host old.example.com port 22: Connection refused

################################################################################
Summary
Checked 3 machines
Healthy: myhost.example.com
Problems on: pi.example.com:2222
Could not check: old.example.com
```

A machine with only yellow findings shows in the table in yellow and is named in the Summary
(`Warnings on: ...`, in yellow), but it does not change the exit code unless `--strict` is given.

What it looks at, and the limits (yellow / red):

| Column | What | Yellow | Red |
|---|---|---|---|
| status | whether the machine could be reached | | no login, a password asked, an unknown or changed host key, no answer |
| up | uptime | | |
| load | 5 minute load / number of CPUs | per CPU 1 or more | 2 or more |
| RAM | used: what is not available | 90% | 95% |
| disk, mount | the fullest local filesystem (ext4, xfs, btrfs, vfat, ntfs, ...); the part for the machine lists every one over the limits | 90% | 95% |
| reboot | `/var/run/reboot-required`, since when, and the packages; without it (Raspberry Pi OS): the modules of the running kernel are gone from `/lib/modules` | required | required for 7 days or more (not known for the kernel check, so always yellow) |
| updates, security | pending updates, from a simulation of `apt-get dist-upgrade` | 20 or more | any security update |
| failed | failed systemd units | | any |
| looping | services that fail and start again and again: systemd started them again by itself 10 times or more a day since the boot, on average (its `NRestarts`), and they are still at it | | any |
| systemd | `systemctl is-system-running`: whether the start of the machine has finished; no timer runs until it has (log rotation, apt, cleanups) | still starting in the first 30 minutes after the boot; shutting down | not finished 30 minutes after the boot; maintenance (rescue) |
| temp | the hottest sensor | 70 C | 80 C |
| power | Raspberry Pi: `vcgencmd get_throttled`, now and since the boot | since the boot | now |
| ntp | is the clock synced (`timedatectl`) | not synced | |
| shiny, apache | where installed: running or not | starting | not running |

A `?` (grey) is something the machine could not tell, and a `-` is something it does not have
(a Pi has `power`, other machines do not; no Shiny Server installed). The update counts are
those of the last `apt update` of the machine: the script does not refresh them, as that needs
`sudo`. Where `update-notifier-common` is installed (Ubuntu, Linux Mint) the packages tell whether a
reboot is required. Raspberry Pi OS has no such file, so there the script checks whether the
modules of the running kernel are gone from `/lib/modules` (as after a kernel upgrade). The
column says `?` only where neither can tell. For `power` the
user on the Pi must be in the `video` group, as for `hw_watch.sh`. Only apt systems have update
counts.

A service that stops and starts again now and then, as some do by design, is not `looping`:
only 10 restarts a day or more count, as an average since the boot. A service that was mended
still shows until it is restarted by hand (`sudo systemctl restart`), which sets systemd's count
back to 0, as `sudo systemctl reset-failed` and a reboot do. A stopped service does not show.
A start that never finished leaves `systemctl is-system-running` at `starting`: no timer runs
until it finishes, so logs are not rotated and apt and the cleanups do not run. The part for
the machine names the jobs systemd waits for.

Options: `--list file` takes another list. `--strict` makes a yellow finding count for the exit
code too. The exit code is 1 when a machine cannot be reached or has a red problem (with
`--strict`, a yellow one too), so cron notices; yellow findings alone leave it 0. There is no
table of totals.

## ssh_run_all.sh

```bash
ssh_run_all.sh 'sudo apt update && sudo apt full-upgrade -y'   # update every machine
ssh_run_all.sh 'df -h /'                                       # free space everywhere
ssh_run_all.sh --parallel uptime                               # all at the same time
ssh_run_all.sh --list ~/servers.txt --yes 'sudo reboot'        # another list, without asking
ssh_run_all.sh --script setup/apt_upgrade_daily.sh             # a script of this computer
```

Runs a command, or a script of this computer, on every machine of `~/.ssh/machines.txt`, the list of
[`ssh_setup_keys.sh`](#ssh_setup_keyssh) (the same format; a machine listed twice
runs once; the same address behind two jump hosts is two machines). The options
come before the command. Put the command in single quotes whenever it has more than
plain words: without them, this computer's shell would handle `&&`, `;`, `|`, `$`,
`~`, `*`, `<`, `>` and quotes itself, before the machines get it (`ls ~/backups`
would send this computer's home folder, and `ls /var/log/*` its file names). It shows the command and the machines and asks
before running it, as a mistyped command would reach every machine at once
(`--yes` runs without asking, also where there is no terminal, such as cron).

`--script file` runs a script of this computer instead of a command: the script goes along
with the command, packed (gzip, then base64), so the machines need no copy of it, and bash
runs it there. The words after the file are the script's arguments, so `--script` comes last
among the options (`ssh_run_all.sh --parallel --script setup/apt_upgrade_daily.sh --check`).
Like a command, the script can ask you things when the machines run one after the other.

By default the machines run one after the other, each in a terminal of its own, so
the command can ask you things: the password of `sudo`, or apt asking about a
changed configuration file. With `--parallel` all machines run at the same time,
which is quicker for long updates, but nothing can be asked: a `sudo` that needs a
password fails with "a terminal is required", instead of waiting forever. What each
machine printed is shown under its name, followed by the result:

```text
demo@192.168.1.10:22
hello from pi4
  done in 0s
pwonly@192.168.1.11:22
pwonly@192.168.1.11: Permission denied (publickey,password).
  asks for a password: skipped (setup/ssh_setup_keys.sh sets up the key)
```

The logins must not ask for a password (that is what `ssh_setup_keys.sh` sets up); a
machine that asks is skipped. When ssh ends with its code for a failed login (255),
a second login without the command tells whether the machine could not be reached,
asks for a password, or the command itself ended with 255. What each machine printed
stays in `~/.cache/ssh_run_all/<user@host:port>.log` until the next run. The exit code
is 1 if the command failed on a machine, or a machine could not be reached or asked
for a password.

## ssh_setup_keys.sh

```bash
setup/ssh_setup_keys.sh                        # the machines in ~/.ssh/machines.txt
setup/ssh_setup_keys.sh ~/servers.txt          # or in another file
setup/ssh_setup_keys.sh --key ~/.ssh/id_rsa    # copies this key instead of the first one found
setup/ssh_setup_keys.sh --check                # only checks which machines need no password
```

Sets up passwordless SSH logins, with your key instead of a password, to every
machine of a list.

**The list** is `~/.ssh/machines.txt`, or the file you give. It is not a standard
file and nothing creates it: make it yourself with any text editor
(`nano ~/.ssh/machines.txt`, `xed`, `code`), and write one machine per line, as you
would type it. A complete example:

```text
# ~/.ssh/machines.txt: the machines ssh_setup_keys.sh sets up, one per line.
# Lines starting with # and empty lines are skipped.

# at home, by address or by name
ssh dimitrios@192.168.1.10
ssh pi@raspberrypi.local
dimitrios@192.168.1.11

# from outside, through the router: the port with -p (lowercase, not -P)
ssh dimitrios@myhost.example.com -p 5000
ssh dimitrios@myhost.example.com -p 1515

# a line copied from your notes, with a forward: the -L part is left out
ssh -L 8080:192.168.1.1:80 dimitrios@myhost.example.com -p 1500

# a machine with a Host entry in ~/.ssh/config (see below)
ssh pip0
```

Write `ssh` at the start or not, as you like, and use your own user names,
addresses and ports.

Empty lines and lines starting with `#` are skipped. ssh reads each line itself
(`ssh -G`), so your `~/.ssh/config` applies; a forward such as `-L` is not needed
for the key and is left out, and a second line for the same machine is skipped.
The port is `-p` (lowercase): with `-P 5000` (the port option of `scp`) ssh uses
port 22, and the script says so. To add a machine later, add its line and run the
script again: the machines that already work are left as they are.

With the machine in `~/.ssh/config`, the standard file of ssh, a line can be as
short as `ssh pip0`, and the same name works in `scp`, `rsync`, git and VS Code:

```text
Host pip0
    HostName myhost.example.com
    User dimitrios
    Port 5000
```

The list has no secrets: copy it (and `~/.ssh/config`) to your other computers,
but keep it out of public repositories such as this one, as it has your servers'
addresses. Run the script on each computer: each one has its own key, so a lost
laptop's key can be removed from the machines without affecting the others.
Never copy a private key between computers.

It uses the key you already have (`~/.ssh/id_ed25519`, `id_ecdsa` or `id_rsa`, in
that order), and creates one only when there is none, after asking; a key is never
replaced. For each machine it first tries to log in without a password, and leaves
the machine alone if that works. Otherwise `ssh-copy-id` copies your public key: it
asks for the machine's password once, adds the key only if it is not there yet (so
running the script again adds nothing twice), and creates `~/.ssh` there with the
permissions sshd requires if it is missing (`ssh_setup_keys.ps1` also sets them on
one that exists). Then it checks that the login works without a password:

```text
dimitrios@myhost.example.com:5000  (ssh dimitrios@myhost.example.com -p 5000)
  copying your key: ssh-copy-id asks for the password of dimitrios@myhost.example.com:5000 once
  logs in without a password now
```

A key with a passphrase is added to ssh-agent first (`ssh-add` asks for the
passphrase once), as otherwise every login would ask for it. A key given with
`--key` whose name ssh does not try by itself (such as `~/.ssh/pi_key`) works only
with `-i ~/.ssh/pi_key` on the machines' lines or an `IdentityFile` line in
`~/.ssh/config`. The exit code is 1 if a machine still asks for a password or cannot
be reached.

## tmux_setup.sh

```bash
setup/tmux_setup.sh             # asks first
setup/tmux_setup.sh --dry-run   # only shows what it would do
setup/tmux_setup.sh --yes       # without asking
```

Sets up tmux on a computer as this repository keeps it, in one go. It installs tmux, git
(which gets the plugins) and, where there is a desktop, the program tmux-yank copies to the
clipboard with (`xclip`, and `wl-clipboard` for a Wayland session). It puts the settings kept
in [`setup/tmux.conf`](setup/tmux.conf) in `~/.tmux.conf`, and gets the plugins these settings
list (TPM, tmux-sensible, tmux-resurrect, tmux-continuum and tmux-yank) from GitHub into
`~/.tmux/plugins`, as TPM would, without starting tmux. It first shows what it would do, and
asks:

```text
Comparing the tmux of this computer with ~/GitHub/shell_scripts/setup/tmux.conf

################################################################################
Programs
  tmux     (runs the sessions)                  installed
  git      (gets the plugins)                   installed
  xclip    (tmux-yank copies with it, X11)      installed
  wl-copy  (tmux-yank copies with it, Wayland)  installed

################################################################################
Settings
  ~/.tmux.conf is missing: it is made from ~/GitHub/shell_scripts/setup/tmux.conf

################################################################################
Plugins  (in ~/.tmux/plugins)
  tpm                missing: from tmux-plugins/tpm
  tmux-sensible      missing: from tmux-plugins/tmux-sensible
  tmux-resurrect     missing: from tmux-plugins/tmux-resurrect
  tmux-continuum     missing: from tmux-plugins/tmux-continuum
  tmux-yank          missing: from tmux-plugins/tmux-yank

Set up tmux as above? [y/N]:
```

A `~/.tmux.conf` that differs is shown as a diff, and kept next to it
(`~/.tmux.conf.2026-12-17_164300.bak`) before it is replaced; one that is a link (into a folder
of dotfiles, say) is left alone, and gets the plugins it lists. When there is also a
`~/.config/tmux/tmux.conf`, it stops there: tmux would read both files, and TPM would look for
the plugins in `~/.config/tmux/plugins`. Running it again changes nothing, and
`tmux_update_plugins.sh` updates the plugins. The sessions tmux-resurrect saved are not
copied, as they belong to the computer that saved them. When you change `~/.tmux.conf`, copy
it to `setup/tmux.conf` too, so that the next computer gets the change. In a tmux that is
running, `tmux source-file ~/.tmux.conf` loads the new settings and plugins. The exit code is
1 if a step failed.

## tmux_update_plugins.sh

```bash
tmux_update_plugins.sh             # repairs and updates every plugin, after asking
tmux_update_plugins.sh --yes       # without asking
tmux_update_plugins.sh --dry-run   # only shows what it would do
```

Updates the plugins that [TPM](https://github.com/tmux-plugins/tpm) installed in
`~/.tmux/plugins` (or, as TPM has it, in `~/.config/tmux/plugins` when there is a
`~/.config/tmux/tmux.conf`), without touching your configuration (`~/.tmux.conf`) or the
sessions tmux-resurrect saved; at the end it checks that the configuration files
are unchanged, byte for byte. First it repairs what copying the plugin folder
(from a backup, a USB stick or another computer) breaks: files that lost their
executable bit, so that tmux cannot run the plugin (`run '~/.tmux/plugins/tpm/tpm'`
then fails with "Permission denied" and no plugin loads), symlinks turned into
copies of what they pointed to, missing submodules, and files and folders anyone
could write to (also the plugins folder and `~/.tmux`: whoever can write there can
swap a plugin for their own). It tells these apart from edits of your own: a plugin
you changed, or with commits of yours in a submodule, is not updated, and a plugin
folder that is a link to one elsewhere is left alone. It first shows what it would
repair and update, and asks (`--yes` does not ask; `--dry-run` stops there, though
git still fetches what is new). Then it updates each plugin from GitHub, only forward, so commits of your own
are never lost, and checks that every script of the plugin can run: the files git
marks executable, also in its submodules, and the `*.tmux` files TPM runs:

```text
tmux-resurrect  (git@github.com:tmux-plugins/tmux-resurrect.git)
  repaired: 26 file permissions, 168 files and folders anyone could write to
  updated a2ddfb9 -> cff343c, 6 new commits
  can run: all 25 scripts
```

It also says when apt has a newer tmux and asks before installing it, and lists
the plugins of your configuration that are not installed (`setup/tmux_setup.sh` installs
them). In a running tmux,
`tmux source-file ~/.tmux.conf` loads the updated plugins. The exit code is 1 if a
plugin could not be updated or a script of it cannot run.

## Windows

The `.ps1` scripts do the same as the bash ones, with the same arguments and questions, in
Windows PowerShell 5.1 (part of Windows) or PowerShell 7. Run them from PowerShell:

```powershell
.\git\git_status_all.ps1 -NoFetch
.\setup\machine_leave.ps1 -Check
```

If Windows refuses to run scripts, allow the ones on this computer once:
`Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`.

What is different on Windows:

- The default folder is `Documents\GitHub`, where GitHub Desktop puts repositories, or
  `~\GitHub` if that does not exist. The folder question does not complete paths with Tab,
  but takes a path pasted with *Copy as path* (quotes and all).
- Switches are written the PowerShell way: `-NoFetch`, `-Check`, `-DryRun`, `-Strict`,
  `-AsCran`, `-Manual`, `-NoExamples`, `-To`, `-Skip`, `-Only`, `-List`, `-Size`, `-History`, `-Yes`, `-Time`, `-ReadOnly`,
  `-DeleteMerged`, `-ChangedOnly`, `-Text`, `-Labels`, `-Exact`, `-Word`, `-Count`,
  `-Missing`, `-Dark`, `-RunApp`,
  `-Universe`, `-Quality`, `-Folder`, `-From`, `-Ports`, `-Timeout`, `-Days`, `-Log`, `-Tolerance`, `-Formulas`,
  `-Limit`, `-NoReport`,
  `-Key`, `-Parallel`, `-Script`, `-Clean`, `-Accept`, `-NoApps`, `-Problems`, `-NoTest`, `-Test`, `-Apps`,
  `-Name` and `-HttpsPort` for `shiny_server_https.ps1`, `-Root` for `r_manifest_update_all.ps1`, `r_shiny_deploy_all.ps1` and `r_install_dependencies_all.ps1` (or `$env:ROOT`), and `-Site` for
  `sites_check.ps1` (or `$env:SITE`).
- The logs and working copies that the bash scripts keep in `~/.cache` go to
  `%LOCALAPPDATA%` (e.g. `%LOCALAPPDATA%\r_cmd_check_all`).
- Missing programs are installed with `winget install`, without asking; some of them make
  Windows ask for administrator approval. The same goes for the R packages a script itself
  needs, such as roxygen2 and pkgdown, which go into your R library. Without winget, the
  script only says what is missing. R is found where its installer put it, even though it is
  not on the PATH.
- Most bash scripts run in Git Bash too, but the `.ps1` ones are the ones for Windows. There the
  R scripts need the `bin` folder of R on the PATH, where its installer does not put it, or
  they stop with *Missing: Rscript*.
- `app_archive_install.sh` has no Windows version: there, programs come with an installer or
  through winget, which do the same. VS Code's user installer, for example, needs no
  administrator rights and keeps VS Code up to date.
- `ddns_check.ps1` asks the name servers with `Resolve-DnsName -Server`, the public address
  with `Invoke-RestMethod` and the ports with `System.Net.Sockets.TcpClient`, so it needs
  neither `dig` nor `curl`; only `-From` and the list need ssh (the OpenSSH Client, added as a
  Windows feature when missing, as `ssh_run_all.ps1` does). Windows answers a connection to a
  closed port only after about 2 seconds, so with `-Timeout 1` a closed port can show
  *no answer* instead of *refused*.
- `git_actions_all.ps1` asks GitHub about one repository at a time, so it is slower.
  `git_status_all.ps1`, `git_branches_all.ps1`, `git_pull_all.ps1` and `git_push_prepared_all.ps1` fetch
  8 at a time, as their bash versions do. When a fetch is tried again on its own, the Git
  Credential Manager and the ssh of Windows can ask in the window, but not Git's own ssh (the one
  git uses unless `core.sshCommand` names another) or git's own password prompt: that fetch
  fails again, and what git said is shown.
- `git_clone_all.ps1` needs only git, and clones over HTTPS, which git logs in to through the
  Git Credential Manager as GitHub Desktop does; `-Ssh` clones over SSH. For private
  repositories: `$env:GITHUB_TOKEN = 'ghp_...'; .\git\git_clone_all.ps1; Remove-Item Env:GITHUB_TOKEN`.
- `git_emails_all.ps1` reads its list from `$HOME\.config\shell_scripts\emails.txt`, reads
  Office files with .NET, so it needs no `unzip`, and installs `mutool` with winget
  (`ArtifexSoftware.mutool`) when a repository has a PDF.
- `history_dedup.sh` has no Windows version: it cleans the history of bash, and PowerShell keeps
  its own (PSReadLine's `ConsoleHost_history.txt`).
- `hw_disks.ps1` takes the numbers `Get-PhysicalDisk` shows instead of the names of lsblk
  (`Get-Disk` has the same numbers, but leaves out dynamic disks). It asks Windows
  (`Get-PhysicalDisk`, `Get-StorageReliabilityCounter`) for the health, temperature, hours, wear
  and uncorrected errors, with no sector counts and no self-test (shown as `-`); some drives
  give less without administrator. In a PowerShell window run as administrator it uses smartctl
  instead, installing it with winget when it is missing, and shows what the bash script shows.
- `hw_watch.ps1` shows the RAM, the CPU speed (above the base speed when it boosts) and load, and
  how busy each GPU is, by name, with the temperature, speed and memory of NVIDIA cards
  (`nvidia-smi`). Windows itself reports only the temperatures of its ACPI thermal zones and no
  fan speeds; while [LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor)
  runs (as administrator), it shows all of its temperatures and fans instead, as `lm-sensors`
  does on Linux. Below 3000 MB of available RAM it beeps.
- `lan_devices.ps1` has no arp-scan: it pings every address of the network at once and then
  reads the MACs from the ARP table of Windows (`Get-NetNeighbor`), so a device that does not
  answer pings is there too when Windows knows its MAC. The makers come from the list of the
  IEEE, downloaded once into `%LOCALAPPDATA%\lan_devices` and again after 30 days. Names
  that DNS does not have it asks the devices for itself, over mDNS (`name.local`) and LLMNR,
  as Windows has no Avahi. It needs no administrator; the options are `-Watch 60`,
  `-Log FILE` and `-Interface Wi-Fi`.
- `machine_leave.ps1` also deletes, after asking, the GitHub logins in the Windows Credential
  Manager (git's and GitHub Desktop's, which signs GitHub Desktop out), and looks for tokens
  in the PowerShell profiles and history, in R's files in `Documents` (R's `~` on Windows),
  and in user environment variables named like a token (`setx GITHUB_PAT ...`). It deletes a
  repository with `rd`, which does not follow the links (junctions) that `renv` makes to its
  package cache.
- `machine_new.sh` has no Windows version: it sets up Linux Mint.
- `path_add.ps1` adds the folders at the end of the PATH of your user (no administrator rights
  needed), keeping the other folders as they were, also those written with a name such as
  `%USERPROFILE%`. The window it runs in has it at once, and so do new windows; VS Code and the
  terminals it opened only once VS Code is started again. To undo it: in the Start menu,
  *Edit environment variables for your account*, then *Path*.
- `pdf_compress.ps1` installs mutool and Poppler with winget (`ArtifexSoftware.mutool`,
  `oschwartz10612.Poppler`), but not Ghostscript, which has no winget package: it says where to
  download it (ghostscript.com), and finds `gswin64c.exe` in `C:\Program Files\gs`.
- `pdf_fonts.ps1` and `pdf_info.ps1` install Poppler with winget (`oschwartz10612.Poppler`).
  These two and `pdf_comments.ps1` expand a wildcard such as `*.pdf` themselves (PowerShell does
  not expand it for a script), and take `--tsv` (and `pdf_fonts.ps1` `--strict`) as the bash
  scripts do. In Windows PowerShell 5.1, `>` writes UTF-16, so write a `--tsv` file with
  `| Out-File -Encoding utf8 fonts.tsv`. PowerShell takes `--` itself, so a file name that
  starts with a dash is written `./-odd.pdf`.
- `r_actions_all.ps1`, `r_pkgdown_all.ps1` and `r_universe_all.ps1` need neither curl nor
  jq, as PowerShell asks GitHub (and R-universe) itself. A token for one run:
  `$env:GITHUB_TOKEN = 'ghp_...'; .\r\r_actions_all.ps1; Remove-Item Env:GITHUB_TOKEN`.
- `r_cmd_check_all.ps1` (and so `git_push_prepared_all.ps1`) builds packages with C/C++ code
  only with Rtools installed; `-Manual` and `r_pdf_all.ps1` need LaTeX, which they install as
  MiKTeX.
- `r_document_all.ps1 -Check` links the big folders of its copy of a package with junctions,
  which need no administrator rights, copies the other files, and deletes the copy with `rd`.
- `r_install_all.ps1` installs a package with C/C++ code only with Rtools installed. While
  an R session (RStudio too) has loaded such a package, Windows does not let its DLL be
  replaced: close that session and run it again.
- `r_install_dependencies.ps1` has no system packages to install, as R packages for Windows come
  ready built; only a package with C/C++ code needs
  [Rtools](https://cran.r-project.org/bin/windows/Rtools/) to be installed from source.
- `shiny_server_install.ps1` and `shiny_server_https.ps1` set up only another machine, over
  ssh, as Shiny Server runs on Linux: each sends its `.sh` there and runs it, so it does the
  same, with the same questions. Put the machine in quotes when it has spaces
  (`shiny_server_install.ps1 'dimitrios@myhost.example.com -p 5000'`), or PowerShell takes `-p`
  for an option of its own. `shiny_server_https.ps1` takes `-Name` and `-HttpsPort`
  (`shiny_server_https.ps1 -Name myhost.example.com -HttpsPort 5003 'dimitrios@myhost.example.com -p 5000'`).
- `r_install_dependencies_all.ps1` installs only on a Linux machine, over ssh, as Windows has
  no apt and no Shiny Server: it reads the DESCRIPTION files here and sends the list there with
  `lib/r_dependencies_server.sh`. Put the machine in quotes when it has spaces
  (`r_install_dependencies_all.ps1 'dimitrios@myhost.example.com -p 5000'`); `-Apps` for the
  Shiny apps only.
- `r_shiny_deploy_all.ps1` uses the `ssh`, `scp` and `tar` of Windows, and sends the same
  `lib/shiny_deploy_server.sh` to the machine. Put the machine in quotes when it has spaces
  (`r_shiny_deploy_all.ps1 'dimitrios@myhost.example.com -p 5000'`); the apps are `-Only
  golemirt,golemcat`.
- `r_screenshots_all.ps1` opens the apps in Chrome, or in Edge when Chrome is not installed,
  and installs the R packages it needs into your R library, as `sites_check.ps1` does.
- `sites_check.ps1` installs the R packages it needs into your R library, and opens the apps
  in Microsoft Edge when Chrome is not installed.
- `speed_disk.ps1` names the drives by the numbers `Get-PhysicalDisk` shows (`speed_disk.ps1 0 1`;
  `Get-Disk` has the same numbers, but leaves out dynamic disks).
  fio is installed with winget (`fio.fio`), or by you from its
  [Windows installer](https://github.com/axboe/fio/releases). The test file
  goes in your temporary folder on the Windows drive and in a folder of its own on the others;
  reading a drive itself (a drive without a drive letter, a dynamic drive, whose volumes can span
  several drives, or `-ReadOnly`) needs PowerShell run as administrator, and without it that
  drive is skipped.
- `speed_lan.ps1` uses the OpenSSH client of Windows and installs iperf3 with winget
  (`ar51an.iPerf3`). The other machine has to run Linux: iperf3 on Windows cannot run as a
  background server.
- `hw_traffic.sh` has no Windows version: `speedometer` is a Linux program.
- `ssh_health_all.ps1` checks the same Linux machines with the OpenSSH client of Windows (added
  when missing, as `ssh_run_all.ps1` does), 8 at a time like the bash script (processes that
  write to files, so it needs no `-Parallel`). If Ctrl+C stops it, it stops the ssh processes
  and removes its temporary folder.
- `ssh_run_all.ps1` takes the command in quotes, as one argument (`ssh_run_all.ps1 'df -h /'`):
  PowerShell takes any beginning of an option's name for the option, so a `-y` of the command
  would be taken for `-Yes`; a command of several words without quotes, or `-Yes` written
  shorter, is refused. One machine after the other, what the command
  prints goes straight to the window, so that it can ask you things; only `-Parallel` keeps
  what each machine printed, in `%LOCALAPPDATA%\ssh_run_all` (with `_` for the `:` in the
  names, which Windows does not allow). `-Script file` runs a script of this computer, as
  `--script` does, without the `\r` of Windows line ends; its arguments come after the file
  (`ssh_run_all.ps1 -Script setup\apt_upgrade_daily.sh --remove`), and `-Script` written
  shorter is refused too. With `powershell -File`, PowerShell also takes a `--yes` meant for
  that script for `-Yes`; `ssh_run_all.ps1` then stops, without running anything. Start it with
  `-Command` instead, such as in the Task Scheduler:
  `powershell -Command "ssh_run_all.ps1 -Yes -Script file.sh --yes"`.
- `ssh_setup_keys.ps1` and `ssh_run_all.ps1` use the OpenSSH client of Windows 10 and 11
  (Settings > System > Optional features > OpenSSH Client), and the list in
  `%USERPROFILE%\.ssh\machines.txt` (`notepad $HOME\.ssh\machines.txt`). Windows has no
  `ssh-copy-id`, so `ssh_setup_keys.ps1` adds the key itself, the same way (only if it is
  missing, with the permissions sshd requires). The ssh-agent service is off on Windows until
  turned on, as administrator, which a key with a passphrase needs for logins without asking:
  `Get-Service ssh-agent | Set-Service -StartupType Automatic; Start-Service ssh-agent`.
- `tmux_setup.sh` and `tmux_update_plugins.sh` have no Windows version: tmux runs on Linux and
  macOS (and in WSL).
- `pdf_compare.ps1` pairs the files of two folders whatever the case of their names.

## Checks

On every push that changes a script, the workflow [`lint`](.github/workflows/lint.yml) checks
them on GitHub: ShellCheck reads the `.sh` files and Python the `.py` files, and those outside
`lib/` and `.github/` must be executable in git, so that they run by name on Linux; the `.ps1`
files must be plain ASCII, be read by Windows PowerShell 5.1, and pass PSScriptAnalyzer with the
settings in [`PSScriptAnalyzerSettings.psd1`](PSScriptAnalyzerSettings.psd1), which also say which of its
rules are left out and why. Warnings and errors fail the run; style notes do not. The same
checks on a computer, in this folder:

```bash
shellcheck -x --severity=warning $(git ls-files '*.sh')
git ls-files -s '*.sh' '*.py' ':!lib/' ':!.github/' | grep '^100644'    # the scripts that are not executable
```

```powershell
Invoke-ScriptAnalyzer -Path . -Recurse -Settings ./PSScriptAnalyzerSettings.psd1
git ls-files -s '*.sh' '*.py' ':!lib/' ':!.github/' | Select-String '^100644'    # the scripts that are not executable
```

On Windows, git adds a new `.sh` or `.py` as not executable. The hook
[`pre-commit`](.githooks/pre-commit) makes it executable at each commit, from GitHub Desktop
too. Each clone needs it turned on once, in this folder:
`git config core.hooksPath .githooks`.

When a script or this README changes, the workflow also runs
[`check_scripts.sh`](.github/check_scripts.sh), which reads the scripts and this README,
without running any of them, and checks the rules they follow: a `.sh` has a `.ps1` next to
it, unless its row says it has none, and a `.ps1` has its `.sh`; a `.py` runs on both and has
neither; each script has one row, in the table of its folder, and one section, which the row
links to; `--help` and `-?` show its help; the scripts in `git/`, `r/` and `pdf/` start with their prefix, and no two
scripts share a name. The links to headings and the lists at the top of this README must also
be right, and `path_add` must put every folder with scripts on the PATH, except `setup/`. On a
computer, in this folder: `bash .github/check_scripts.sh`.

## New computer

```bash
sudo apt install git                          # if git is not there yet
git clone git@github.com:sedzinfo/shell_scripts.git ~/GitHub/shell_scripts
~/GitHub/shell_scripts/setup/machine_new.sh   # programs, R, drivers, apps
~/GitHub/shell_scripts/setup/path_add.sh      # run the scripts by name from any folder
~/GitHub/shell_scripts/git/git_clone_all.sh   # download everything
git_pull_all.sh                               # later (new terminal): keep it up to date
```

On Windows, in PowerShell:

```powershell
git clone https://github.com/sedzinfo/shell_scripts.git "$HOME\Documents\GitHub\shell_scripts"
git -C "$HOME\Documents\GitHub\shell_scripts" config core.hooksPath .githooks  # new scripts executable in git
& "$HOME\Documents\GitHub\shell_scripts\setup\path_add.ps1"  # run them by name from any folder
& "$HOME\Documents\GitHub\shell_scripts\git\git_clone_all.ps1"  # download everything
git_pull_all.ps1                                                  # later (new window): keep it up to date
```
