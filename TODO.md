# TODO

For whoever picks this up: the rules for these scripts are in `AGENTS.md`
of the sedzinfo repository (github.com/sedzinfo/sedzinfo, section shell_scripts), as this
repository has no `AGENTS.md` of its own. The checks that CI runs, and how to run them by hand,
are in the README section Checks. Set `SHELL_SCRIPTS_NO_PAUSE=1` (in PowerShell
`$env:SHELL_SCRIPTS_NO_PAUSE = '1'`) so that a script run by an agent does not wait for Enter.

## Waiting for Enter after a double-click

- Added 2026-12-15 (`lib/helpers.sh`, `lib/helpers.ps1`). On Linux it ran in gnome-terminal
  windows opened the way Nemo's *Run in Terminal* opens them, but not yet from a real
  double-click in Nemo.
- `hw_traffic.sh` was not tried, as speedometer is not installed on this PC: if speedometer
  ends normally on Ctrl+C, its window waits for Enter.

## Windows

- Not run for real on Windows yet: `speed_lan.ps1` (none of the Linux machines has iperf3),
  the scripts that change a machine (only their `-Check`), a PDF given as a symbolic link (only
  an administrator can make one), and installing with winget anything but mutool, typst, Poppler
  and smartmontools, or the OpenSSH Client as a Windows feature.
- `speed_disk.ps1` ran for real on 2026-12-21, in 5.1 and 7, on the drives that get a test file
  (C:, E:, F: and the USB stick H: of MS-7D86). Not run yet: reading a drive itself, which needs
  PowerShell run as administrator: the two Intel SSDs (drives 0 and 1, dynamic disks, which it
  sees since it takes its drives from `Get-PhysicalDisk`, as `hw_disks.ps1` does) and drives 3
  and 5, which have no drive letter.
- The second try of a fetch that needed a password, a passphrase or a new host key (in
  `Invoke-FetchAll`) cannot ask with Git's own ssh, which git uses here, nor at git's own
  password prompt: they reach the window only when git's errors go to it, and the script reads
  them (2026-12-18, tried in a hidden console; so did the `2> $null` before). The Git Credential
  Manager and the ssh of Windows ask. Decide whether the errors of the second try should go to
  the window instead (the message would then show there, not under the repository's banner), or
  whether `core.sshCommand` should name the ssh of Windows.

## speed_disk

- A speed under 0.05 MB/s shows as `0.0`, in both versions, as the random writes of a cheap USB
  stick did (2026-12-21): it reads as if nothing was written. Decide whether such speeds should
  show two decimals (`0.02`).

## app_archive_install

- Added 2026-12-21, for Linux only. It has run only with a stand-in home folder (install,
  install again with a `data/` folder, a file of the same name in `~/.local/bin`, `--remove`),
  not yet in a real one.

## The table at the end

- Added 2026-12-16 (`totals` in `lib/helpers.sh`, `Write-Totals` in `lib/helpers.ps1`). Not run
  for real with it yet: `machine_new.sh` as a whole, `ssh_setup_keys` on a machine that still
  asks for a password, and `r_shiny_deploy_all` and `r_install_dependencies_all` where sudo is
  needed.

## tmux_setup

- Its installing of programs with apt was tried only with a stand-in for sudo, on a test home
  folder (2026-12-17); it was not run on a new computer, nor in a Wayland session.

## git_branches_all

- `--delete-merged` has run only in test repositories (2026-12-17), never in a real one.

## git_emails_all

- `~/.config/shell_scripts/emails.txt` does not exist yet, so on `~/GitHub` only the output
  without it was seen (2026-12-17).
- Only `git@github.com`, `git@gitlab.com` and `git@bitbucket.org` are left out as logins.
  Decide whether `git@` of any other host (Codeberg, Azure DevOps) should be too.

## r_screenshots_all

- An app with no navigation bar (a single page) is skipped and gets no picture. Decide whether
  it should get one desktop and one phone picture of the page as it is.
- Only the visible part of the page is saved, so a long phone page is cut. Decide whether a
  `--full` option that saves the whole page is wanted.
- A tab that stays busy is waited for 240 s the first time and 60 s after that. Say if the
  first wait should be shorter.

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

## ddns_history

- Added 2026-12-30. It ran only with test logs and a stand-in for ssh (bash, PowerShell 5.1 and
  7), not yet on a real machine, nor with mawk, the awk of Z390M.
- `monitor/ddns_history.sh` is not executable in git, so the `lint` workflow fails. GitHub
  Desktop drops a change of mode, and so does `git commit` on Windows when it is given the name
  of the file. Commit it from PowerShell, in this folder, with these two commands as they are:
  `git update-index --chmod=+x monitor/ddns_history.sh; git commit -m "Make ddns_history.sh executable"`
- The FreeDNS logs of gigabyte and Z390M are in `/tmp`, so each restart deletes them. Decide
  whether their crontabs should write them somewhere else (then `--log` names the file).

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

## Executable .sh files

- GitHub Desktop commits every new or renamed `.sh` as not executable, so `lint` fails until
  that is fixed from a terminal: 7 of its 15 failed runs up to 2026-12-30. A pre-commit hook of
  one line would set the mode in git by itself. It worked in a scratch clone, with plain git
  committing the way GitHub Desktop does, but was not tried with GitHub Desktop. Decide whether
  to add it.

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

## shiny_server_install

- `--check` has run on all 8 machines of `~/.ssh/machines.txt`, and a real install from apt
  on the Pi 5 (192.168.2.17, 2026-12-13: welcome page, `hello` and `rmd` sample apps work).
  Not run yet: a PC install from Posit's `.deb` (Z390M; sudo asks for a password there, so
  run it from a terminal), and gigabyte, where Posit's 1.5.27 would take the place of
  Ubuntu's 1.5.20 package, and typst 0.15.1 would go in (its `--check`, 2026-12-26). Check
  afterwards that gigabyte's `shiny-server.conf` (its `site_dir` is
  `/opt/shiny-server/samples/sample-apps`, left over from an earlier Posit install) and the
  apps are still there.

## r_shiny_deploy_all

- Since 2026-12-19 it installs missing packages through `lib/r_dependencies_server.sh`, as
  `r_install_dependencies_all` does. Not run for real yet: a deploy that installs a package.
- **No app starts on Z390M** (Shiny Server 1.5.26, R 4.6.2): the logs the deploy showed on
  2026-12-26 point at the shared library `/usr/local/lib/R/site-library`, the only one the
  user `shiny` sees besides R's own. It has pkgload 1.5.0 next to rlang 1.3.0, and every golem
  app stops in `pkgload::load_all()` with "`ns_registry_env()` is defunct" (gigabyte, where the
  apps start, has pkgload 1.5.3 and the same rlang). It lacks memoise, so the launcher fails
  when it draws its page. 216 of its packages were built under R 4.5.2. Your own library there
  has pkgload 1.5.3 and memoise, which is why the apps started when run as you. Update that
  library with sudo (`update.packages(lib.loc = "/usr/local/lib/R/site-library", ask = FALSE,
  checkBuilt = TRUE)`), install memoise into it, then open the launcher. Since 6cac54e the
  deploy itself should find these problems (pkgload broken, memoise missing, packages built
  under R 4.5) and offer to reinstall them: run it to Z390M from a terminal, then `--test`.
  That would also be the first real deploy that installs packages.

## r_pkgdown_all

- On 2026-12-20 it ran while `r_install_all` was updating packages. golemstockindices,
  golemworldbank and irtempirical failed with "there is no package called 'ragg'", because R
  moves a package aside while it installs its new version. Decide whether `r_pkgdown_all`, and
  the other scripts that load packages, such as `r_document_all` and `r_pdf_all`, should wait or
  stop with a message while an R library has a `00LOCK-` folder or `r_install_all` runs.

## r_install_dependencies_all

- Only `--check` has run: on gigabyte on 2026-12-26 (`.ps1`), 95 packages for all
  repositories, 300 with what they need, 11 missing, `clock` that does not load ("undefined
  symbol: SET_GROWABLE_BIT") and `libglpk-dev`; on the Pi 5 with `--apps` (both versions,
  2026-12-13), 17 missing and 4 system packages. Not run yet: a real install, which would also
  fix gigabyte (sudo asks for the password there, so from a terminal).
- On a Raspberry Pi it compiles every package from CRAN. Debian has many of them ready
  built in apt (`r-cran-<name>`, as `shiny_server_install.sh` uses), which would take
  minutes instead of hours, but they are older versions, in `/usr/lib/R/site-library`.
