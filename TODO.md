# TODO

## Next: the 8 scripts of 2026-12-17, on Windows

`r_universe_all`, `pdf_info`, `pdf_fonts`, `pdf_compress`, `hw_disks`, `ssh_health_all`,
`ddns_check` and `xlsx_compare` were written, reviewed and linted on Linux; their `.ps1` ran only
in PowerShell 7 on Linux, with stand-ins for the Windows parts. Their sections below say what
was not tried.

For whoever picks this up: the rules for these scripts are in `AGENTS.md`
of the sedzinfo repository (github.com/sedzinfo/sedzinfo, section shell_scripts), as this
repository has no `AGENTS.md` of its own. The checks that CI runs, and how to run them by hand,
are in the README section Checks. Set `SHELL_SCRIPTS_NO_PAUSE=1` (in PowerShell
`$env:SHELL_SCRIPTS_NO_PAUSE = '1'`) so that a script run by an agent does not wait for Enter.

- Run each `.ps1` in Windows PowerShell 5.1 and in PowerShell 7 on real files and machines:
  - `pdf\pdf_info.ps1 *.pdf` and `pdf\pdf_fonts.ps1 --strict *.pdf` on a folder of real PDFs,
    Greek file names too
  - `pdf\pdf_compress.ps1 -Folder small *.pdf`: install Ghostscript from ghostscript.com first
    (winget has no Ghostscript package)
  - `monitor\hw_disks.ps1`, then again in a window run as administrator (it installs smartctl
    with winget), and `-Strict`. `-Strict` replaced `--strict` there on 2026-12-17 and was not
    tried with a drive that has only warnings (the stand-ins have none)
  - `monitor\ddns_check.ps1` with the DDNS name, and with `-Ports`
  - `monitor\ssh_health_all.ps1`, which needs `~\.ssh\machines.txt`
  - `r\r_universe_all.ps1` in `Documents\GitHub`
  - `xlsx\xlsx_compare.ps1 a.xlsx b.xlsx`, which needs R and openxlsx2
- After the push, check that the `lint` workflow passes: it parses the `.ps1` in Windows
  PowerShell 5.1, which Linux cannot.
- Decide:
  - `pdf_page_size`: keep it or delete it, now that `pdf_info` shows the same (Fewer scripts).
  - `pdf_fonts.ps1`: a file name that starts with a dash needs `./` (PowerShell takes `--` for
    itself). Files with no fonts (scans) do not count for the list of fonts that only some
    files use. `--tsv` gives no row for a file with no fonts, so a spreadsheet cannot tell it
    from a file that was not read.
  - `xlsx_compare`: the question before replacing a report that exists comes for each pair,
    after comparing, so a folder can ask several times. The other way: compare everything
    first, then ask once.
  - The questions in the sections of `r_universe_all` (a 404), `ddns_check` (a name server
    that does not answer), `ssh_health_all` (the `SSH_HEALTH_ROOT` test hook) and `hw_disks`
    (a time limit for smartctl in the `.ps1`). For `r_universe_all`, also whether
    `git check-attr` is a good enough test for Git LFS: unlike `git lfs ls-files`, it cannot
    see a file that matches the LFS pattern but was committed as a normal file.
- Choices made without asking, to change if they are wrong: yellow findings leave the exit code
  0 unless `--strict` (`hw_disks`, `ssh_health_all`, `r_universe_all`, `pdf_fonts`), red ones
  make it 1, and exit 2 is never used; `pdf_compress` keeps a copy only when it is at least 10%
  smaller; with `--universe`, `r_universe_all` leaves out the packages of the universe that are
  not in the folder; `hw_disks.sh` does not run itself again with sudo.

## CI

- The workflow `lint` uses `actions/checkout@v4`, which needs Node.js 20. GitHub has
  deprecated that version and warns about it in every run; `v5` uses Node.js 24.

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
  tried there: PowerShell 7, which is not installed; a real run of `speed_disk.ps1` (no fio,
  only a stand-in for it), of `speed_lan.ps1` (no machine has iperf3) and of the scripts that
  change a machine (only their `-Check`); and installing a program with winget (only that
  winget has the eight packages the scripts ask for).
- `git_pull_all.ps1` and `git_push_all.ps1` still fetch one repository at a time; their bash
  versions fetch 8 at a time. `Invoke-FetchAll` in `lib/helpers.ps1` could do it for them, as
  `fetch_all` does for the bash scripts.
- `pdf_comments.ps1` and `pdf_compare.ps1` (2026-12-17) have run only in PowerShell 7 on Linux,
  with mutool 1.23. Not tried on Windows: Windows PowerShell 5.1, Greek file names and text in
  its console, and the programs winget installs: typst, poppler, and mutool 1.28, whose
  JavaScript may differ from that of 1.23.
- `git_branches_all.ps1`, `git_emails_all.ps1`, `pdf_grep.ps1`, `r_screenshots_all.ps1`,
  `rstudio_setup.ps1` and `pdf_compare.ps1 -Text` (2026-12-17) have run only in PowerShell 7 on
  Linux, with the same output as their bash versions. Not tried on Windows: Windows PowerShell
  5.1; Greek text in its console (`pdf_compare.ps1` and `pdf_grep.ps1` set it to UTF-8 while
  they run); Git for Windows' paths, which decide which folders are worktrees of one
  repository (`git_branches_all`); the Unicode tables of the .NET Framework, which take the
  accents off in `pdf_grep` and may differ from perl's for rare letters; Office files read
  with .NET (`git_emails_all`); Edge instead of Chrome, and `processx` stopping an app and its
  Rscript there (`r_screenshots_all`); and `%APPDATA%\RStudio` (`rstudio_setup`).

## Texts and comments

- `r_article_caches_stale_all.ps1`, line 40: "the first argument that is an existing folder is
  the folder, the others are packages" is an old comment, and the one after it says otherwise.
  Decide whether to delete it.
- `setup/machine_new.sh` has `licence` in three texts it shows (American: license).

## The table at the end

- Added 2026-12-16 (`totals` in `lib/helpers.sh`, `Write-Totals` in `lib/helpers.ps1`). Not run
  for real with it yet: `machine_new.sh` as a whole, `ssh_setup_keys` on a machine that still
  asks for a password, and `r_shiny_deploy_all` and `r_install_dependencies_all` where sudo is
  needed.
- In `r_prepare_all`, `pkgdown` shows as failed, and the exit code is 1, when none of the packages
  named has a `_pkgdown.yml`; so does `document` when none has roxygen comments. Nothing went
  wrong then: `r_pkgdown_all` and `r_document_all` end with 1 when they find nothing to do. All the
  packages have both now. Decide whether those two should count them as "nothing done" instead.

## A tag named like the branch

- In a repository with a tag `main` and a branch `main`, `git_pull_all`, `git_push_all` and
  `r_manifest_update_all` read the branch as `heads/main`, say that it has no upstream branch,
  and skip it; `git_status_all` and `git_push_prepared_all` read it right. No repository has
  such a tag now (2026-12-16). `git symbolic-ref HEAD` without `--short`, and `refs/heads/` taken off,
  always gives the name.

## The bash scripts in Git Bash

- On Windows the `.ps1` versions do this right, so it matters only for running the `.sh` ones
  there (2026-12-16):
  - `r_document_all.sh` says "up to date" for packages whose help pages are out of date:
    `changed_files` expects two spaces after the checksum, and `md5sum` writes ` *` there.
  - `r_manifest_update_all.sh` fails for every app: `Rscript` on Windows runs only the first line
    of the code after `-e`, and crashes when that line is empty, as it is there.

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

- `pdf_page_size` shows nothing that `pdf_info` does not: `pdf_info` shows the size of every
  page, in the same four units, with the name of the paper and the rotation (2026-12-17).
  Decide whether to keep `pdf_page_size`; if it goes, update the README table, its section and
  the lists of scripts.
- `pdf_info.ps1` has run only in PowerShell 7 on Linux (poppler 24.02). Not tried on Windows:
  Windows PowerShell 5.1, Greek titles and file names in its console, the pdfinfo of the
  Poppler that winget installs (it may word "Encrypted:" or the dates differently), and the
  rounding of the units in 5.1.
- It does not count comments or form fields: pdfinfo only says whether there is a form.
  Counting them needs mutool and a JavaScript program, as in `pdf_comments`. Decide whether it
  is worth a second program.

## pdf_fonts

- `pdf_fonts.ps1` has run only in PowerShell 7 on Linux, with pdffonts 24.02 (2026-12-17). Not
  tried on Windows: Windows PowerShell 5.1, Greek file names in its console, the pdffonts of
  the Poppler that winget installs (its table could have other columns), the wildcard
  expansion, and `| Out-File -Encoding utf8` for `--tsv`.
- A font counts as searchable when it has a ToUnicode map or a plain Latin encoding (WinAnsi,
  MacRoman, Standard, MacExpert, PDFDoc). A font with a `Custom` encoding and no map (often a
  Type 1 symbol font) shows as not searchable, which can be too strict. Decide.
- `pdf_comments.ps1` has the `--tsv` weaknesses that the review fixed in `pdf_fonts.ps1` and
  `pdf_info.ps1`: its rows go to Write-Host, so `>` does not get them; it does not expand
  `*.pdf`; and its help says `> notes.tsv`, which is UTF-16 in Windows PowerShell 5.1. Decide
  whether to fix it the same way.

## pdf_compress

- `pdf_compress.ps1` has run only in PowerShell 7 on Linux, with Ghostscript 10.02 and mutool
  1.23 (2026-12-17). Not tried on Windows: Windows PowerShell 5.1, finding `gswin64c.exe`
  where the Ghostscript installer puts it, Greek file names, and the winget packages
  `ArtifexSoftware.mutool` and `oschwartz10612.Poppler`.
- Not tried on a scanned PDF (only images), an encrypted PDF or a tagged (accessible) one.
  Ghostscript drops the tags of an accessible PDF, and the script does not check for them.

## xlsx_compare

- `xlsx_compare.ps1` has run only in PowerShell 7 on Linux (2026-12-17). Not tried on Windows:
  Windows PowerShell 5.1, Greek file and sheet names in its console, R installed by winget,
  and openxlsx2 installed into the user's R library. Not tried anywhere: the offer to install
  openxlsx2 when it is missing, a workbook saved by Excel itself (the tests used files of
  openxlsx2 and LibreOffice), chart sheets and `.xlsm` files.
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
- `hw_disks.ps1` has run only in PowerShell 7 on Linux, with stand-ins for the Windows cmdlets
  and smartctl. Not tried on Windows: Windows PowerShell 5.1, what
  `Get-StorageReliabilityCounter` gives for real drives (with and without administrator),
  `smartctl /dev/pdN`, and the winget id `smartmontools.smartmontools`. smartctl has no time
  limit there, so a drive that hangs would hang the script.
- The wear of a SATA SSD whose wear attribute smartctl does not name shows `-` (this PC's
  KIOXIA EXCERIA; its attribute 169 is probably the life left). Decide whether to read it by
  model.

## ssh_health_all

- Tested only with a stand-in `ssh`, as this PC has no `~/.ssh/machines.txt` (2026-12-17). Not
  tried: real machines, a real Raspberry Pi (`vcgencmd get_throttled`), Windows PowerShell 5.1,
  and the OpenSSH client of Windows with the long base64 command line.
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

- Tried only on Linux: bash, and the .ps1 in PowerShell 7, where it uses `dig` for the name
  servers (2026-12-17). Not tried on Windows: `Resolve-DnsName -Server` (it tells a "does not
  exist" answer from a timeout by the error message, which may differ in a Windows in another
  language), `TcpClient`, the runspace pool that looks the names up 8 at a time, adding the
  OpenSSH Client, and the 2 seconds Windows takes to refuse a connection.
- Not tried with a real `--from` machine, as this PC has no `~/.ssh/machines.txt`. The real
  name was checked read-only: its DNS was right, 5000, 5003 and 5004 answered, and port 80 did
  not (see shiny_server_https).
- A name server that does not answer counts as a problem. Decide whether that is too strict
  for cron (a server down for a minute), and whether cron should run it.

## r_universe_all

- `r_universe_all.ps1` has run only in PowerShell 7 on Linux (2026-12-17). Not tried in
  Windows PowerShell 5.1: the time of a commit read from the API (a date in 7, text in 5.1),
  `git check-attr --stdin` with non-ASCII file names, and `git ls-remote` without a time limit.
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

## r_actions_all

- `r_actions_all.sh` and `.ps1` print no banners, against the rule that every part starts with
  one (found 2026-12-17).
- In a .ps1 that loads lib, a variable named `status`, `token`, `apiError` or `apiStop` is the
  same variable as lib's, so `Get-GitHub` overwrites it: `r_universe_all.ps1` had this bug
  (fixed). Check `r_actions_all.ps1`, `r_pkgdown_stale_all.ps1` and the other scripts that call
  `Get-GitHub`.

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
- Still copied, with no version in lib: `ConvertTo-Argument` and `Resolve-Machine` (in
  `ssh_run_all.ps1`, `ssh_health_all.ps1` and `setup/ssh_setup_keys.ps1`) and `Start-Program`
  (in `ssh_run_all.ps1` and `ssh_health_all.ps1`). `ddns_check.ps1` and `lan_devices.ps1` each
  build their own runspace pool: an `Invoke-Parallel` in lib, the counterpart of `in_parallel`,
  could serve both.
- `pdf_compare` lists the PDFs of a folder with its own code. Its bash twin leaves out links
  (`find -type f`) and its PowerShell twin keeps them (`Get-ChildItem -File`), so the two
  disagree on a linked PDF. `pdf_names` / `Get-PdfNames` would give them the same list.

## ssh_setup_keys

- In `ssh_setup_keys.sh`, a "cannot reach it" line ends with the `\r` that ssh puts at the end
  of some messages: nothing shows in a terminal, but a file or the mail of cron gets a `^M`.
  The `.ps1` has none (2026-12-16).

## r_install_dependencies

- For a package with no dependencies at all, `r_install_dependencies.sh` cannot work out the
  system packages: pak stops with "`refs` must be a character vector without `NA`, but it is
  NULL", and the script says "System packages: not known" (seen with a test package,
  2026-12-16). Real packages have dependencies, so this only matters for an empty one.

## Fewer scripts

- There are 54 scripts, and it is hard to tell them apart (2026-12-17). The README's table
  "Which script does what" lists them, and each one answers `--help` (`-?` on Windows).
  Decide whether these become options of another script, which would leave 52:
  - `r_manifest_check_all` as `r_manifest_update_all --check`, the way `--check` means
    "only shows what it would do" in the other scripts.
  - `r_pkgdown_stale_all` as `r_pkgdown_all --stale`, which would build only the sites
    that are out of date.
- `git_actions_all` and `r_actions_all` both read GitHub Actions: the first lists every
  workflow of every repository, the second only the build and check of each R package.
- `pdf_page_size` could go too: `pdf_info` shows the same (see pdf_info).

## git_actions_all

- When it cannot read the runs of a repository, it lists it with the reason, but then still
  says "No problems" and ends with exit code 0, so cron does not notice (2026-12-15).
  `r_actions_all` ends with 1 then. Decide whether this one should too.

## r_pkgdown_stale_all

- The sites that GitHub builds (rghcard, rsnp) are read from their pkgdown workflow since
  2026-12-15. A failed or running run, a workflow with no successful run or no runs, and
  a workflow GitHub does not have were tried only with made-up answers from GitHub, as
  none happened for real.
- The `.sh` and the `.ps1` sort the changed files differently: bash's `sort` (en_US) puts
  `README.md` between `R/design.R` and `R/plot_normal.R`, `Sort-Object` does not, and
  `_pkgdown.yml` comes first in one and last in the other. With more than 8 files they
  then show different ones. This was so before 2026-12-15 too.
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
  5004 to 80, but not port 80 itself, which Let's Encrypt needs. On 2026-12-13 the public
  port 80 got no reply from this PC, which is on another network, and nothing reached
  gigabyte. Add a forward of port 80 to 192.168.1.3, port 80. gigabyte's router loops back
  (gigabyte reaches its own public :5004), so the script's "port 80" line shows when it
  works. sudo asks for a password there, so run it from a terminal.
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

## r_install_dependencies_all

- Only `--check` has run (both versions, 2026-12-13): on gigabyte, 94 packages for all
  repositories, 11 missing, and `libglpk-dev`; on the Pi 5 with `--apps`, 17 missing and 4
  system packages. Not run yet: a real install.
- On a Raspberry Pi it compiles every package from CRAN. Debian has many of them ready
  built in apt (`r-cran-<name>`, as `shiny_server_install.sh` uses), which would take
  minutes instead of hours, but they are older versions, in `/usr/lib/R/site-library`.
- Repositories that are not R packages (vignettes, analyses) are not read, so the packages
  only their `.R`/`.qmd` files load are not installed for all users.
