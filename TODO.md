# TODO

## Next: the 8 scripts of 2026-12-17, on Windows

`r_universe_all`, `pdf_info`, `pdf_fonts`, `hw_disks`, `ssh_health_all`, `ddns_check` and
`xlsx_compare` ran in Windows PowerShell 5.1 on MS-7D86 on 2026-12-17, on real files and
machines, and `pdf_compress` on 2026-12-18. All 8 ran in PowerShell 7.7.1 too (2026-12-18),
with the same output and exit codes. Their sections below say what was not tried.

For whoever picks this up: the rules for these scripts are in `AGENTS.md`
of the sedzinfo repository (github.com/sedzinfo/sedzinfo, section shell_scripts), as this
repository has no `AGENTS.md` of its own. The checks that CI runs, and how to run them by hand,
are in the README section Checks. Set `SHELL_SCRIPTS_NO_PAUSE=1` (in PowerShell
`$env:SHELL_SCRIPTS_NO_PAUSE = '1'`) so that a script run by an agent does not wait for Enter.

- Decide the questions in the sections of `r_universe_all` (a 404), `ddns_check` (a name server
  that does not answer) and `ssh_health_all` (the `SSH_HEALTH_ROOT` test hook). For
  `r_universe_all`, also whether `git check-attr` is a good enough test for Git LFS: unlike
  `git lfs ls-files`, it cannot see a file that matches the LFS pattern but was committed as a
  normal file.
- Choices made without asking, to change if they are wrong: `pdf_compress` keeps a copy only
  when it is at least 10% smaller; with `--universe`, `r_universe_all` leaves out the packages
  of the universe that are not in the folder; `hw_disks.sh` does not run itself again with sudo.

## apt_upgrade_daily and ssh_run_all --script (2026-12-18)

- `setup/apt_upgrade_daily.sh` is still 100644 in git, so a clone on Linux cannot run it by
  name, and the lint workflow fails. GitHub Desktop drops a change of mode when it commits (as
  in 5b1b8b7), so it takes a commit from PowerShell. This one commits the mode alone, also
  while the file has other changes:
  `git update-index --cacheinfo "100755,$(git rev-parse HEAD:setup/apt_upgrade_daily.sh),setup/apt_upgrade_daily.sh"; git commit -m "Make apt_upgrade_daily.sh executable"`
- The timer is on the five Raspberry Pis (.17 to .21) since 2026-12-18. Left: both Mint machines
  (gigabyte and Z390M), from a terminal, as sudo asks for a password there (on 2026-12-18 it got
  none, and nothing changed): `ssh_run_all.ps1 -Script setup\apt_upgrade_daily.sh` (a machine
  that has the timer says so and stays as it is). linaro asks nothing: its Debian 10 comes only
  from archive.debian.org, so the script says it gets no more updates and changes nothing there.
- The first real runs are on 2026-12-19, between 04:00 and 05:00. Check them then:
  `ssh_health_all.ps1 192.168.2.17 192.168.2.18 192.168.2.19 192.168.2.20 192.168.2.21` shows a
  run that failed, and `journalctl -u apt-dist-upgrade` on a machine shows what it did.
- On .20 the timer was put in before the fix for systemd 257 (2026-12-18), so systemd says of
  every unit there that it "changed on disk", until its next reload or restart. It does no harm;
  `sudo systemctl daemon-reload` ends it (sudo asks for a password there).
- The check for a release that gets no more updates (2026-12-18): `--check` on all 8 machines
  (linaro alone gets the message), a run without a terminal and `--remove` on linaro (both
  exit 0, nothing changed), and the test of the hosts with made-up sources (archive.debian.org
  with a port or a user, `archive.raspberrypi.com` and `archive.ubuntu.com`, which are current,
  a `mirror+file:` source, none at all). Not tried: a machine that has the timer when its
  release ends (the message then says that `--remove` takes it away).
- Tried on .21 (Raspberry Pi OS, Debian 12), through `ssh_run_all.sh` in Git Bash and
  `ssh_run_all.ps1` in Windows PowerShell 5.1 and PowerShell 7: put in, run again unchanged, a
  unit file changed by hand, the timer turned off by hand, `--check`, `--remove`, no terminal
  without `--yes`, and the questions answered through a terminal. Turning the timer on was
  changed after that, for systemd 257, and tried on .17 and .21 in the same ways, and with a
  unit file deleted by hand. The commands of a run passed `apt-get -s` with all their options
  on .21 and linaro (apt 1.8 there ignores the lock option it does not know), and
  `systemd-analyze verify`. A sudo that asks for a password was tried on .20. Not tried: a real
  nightly run, Linux Mint (only `--check`), and the message for a last run that failed.
- `ssh_run_all --script` was tried with a test script on .17 and .19, in Git Bash, 5.1 and 7,
  one machine after the other and with `--parallel`: arguments with spaces, quotes, `$HOME`
  and `*` arrive as typed, a script with Windows line ends runs, and its exit code counts.
- Choices made without asking, to change if they are wrong: 04:00, at a random moment in the
  hour after; the name of the units, apt-dist-upgrade (Debian's own apt-daily-upgrade is too
  alike); no restart after an update that needs one (`ssh_health_all` shows it); no banner and
  no Summary, as the script prints a few lines under the banner `ssh_run_all` gives each
  machine; and "with `ssh_run_all.ps1`" in the Windows column of the README, as there is no
  `apt_upgrade_daily.ps1`. For a release that gets no more updates: only the hosts
  archive.debian.org and old-releases.ubuntu.com count, and only when every source is one of
  them; exit code 0, as nothing failed, so `ssh_run_all` counts that machine as succeeded.

## linaro (192.168.2.24, ASUS Tinker Board, Debian 10)

Found on 2026-12-18, while trying `apt_upgrade_daily` there. Its start had not finished since
the boot (no timer ran there after 2025-09-15), as `systemd-time-wait-sync.service` waited for
a clock sync that it does not notice with ntpd: it is disabled now, and the start finished the
same day (`systemctl is-system-running`: degraded, from the failed units).

The ASUS cloud agents (`aiccagent.service` and `dmprovider.service`, from the package
`aiccagent`) are stopped and disabled since 2026-12-18: `DMClientFeatureProvider` watched every
folder of `/`, `/proc` included, until it had all but a few of the 8192 inotify watches that
root may have, so systemd could not watch its own units (a `daemon-reload` left three path units
failed). A higher limit would not have helped, as it takes a watch for every folder (34,500
and more). The agents were not registered with ASUS (no `Data.dat`, no connection out), used
16 hours of CPU in 42 days, and announced themselves on the network (mDNS). Root now holds about
200 watches, and a `daemon-reload` is safe again. To turn them on again:
`sudo systemctl enable --now dmprovider aiccagent`.

Also on 2026-12-18, `hostapd` (enabled without `/etc/hostapd/hostapd.conf`, it started again
every 2 seconds, 1.6 million times in 42 days, and filled the logs with 26 GB) and the 5 units
that failed at every boot were fixed: `hostapd`, `voltage-detect` (a desktop notice on low
voltage, with no D-Bus session as root) and `smartd` (no disk to watch on the eMMC) disabled;
`adbd` (USB debugging, could not bind `ff580000.usb`) masked, as `rockchip.sh` makes its
`/etc/rcS.d` link again at every boot; line 165 of `/etc/init.d/rockchip.sh`
(`service adbd.sh start`) commented out by the user; `/boot/display/dp` made, as `/etc/rc.local`
(`sh -e`) stopped at its `touch` there. linaro then had no failed unit
(`is-system-running`: running). Left:

- At the next boot, check `systemctl --failed`: `rc.local` will then run what it never ran
  before, `rk_wifi_init /dev/ttyS0`, `rm /dev/rfkill`, the LXDE repair and `ssh-keygen -A`.
- logrotate made the two big files `syslog.1` (14 GB) and `daemon.log.1` (12 GB); it compresses
  them at its next turns (syslog daily, daemon.log weekly), so `/var/log` (29 GB) should be
  small by 2026-12-26. Check then.
- To decide: `sudo apt purge aiccagent` would take the agents away for good, with their GUI,
  which still starts in the desktop session (`/etc/xdg/autostart/aiccAgentGUI.desktop`, a tray
  icon) from a folder anyone may write to (`/usr/share/AiccAgentClient/AiccAgentGUI`, mode 777).
- Debian 10 comes from archive.debian.org, which gets no updates, for security neither
  (`apt_upgrade_daily` leaves linaro out for that). The way out is a newer system: an upgrade
  in place is risky on ASUS's image with its own 4.4 kernel, and a new install loses what is set
  up there (`/home/linaro/radiation/test8.py` runs as root). For the user to decide.

## gigabyte and Z390M (Linux Mint)

- Both are `degraded` since their last boot (2026-12-18), so `ssh_health_all` shows them red,
  and a nightly update that failed there would stand out less. `casper-md5check` failed on both:
  it checks the medium the system was installed from. The other is Chrome Remote Desktop: on
  gigabyte for `dimirios`, a user that does not exist (a typo in the name of the unit), on Z390M
  for `dimitrios`, with exit code 1. Decide which of them to disable (sudo asks for a password).

## Waiting for Enter after a double-click

- Added 2026-12-15 (`lib/helpers.sh`, `lib/helpers.ps1`). On Linux it ran in gnome-terminal
  windows opened the way Nemo's *Run in Terminal* opens them, but not yet from a real
  double-click in Nemo.
- On Windows it works in Windows PowerShell 5.1 (*Run with PowerShell*, 2026-12-15). Not tried
  in PowerShell 7.
- `hw_traffic.sh` was not tried, as speedometer is not installed on this PC: if speedometer
  ends normally on Ctrl+C, its window waits for Enter.

## Windows

- All the `.ps1` scripts were checked on MS-7D86 in Windows PowerShell 5.1 (2026-12-15). Not
  tried there: PowerShell 7 (installed 2026-12-18), but for the 8 new scripts, `ssh_run_all`,
  `ssh_health_all`, `git_status_all`, `git_actions_all`, `git_push_prepared_all`,
  `r_manifest_check_all`, `r_pkgdown_stale_all`, `r_pkgdown_all`, `r_article_caches_stale_all`,
  `r_prepare_all` (`-Only pkgdown`), `r_install_dependencies_all` (`-Check`), `setup/path_add`
  and `speed_disk -List`; a real run
  of `speed_disk.ps1` (no fio, only a stand-in for it), of `speed_lan.ps1` (no machine has
  iperf3) and of the scripts that change a machine (only their `-Check`); and installing a
  program with winget, but for mutool (`pdf_compress`) and smartmontools (`hw_disks`,
  2026-12-18): of the others only that winget has them.
- `speed_disk.ps1` takes its drives from `Get-PhysicalDisk` since 2026-12-18, as `hw_disks.ps1`
  does, so it now sees the two Intel SSDs of MS-7D86 (drives 0 and 1): they are dynamic disks,
  which `Get-Disk` leaves out. A dynamic drive has no volume of its own, so it is only read,
  straight from the drive. Only `-List` ran (5.1 and 7); a real run on them needs fio and
  PowerShell run as administrator.
- The second try of a fetch that needed a password, a passphrase or a new host key (in
  `Invoke-FetchAll`) cannot ask with Git's own ssh, which git uses here, nor at git's own
  password prompt: they reach the window only when git's errors go to it, and the script reads
  them (2026-12-18, tried in a hidden console; so did the `2> $null` before). The Git Credential
  Manager and the ssh of Windows ask. Decide whether the errors of the second try should go to
  the window instead (the message would then show there, not under the repository's banner), or
  whether `core.sshCommand` should name the ssh of Windows.
- `pdf_comments.ps1` (mutool 1.28.5) and `pdf_compare.ps1` (`-Text` too) ran on MS-7D86 in
  Windows PowerShell 5.1 and PowerShell 7 (2026-12-18), Greek names and text included, with the
  same output as their bash versions in Git Bash. Not tried: `pdf_compare.ps1` with a real typst
  (a stand-in was used), with the Poppler of winget (MiKTeX's was used) and with a linked PDF.
- `git_branches_all.ps1`, `git_emails_all.ps1`, `pdf_grep.ps1`, `r_screenshots_all.ps1` and
  `rstudio_setup.ps1` (2026-12-17) have run only in PowerShell 7 on Linux, with the same output
  as their bash versions. Not tried on Windows: Windows PowerShell 5.1; Greek text in its
  console (`pdf_grep.ps1` sets it to UTF-8 while it runs); Git for Windows' paths, which decide
  which folders are worktrees of one repository (`git_branches_all`); the Unicode tables of the
  .NET Framework, which take the accents off in `pdf_grep` and may differ from perl's for rare
  letters; Office files read with .NET (`git_emails_all`); Edge instead of Chrome, and
  `processx` stopping an app and its Rscript there (`r_screenshots_all`); and
  `%APPDATA%\RStudio` (`rstudio_setup`).

## The table at the end

- Added 2026-12-16 (`totals` in `lib/helpers.sh`, `Write-Totals` in `lib/helpers.ps1`). Not run
  for real with it yet: `machine_new.sh` as a whole, `ssh_setup_keys` on a machine that still
  asks for a password, and `r_shiny_deploy_all` and `r_install_dependencies_all` where sudo is
  needed.
- In `r_prepare_all`, `pkgdown` shows as failed, and the exit code is 1, when none of the packages
  named has a `_pkgdown.yml`; so does `document` when none has roxygen comments. Nothing went
  wrong then: `r_pkgdown_all` and `r_document_all` end with 1 when they find nothing to do. All the
  packages have both now. Decide whether those two should count them as "nothing done" instead.

## The bash scripts in Git Bash

- On Windows the `.ps1` versions are the ones to use; these notes matter only for running the
  `.sh` ones there. The R installer does not put R's `bin` folder on the PATH, so in Git Bash
  the R scripts stop with "Missing: Rscript" until it is added (the `.ps1` versions find R
  themselves).
- `r_screenshots_all.sh` and `sites_check.sh` have not run as a whole in Git Bash: only the
  `Rscript -e` lines that were made one line on 2026-12-18.
- `r_install_dependencies.sh` (fixed 2026-12-18) gave the same output in Git Bash as the `.ps1`,
  on a package, a package with a missing dependency and a folder of `.R` files, up to the
  question before installing; on Linux (gigabyte) the same output as before. Not tried: an
  install from Git Bash, and macOS, where it now leaves out the compilers and the system
  packages too.

## tmux_setup

- Its installing of programs with apt was tried only with a stand-in for sudo, on a test home
  folder (2026-12-17); it was not run on a new computer, nor in a Wayland session.

## rstudio_setup

- `setup/rstudio/` has only `rstudio-prefs.json`: this computer has no keybindings, snippets,
  themes or dictionary words of its own (2026-12-17). Add them when there are some.
- A setting changed in RStudio reaches the repository only by hand. Decide whether a `--save`
  that copies the shared keys back is wanted.
- A read-only `rstudio-prefs.json` is replaced (after a backup, keeping its permissions).
  Decide whether it should be left alone, as a link is.
- Git for Windows may check the files of `setup/rstudio/` out with CRLF line ends, and then
  every file looks changed next to a copy made on Linux. A `.gitattributes` line
  (`setup/rstudio/** text eol=lf`) would prevent it.

## git_branches_all

- `--delete-merged` has run only in test repositories (2026-12-17), never in a real one.
- A fetch that fails stops the deleting in that repository; `--no-fetch` does not. Decide
  whether it should.
- `fetch_all` / `Invoke-FetchAll` take no git options, so the script sets `fetch.prune`
  through `GIT_CONFIG_COUNT` (git 2.31 or newer). An argument for git options would be plainer.
- The titles of `totals` / `Write-Totals` are fixed, so the deleted branches show as
  *succeeded* and the kept ones as *nothing done*.
- A branch merged with *Squash and merge* or *Rebase and merge* is never found merged; that
  would take the GitHub API, or comparing patches (`git cherry`).

## git_emails_all

- `~/.config/shell_scripts/emails.txt` does not exist yet, so on `~/GitHub` only the output
  without it was seen (2026-12-17).
- Not found: an address that Word splits into two runs inside a `.docx` (the XML is read as it
  is), text in a PDF that is only an image (no OCR), and addresses in UTF-16 text files, which
  count as binary.
- Only `git@github.com`, `git@gitlab.com` and `git@bitbucket.org` are left out as logins.
  Decide whether `git@` of any other host (Codeberg, Azure DevOps) should be too.
- It takes about 14 s for 24 repositories (the `.ps1` 22 s), one after the other;
  `in_parallel` could look at several at a time.

## pdf_grep

- Ligatures and the like (NFKD, 2026-12-17): the two reviews of the change were stopped before
  they finished. Done: 23 cases and 73 edge cases gave the same output in both twins (one
  difference the edge-case review saw, `-c ﬆ`, did not happen when run by hand), and old
  against new on the 293 BoC reports differed in one report only, where a rater typed «έχω»
  with the accent as a separate character («ε΄χω»), which is now found, as intended. Not done:
  old against new timing, the `.ps1` on the real reports, and the review's written findings.
- A phrase that the page breaks over two lines is not found, as each line is searched alone.
- `|` separates patterns, so a `|` itself cannot be searched for. Decide whether that needs an
  option.
- Files are read one at a time: the 293 final BoC reports took 22 s with the `.sh` and 111 s
  with the `.ps1` (2026-12-17). `in_parallel` could read 8 at a time, and the `.ps1` is the one
  that needs it.
- `pdf_grep.ps1` cannot take `--` (PowerShell takes it itself), and a wrong option ends with
  PowerShell's exit code 1, not 2.

## pdf_compare

- The lines of `--text` come from `pdftotext -layout`: on a page with columns or a table, a
  line holds the cells of a whole row, so a change in one cell shows the whole row removed and
  added.
- `--text` lines up the lines of a changed part only up to 1,000,000 pairs (about 100 MB in
  bash); a longer part is shown all removed, then all added. Say if the limit should be
  another number. `pdf_compare.ps1` takes memory for the whole page, so a page with a long
  unchanged start can use more there.

## r_screenshots_all

- Run on copies of golemcat and golemirt only (2026-12-17). Not run on golemcrypto (it needs
  `COINMARKETCAP_APIKEY`), golemenviro (its `run_app()` has an argument without a default,
  `prometheus_url`, so it stops with "did not start"), golemworldbank, golemeurostat and
  golemstockindices (they download data).
- An app whose `run_app()` needs an argument cannot start: there is no option to pass one.
- An app with no navigation bar (a single page) is skipped and gets no picture. Decide whether
  it should get one desktop and one phone picture of the page as it is.
- Only the visible part of the page is saved, so a long phone page is cut. Decide whether a
  `--full` option that saves the whole page is wanted.
- A tab that stays busy is waited for 240 s the first time and 60 s after that. Say if the
  first wait should be shorter.

## pdf_info

- `pdf_info.ps1` ran in Windows PowerShell 5.1 with the pdfinfo of MiKTeX (2026-12-17), Greek
  file names too. Not tried on Windows: Greek titles, an encrypted PDF, and the pdfinfo of the
  Poppler that winget installs (it may word "Encrypted:" or the dates differently).
- It does not count comments or form fields: pdfinfo only says whether there is a form.
  Counting them needs mutool and a JavaScript program, as in `pdf_comments`. Decide whether it
  is worth a second program.

## pdf_fonts

- `pdf_fonts.ps1` ran in Windows PowerShell 5.1 with the pdffonts of MiKTeX (2026-12-17). Not
  tried on Windows: the pdffonts of the Poppler that winget installs (its table could have
  other columns).
- A font counts as searchable when it has a ToUnicode map or a plain Latin encoding (WinAnsi,
  MacRoman, Standard, MacExpert, PDFDoc). A font with a `Custom` encoding and no map (often a
  Type 1 symbol font) shows as not searchable, which can be too strict. Decide.
- A font written straight into a page, not as an object of its own, shows `[none]` in the last
  column of pdffonts instead of two numbers, and both versions then say "unexpected output of
  pdffonts" (2026-12-18, with a hand-made PDF; real ones rarely have such a font). The patterns
  in `read_fonts` and `Read-Fonts` could accept `[none]` there.

## pdf_comments

- In the table of `--tsv`, a tab in the author or the text of a comment stays a tab, so that row
  gets a column too many (2026-12-18). The table is made by the JavaScript program, the same in
  the `.sh` and the `.ps1`: it could turn tabs into spaces, as it does with line breaks.

## pdf_compress

- `pdf_compress.ps1` ran in Windows PowerShell 5.1 (2026-12-18) with Ghostscript 10.08.1 and
  the mutool 1.28.5 of winget, on 8 PDFs, a Greek name and a broken file among them. Not tried:
  the Poppler of winget (the pdfinfo of MiKTeX was used), and the question before a copy is
  replaced, in a real terminal.
- Not tried on a scanned PDF (only images), an encrypted PDF or a tagged (accessible) one.
  Ghostscript drops the tags of an accessible PDF, and the script does not check for them.

## xlsx_compare

- `xlsx_compare.ps1` ran in Windows PowerShell 5.1 (2026-12-17), with Greek file and sheet
  names, and installed openxlsx2 itself. Not tried: R installed by winget, chart sheets and
  `.xlsm` files.
- With two folders, an earlier `NAME_compare.xlsx` that lies in one of them counts as a
  workbook ("Only in after"). `pdf_compress` leaves its own copies out. Decide.
- Only `.xlsx` files are compared, not `.xlsm` or `.xls`. Decide whether they should be.
- `pdf_compare` and `xlsx_compare` repeat about 100 lines of the same logic: two files or two
  folders paired by name, the name of the output, the question for an output that exists, and
  the lists of files on one side only. A helper in lib could take the extension and the output
  name.

## hw_disks

- Tested with stand-ins for `smartctl`, `sudo` and `lsblk` (smartctl 7.x JSON of a healthy and
  a worn NVMe drive, a SATA SSD, a failing HDD, SMART FAILED, a USB drive that needs `-d sat`,
  an SD card), and on this PC without root, through udisks (2026-12-17). Not tried: real
  smartctl output as root (sudo needs a password here), a real SD card, a real USB drive that
  needs `-d sat`, and a drive with real problems. The NVMe self-test keys come from smartctl's
  documentation, not from a drive.
- `hw_disks.ps1` ran as administrator on 2026-12-18 (5.1 and 7, with the same table): it
  installed smartctl 7.5 with winget, and the table agrees with smartctl's own answers for the 2
  SATA SSDs, 3 hard disks and 2 NVMe drives of MS-7D86. Not tried on Windows: `-Strict` with
  real counters, and a drive with real problems.
- A drive that hangs was tried only with a stand-in for smartctl (2026-12-18): `hw_disks.ps1`
  goes on after 60 seconds and shows `unread`. With that change (d7cdb7b) the script has not run
  as administrator on the real drives yet: run it once in a PowerShell window run as
  administrator, and check that the table is as before. In `hw_disks.sh`, `timeout` waits for
  smartctl to end, so one that the kernel holds could still hold the script. Not tried.
- The two Intel 520 SSDs of MS-7D86 show 946,165 and 946,117 hours, which is 108 years: the
  drives themselves count wrong, as Windows reads the same numbers (2026-12-18). Decide whether
  hours that cannot be true should show `-`.
- Without administrator, smartctl reads the 7 fixed drives of MS-7D86 too: hours, sector counts
  and the wear of the NVMe drives; only the self-test log of a SATA drive was missing
  (2026-12-18). `hw_disks.ps1` asks Windows there, which gives less. Decide whether it should
  use smartctl there too.
- Windows' own counters, which the table shows as administrator only when smartctl cannot be
  installed, have the same hours and temperatures, but no hours for the NVMe drives, and a wear
  of 0 for them, where smartctl reads 2% and 3% (2026-12-18). Decide whether to show that wear.
- Without administrator, Windows calls a USB stick "Healthy", so it shows `PASSED`, though
  smartctl finds no SMART on it as administrator (2026-12-18). Decide whether USB drives should
  show `unread` there.
- The wear of a SATA SSD whose wear attribute smartctl does not name shows `-` (this PC's
  KIOXIA EXCERIA; its attribute 169 is probably the life left). Decide whether to read it by
  model.

## ssh_health_all

- `ssh_health_all.ps1` ran in Windows PowerShell 5.1 on the 8 machines of the list, Raspberry
  Pis among them (2026-12-17, 25 s); `ssh_health_all.sh` gave the same table in Git Bash
  (2026-12-18, 54 s). Not tried: machines that cannot be reached, ask for a password or have an
  unknown host key.
- The columns `looping` and `systemd` (2026-12-18) ran on the 8 machines in Git Bash, 5.1 and 7,
  with the same table (linaro's hostapd looping, systemd 241 to 257). The judging of made-up
  answers gave the same in all three: a start stuck with and without the jobs it waits for,
  one still starting before and at 30 minutes, maintenance, stopping, no systemd, nothing
  known, and the limits of restarts at less than a day, 2 days and 11.5 days of uptime. The
  `awk` that leaves out failed and stopped services was tried on made-up `systemctl show`
  output. Not tried for real: a stuck start (no machine has one now), maintenance, stopping.
- Choices made without asking, to change if they are wrong: the names `looping` and
  `systemd`; 10 restarts a day as the limit (an average since the boot, as systemd's count
  `NRestarts` runs from the boot or the last start by hand); 30 minutes before a start counts
  as stuck; `degraded` shown without a color, as the `failed` column already says why. The
  table is now 18 columns, about 170 characters wide with the real machines; to see whether
  that is too wide for the terminals it runs in.
- On Raspberry Pi OS a reboot is taken as due when the modules of the running kernel are gone
  from `/lib/modules`. Not tried on a real Pi: if a kernel upgrade there keeps the old modules
  until `apt autoremove`, the check misses the reboot.
- `SSH_HEALTH_ROOT`, in the script sent to the machines, exists only for the tests (it stands
  for `/`); it is empty in real use.
- The reading of the list of machines (`ssh -G`, the labels, the duplicates) is copied in
  `ssh_run_all`, `ssh_health_all`, `ddns_check` and `setup/ssh_setup_keys`, bash and
  PowerShell. The lib move of 2026-12-17 took only `parse_line` (see Copies of the lib
  helpers): `ssh_health_all` and `ddns_check` read the list for different things, so a
  `read_machines` in lib would have to allow for both.

## ddns_check

- `ddns_check.ps1` ran in Windows PowerShell 5.1 (2026-12-17) with the real name, `-Ports`,
  `-From` a real machine, and a name that does not exist. Not tried on Windows:
  `Resolve-DnsName` in a Windows in another language (it tells a "does not exist" answer from a
  timeout by the error message), a name server that does not answer, and adding the OpenSSH
  Client. `ddns_check.sh` was not tried with a real `--from` machine.
- A name server that does not answer counts as a problem. Decide whether that is too strict
  for cron (a server down for a minute), and whether cron should run it.

## r_universe_all

- `r_universe_all.ps1` ran in Windows PowerShell 5.1 (2026-12-17), with every package current.
  Not tried there: a package that is behind (the time of a commit read from the API is a date
  in 7 and text in 5.1), `git check-attr --stdin` with non-ASCII file names, and
  `git ls-remote` without a time limit.
- The failure paths (a failed build, a job with an ERROR, a package in the registry but not
  built, a universe that cannot be read) were tried with stand-in answers; the only real failed
  build was geotargets, in the rOpenSci universe.
- The API does not say whether a build failed after `* DONE` (on R-universe's side): the script
  guesses from "no job has an error" and shows the link. Decide whether it should fetch the
  log, which needs the GitHub API.
- A repository with several packages shows all of them as behind when any of them changes.
  Decide whether only the commits that touch the folder of a package should count.
- A 404 for a universe (seen once, while R-universe was rebuilding) shows as "No R-universe for
  the owner" and is not tried again. Decide whether it should be.

## r_prepare_all

- Its install step is its own copy of `r_install_all`, with less in it (2026-12-18): a package
  in two folders is installed twice, and the last one wins; `R CMD INSTALL` gets no `-l`, so
  there is no other library when R's first one cannot be written to; and a failure for a
  missing package gets no hint to `r_install_dependencies`. Its other steps run the script of
  this folder that does them: this one could run `r_install_all.sh` too.

## Copies of the lib helpers

- On 2026-12-17 these moved into lib from the new scripts: `pad`, `cell` / `Write-Cell`,
  `join_list` / `Join-List`, `is_number` / `Test-Number`, `pdf_names` / `Get-PdfNames`,
  `parse_line` / `ConvertFrom-MachineLine`, and in PowerShell `Join-Name` and `Get-FullPath`.
  Older scripts still have their own copies. Each could use lib's, after a before/after run
  shows that its output does not change:
  - `parse_line`: `ssh_run_all.sh`, `setup/ssh_setup_keys.sh`, `setup/shiny_server_install.sh`,
    `setup/shiny_server_https.sh`, `r/r_install_dependencies_all.sh`, `r/r_shiny_deploy_all.sh`
  - `ConvertFrom-MachineLine`: `ssh_run_all.ps1`, `setup/ssh_setup_keys.ps1`
  - `join_list`: `r/r_actions_all.sh`; `pad`: `git/git_emails_all.sh`; `Join-Name` and
    `Get-FullPath`: `pdf/pdf_compare.ps1`
  - `Expand-Wildcard` (in lib since 2026-12-18, for `pdf_comments.ps1`): `pdf/pdf_info.ps1`,
    `pdf/pdf_fonts.ps1` and `pdf/pdf_compress.ps1` (lib's keeps the slash as it was typed;
    `pdf_info.ps1` always writes `\`, `pdf_fonts.ps1` always `/`)
- Still copied, with no version in lib: `ConvertTo-Argument` and `Resolve-Machine` (in
  `ssh_run_all.ps1`, `ssh_health_all.ps1` and `setup/ssh_setup_keys.ps1`) and `Start-Program`
  (in `ssh_run_all.ps1` and `ssh_health_all.ps1`). `ddns_check.ps1` and `lan_devices.ps1` each
  build their own runspace pool: an `Invoke-Parallel` in lib, the counterpart of `in_parallel`,
  could serve both.
- `branch_of` / `Get-Branch` (the branch, read without `--short`) is copied in `git_pull_all`,
  `git_push_all` and `git_push_prepared_all`, bash and PowerShell (2026-12-18). It could move
  into lib, which takes the copy of `git_push_prepared_all` out: decide.
- The packing of a script for ssh (gzip, then base64, without the `\r`) is copied in
  `setup/shiny_server_install`, `setup/shiny_server_https`, `r_install_dependencies_all`,
  `r_shiny_deploy_all` and, since 2026-12-18, `ssh_run_all`, bash and PowerShell
  (`ssh_health_all` packs with base64 only). `shiny_server_install.sh` and
  `shiny_server_https.sh` cannot load lib, as they run on the machine too.
- PowerShell has no counterpart in lib of `ask_folder` and of `package_files` /
  `package_name` / `wanted` (2026-12-18): 24 `.ps1` files ask for the folder with a loop of
  their own, and 11 search for the DESCRIPTION files with code of their own. These are the
  lines the scripts repeat most; two functions in `lib/helpers.ps1` could take them.
- Also copied (2026-12-18): `Install-Missing`, the same 23 lines in `git_clone_all.ps1` and
  `r_actions_all.ps1` (the counterpart of `check_packages`, which lib has for bash only);
  `Protect-Argument` and `Read-Output` in `ssh_run_all.ps1` and `setup/ssh_setup_keys.ps1`;
  `Get-PageCount` in `pdf_compare.ps1` and `pdf_compress.ps1`; `Split-Nul` in
  `git_emails_all.ps1` and `git_large_files_all.ps1`; `uses_lfs` in `git_large_files_all.sh`
  and `r_universe_all.sh` (two versions). A size in bytes is written by 11 functions of their
  own, not all in the same way: `Format-Size` and `Format-Bytes` in six `.ps1` files, and
  `mb`, `size`, `gb`, `human` and `size_text` in five `.sh` files (`size` in units of 1000,
  as git lfs writes them).
- `pdf_names` also gives a link to a folder whose name ends in `.pdf`, which `Get-PdfNames`
  leaves out (2026-12-18). `pdf_compare.sh` leaves it out itself (`! -xtype d`); `pdf_info.sh`
  and `pdf_fonts.sh` do not. With that test in `pdf_names`, all would.

## r_install_dependencies

- For a package with no dependencies at all, `r_install_dependencies.sh` cannot work out the
  system packages: pak stops with "`refs` must be a character vector without `NA`, but it is
  NULL", and the script says "System packages: not known" (seen with a test package,
  2026-12-16). Real packages have dependencies, so this only matters for an empty one.

## Fewer scripts

- There are 54 scripts, and it is hard to tell them apart (2026-12-17). The README's table
  "Which script does what" lists them, and each one answers `--help` (`-?` on Windows).
  Decide whether these become options of another script, which would leave 51:
  - `r_manifest_check_all` as `r_manifest_update_all --check`, the way `--check` means
    "only shows what it would do" in the other scripts.
  - `r_pkgdown_stale_all` as `r_pkgdown_all --stale`, which would build only the sites
    that are out of date.
  - `git_push_all` as an option of `git_push_prepared_all` that skips the preparing and the
    check (2026-12-18). 54 of the substantial lines of `git_push_all.sh` are in
    `git_push_prepared_all.sh` too, and for commits that change no R package
    `git_push_prepared_all` already pushes as `git_push_all` does. The option would keep the
    one thing only `git_push_all` does: push a repository whose packages have uncommitted
    changes.
- `shiny_server_install` and `shiny_server_https` send themselves over ssh, and their `.ps1`
  versions only send the `.sh` there (2026-12-18). `ssh_run_all --script` does the same for
  `apt_upgrade_daily`, but it cannot pick one machine of the list (`ssh_health_all` can, by
  name). With that, both could run the way `apt_upgrade_daily` does, without ssh code of
  their own and without the two `.ps1` files.
- `git_actions_all` and `r_actions_all` both read GitHub Actions: the first lists every
  workflow of every repository, the second only the build and check of each R package.

## r_article_caches_stale_all

- knitr keeps the cache of a chunk that was renamed or deleted, and the script dates a cache by
  its oldest file (2026-12-18). For a cache without a record it then compares from too early a
  date, so it can call an article stale that is not, which is then built again for nothing. In
  rwf only `FUNCTIONS_STATISTICAL` has such files, of two chunks whose names were respelled.

## r_pkgdown_stale_all

- The sites that GitHub builds (rghcard, rsnp) are read from their pkgdown workflow since
  2026-12-15. A failed or running run, a workflow with no successful run or no runs, and
  a workflow GitHub does not have were tried only with made-up answers from GitHub, as
  none happened for real.
- A site that is committed but not pushed shows as "up to date", though GitHub still shows the
  old one: "not pushed" is said only when `docs/` is not committed.

## shiny_server_install

- `--check` has run on all 8 machines of `~/.ssh/machines.txt`, and a real install from apt
  on the Pi 5 (192.168.2.17, 2026-12-13: welcome page, `hello` and `rmd` sample apps work).
  Not run yet: a PC install from Posit's `.deb` (Z390M; sudo asks for a password there, so
  run it from a terminal), and gigabyte, where Posit's 1.5.26 would take the place of
  Ubuntu's 1.5.20 package. Check afterwards that gigabyte's `shiny-server.conf` (its
  `site_dir` is `/opt/shiny-server/samples/sample-apps`, left over from an earlier Posit
  install) and the apps are still there.

## shiny_server_https

- Only `--check` has run (both versions, on gigabyte and the Pi 5, 2026-12-13). The Apache
  site it writes was tried in a throwaway Apache on gigabyte, on ports 18080 and 18443, in
  front of the real Shiny Server: the redirect, Let's Encrypt's check files, https and
  websockets work, and the tailnet address still reaches Shiny Server. Not run for real yet,
  so no certificate has been requested.
- gigabyte (`--name pip0.crabdance.com --https-port 5003`, machine
  `dimitrios@pip0.crabdance.com -p 5000`): the router (192.168.1.1) forwards 5003 to 443 and
  5004 to 80, but not port 80 itself, which Let's Encrypt needs. The public port 80 got no
  reply from this PC, which is on another network, on 2026-12-13 (nothing reached gigabyte) and
  on 2026-12-18 (5004 answered then). Add a forward of port 80 to 192.168.1.3, port 80.
  gigabyte's router loops back (gigabyte reaches its own public :5004), so the script's "port
  80" line shows when it works. sudo asks for a password there, so run it from a terminal.
- After the run on gigabyte: the old site `shiny` (`<VirtualHost *:80 *:5003>`) is turned
  off, so `http://<gigabyte>:5003/` on the local network stops going to Shiny Server. The
  `Listen 5003` in `/etc/apache2/ports.conf` was only for that site: remove it if nothing
  else uses it.

## r_shiny_deploy_all

- Run for real on gigabyte (2026-12-13, 19:27 and 20:30): the 7 apps were copied and
  `eurostat` and `shinycssloaders` installed. At 20:45, 6 apps answered with 200 at
  `http://100.100.242.66/<app>/`; golemcrypto answered with 500 (see the next item). Not
  tried on a Pi, where `/srv/shiny-server` belongs to root and the copy goes through sudo.
- golemcrypto fails on the server: `run_app()` calls `set_api_key()`, which stops without
  `COINMARKETCAP_APIKEY`. `.Renviron` is not copied, and its `app.R` reads
  `~/GitHub/golemcrypto/.Renviron`, which the user `shiny` does not have. Decide how the key
  gets there: for example, a `.Renviron` in the app's folder, readable by `shiny` (R reads
  the one in the folder it starts in).
- It installs the packages the apps need with `install.packages()` in
  `lib/shiny_deploy_server.sh`, without the system packages (apt) they need (2026-12-18).
  `r_install_dependencies_all --apps` installs the same list (Imports and Depends of the apps,
  and pkgload) into the same library, with them, through `lib/r_dependencies_server.sh` and
  pak. Decide whether the deploy should install through that part too, so that there is one
  way to do it.

## r_install_dependencies_all

- Only `--check` has run (both versions, 2026-12-13): on gigabyte, 94 packages for all
  repositories, 11 missing, and `libglpk-dev`; on the Pi 5 with `--apps`, 17 missing and 4
  system packages. Not run yet: a real install.
- On a Raspberry Pi it compiles every package from CRAN. Debian has many of them ready
  built in apt (`r-cran-<name>`, as `shiny_server_install.sh` uses), which would take
  minutes instead of hours, but they are older versions, in `/usr/lib/R/site-library`.
- Repositories that are not R packages (vignettes, analyses) are not read, so the packages
  only their `.R`/`.qmd` files load are not installed for all users.
