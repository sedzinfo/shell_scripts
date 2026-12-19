# TODO

For whoever picks this up: the rules for these scripts are in `AGENTS.md`
of the sedzinfo repository (github.com/sedzinfo/sedzinfo, section shell_scripts), as this
repository has no `AGENTS.md` of its own. The checks that CI runs, and how to run them by hand,
are in the README section Checks. Set `SHELL_SCRIPTS_NO_PAUSE=1` (in PowerShell
`$env:SHELL_SCRIPTS_NO_PAUSE = '1'`) so that a script run by an agent does not wait for Enter.

## The lint workflow

- It fails since 2026-12-19: ShellCheck on names that `lib/helpers.sh` used for arrays and the
  scripts use for numbers, PSScriptAnalyzer on two lines. Both are corrected, and
  PSScriptAnalyzer finds nothing on MS-7D86, but ShellCheck is not there: look at the run after
  the next push.

## apt_upgrade_daily and ssh_run_all --script (2026-12-18)

- The timer is on the five Raspberry Pis (.17 to .21) since 2026-12-18. Left: both Mint machines
  (gigabyte and Z390M), from a terminal, as sudo asks for a password there (on 2026-12-18 it got
  none, and nothing changed): `ssh_run_all.ps1 -Script setup\apt_upgrade_daily.sh` (a machine
  that has the timer says so and stays as it is). linaro asks nothing: its Debian 10 comes only
  from archive.debian.org, so the script says it gets no more updates and changes nothing there.
- The first nightly runs (2026-12-19) succeeded on the five Pis, but there was nothing to
  upgrade. Not seen yet: a nightly run that installs updates (`journalctl -u apt-dist-upgrade`
  on a machine shows what it did).
- On .20 the timer was put in before the fix for systemd 257 (2026-12-18), so systemd says of
  every unit there that it "changed on disk", until its next reload or restart. It does no harm;
  `sudo systemctl daemon-reload` ends it (sudo asks for a password there).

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
- `hw_traffic.sh` was not tried, as speedometer is not installed on this PC: if speedometer
  ends normally on Ctrl+C, its window waits for Enter.

## Windows

- Not run for real on Windows yet: `speed_disk.ps1` (only with a stand-in for fio, whose
  installer asks for an administrator), `speed_lan.ps1` (none of the Linux machines has iperf3),
  the scripts that change a machine (only their `-Check`), a PDF given as a symbolic link (only
  an administrator can make one), and installing with winget anything but mutool, typst, Poppler
  and smartmontools, or the OpenSSH Client as a Windows feature.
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

## The table at the end

- Added 2026-12-16 (`totals` in `lib/helpers.sh`, `Write-Totals` in `lib/helpers.ps1`). Not run
  for real with it yet: `machine_new.sh` as a whole, `ssh_setup_keys` on a machine that still
  asks for a password, and `r_shiny_deploy_all` and `r_install_dependencies_all` where sudo is
  needed.
- In `r_prepare_all`, `pkgdown` shows as failed, and the exit code is 1, when none of the packages
  named has a `_pkgdown.yml`; so does `document` when none has roxygen comments. Nothing went
  wrong then: `r_pkgdown_all` and `r_document_all` end with 1 when they find nothing to do. All the
  packages have both now. Decide whether those two should count them as "nothing done" instead.

## tmux_setup

- Its installing of programs with apt was tried only with a stand-in for sudo, on a test home
  folder (2026-12-17); it was not run on a new computer, nor in a Wayland session.

## rstudio_setup

- A setting changed in RStudio reaches the repository only by hand. Decide whether a `--save`
  that copies the shared keys back is wanted.
- A read-only `rstudio-prefs.json` is replaced (after a backup, keeping its permissions).
  Decide whether it should be left alone, as a link is.

## git_branches_all

- `--delete-merged` has run only in test repositories (2026-12-17), never in a real one.
- A fetch that fails stops the deleting in that repository; `--no-fetch` does not. Decide
  whether it should.

## git_emails_all

- `~/.config/shell_scripts/emails.txt` does not exist yet, so on `~/GitHub` only the output
  without it was seen (2026-12-17).
- Only `git@github.com`, `git@gitlab.com` and `git@bitbucket.org` are left out as logins.
  Decide whether `git@` of any other host (Codeberg, Azure DevOps) should be too.

## pdf_grep

- `|` separates patterns, so a `|` itself cannot be searched for. Decide whether that needs an
  option.

## pdf_compare

- `--text` lines up the lines of a changed part only up to 1,000,000 pairs (about 100 MB in
  bash); a longer part is shown all removed, then all added. Say if the limit should be
  another number. `pdf_compare.ps1` takes memory for the whole page, so a page with a long
  unchanged start can use more there.

## r_screenshots_all

- An app with no navigation bar (a single page) is skipped and gets no picture. Decide whether
  it should get one desktop and one phone picture of the page as it is.
- Only the visible part of the page is saved, so a long phone page is cut. Decide whether a
  `--full` option that saves the whole page is wanted.
- A tab that stays busy is waited for 240 s the first time and 60 s after that. Say if the
  first wait should be shorter.

## pdf_info

- It does not count comments or form fields: pdfinfo only says whether there is a form.
  Counting them needs mutool and a JavaScript program, as in `pdf_comments`. Decide whether it
  is worth a second program.

## pdf_fonts

- A font counts as searchable when it has a ToUnicode map or a plain Latin encoding (WinAnsi,
  MacRoman, Standard, MacExpert, PDFDoc). A font with a `Custom` encoding and no map (often a
  Type 1 symbol font) shows as not searchable, which can be too strict. Decide.

## pdf_compress

- Ghostscript 10.02.1 (Ubuntu 24.04, as on gigabyte) writes rubbish after the title, author and
  creator of a PDF that is encrypted with AES-256, and the checks do not compare them. 10.08.1
  does not (2026-12-19).

## xlsx_compare

- With two folders, an earlier `NAME_compare.xlsx` that lies in one of them counts as a
  workbook ("Only in after"). `pdf_compress` leaves its own copies out. Decide.
- Of two folders only the `.xlsx` files are compared, not `.xlsm` or `.xls` (two `.xlsm` files
  given by name work). Decide whether they should be.

## hw_disks

- Tested with stand-ins for `smartctl`, `sudo` and `lsblk` (smartctl 7.x JSON of a healthy and
  a worn NVMe drive, a SATA SSD, a failing HDD, SMART FAILED, a USB drive that needs `-d sat`,
  an SD card), and on this PC without root, through udisks (2026-12-17). Not tried: real
  smartctl output as root (sudo needs a password here), a real SD card, a real USB drive that
  needs `-d sat`, and a drive with real problems. The NVMe self-test keys come from smartctl's
  documentation, not from a drive.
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

- On Raspberry Pi OS a reboot is taken as due when the modules of the running kernel are gone
  from `/lib/modules`. Not tried on a real Pi: if a kernel upgrade there keeps the old modules
  until `apt autoremove`, the check misses the reboot.
- `SSH_HEALTH_ROOT`, in the script sent to the machines, exists only for the tests (it stands
  for `/`); it is empty in real use.

## ddns_check

- A name server that does not answer counts as a problem. Decide whether that is too strict
  for cron (a server down for a minute), and whether cron should run it.

## r_universe_all

- A package counts as using Git LFS when a `.gitattributes` sends a file of it to the `lfs`
  filter. Unlike `git lfs ls-files`, that cannot see a file that matches the pattern but was
  committed as a normal file. Decide whether it is good enough.
- The API does not say whether a build failed after `* DONE` (on R-universe's side): the script
  guesses from "no job has an error" and shows the link. Decide whether it should fetch the
  log, which needs the GitHub API.
- A repository with several packages shows all of them as behind when any of them changes.
  Decide whether only the commits that touch the folder of a package should count.
- A 404 for a universe (seen once, while R-universe was rebuilding) shows as "No R-universe for
  the owner" and is not tried again. Decide whether it should be.

## Copies of the lib helpers

- `branch_of` / `Get-Branch` (the branch, read without `--short`) is copied in `git_pull_all`
  and `git_push_prepared_all`, bash and PowerShell (2026-12-18). It could move
  into lib, which takes the copy of `git_push_prepared_all` out: decide.

## Fewer scripts

- `shiny_server_install` and `shiny_server_https` send themselves over ssh, and their `.ps1`
  versions only send the `.sh` there (2026-12-18). `ssh_run_all --script` does the same for
  `apt_upgrade_daily`, but it cannot pick one machine of the list (`ssh_health_all` can, by
  name). With that, both could run the way `apt_upgrade_daily` does, without ssh code of
  their own and without the two `.ps1` files.
- `git_actions_all` and `r_actions_all` both read GitHub Actions: the first lists every
  workflow of every repository, the second only the build and check of each R package.

## r_article_caches_stale_all

- The caches in rwf have their record under the script's old name, `r_article_caches.txt`, which
  the script no longer reads, so it compares them through git (2026-12-19). The next `--clean`
  or `--accept` writes them under the new name; the old files can then be deleted.

## shiny_server_install

- `--check` has run on all 8 machines of `~/.ssh/machines.txt`, and a real install from apt
  on the Pi 5 (192.168.2.17, 2026-12-13: welcome page, `hello` and `rmd` sample apps work).
  Not run yet: a PC install from Posit's `.deb` (Z390M; sudo asks for a password there, so
  run it from a terminal), and gigabyte, where Posit's 1.5.26 would take the place of
  Ubuntu's 1.5.20 package. Check afterwards that gigabyte's `shiny-server.conf` (its
  `site_dir` is `/opt/shiny-server/samples/sample-apps`, left over from an earlier Posit
  install) and the apps are still there.

## r_shiny_deploy_all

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
