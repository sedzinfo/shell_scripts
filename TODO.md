# TODO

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
- `git_branches_all.ps1`, `git_emails_all.ps1`, `pdf_grep.ps1`, `rstudio_setup.ps1` and
  `pdf_compare.ps1 -Text` (2026-12-17) have run only in PowerShell 7 on Linux, with the same
  output as their bash versions. Not tried on Windows: Windows PowerShell 5.1; Greek text in
  its console (`pdf_compare.ps1` and `pdf_grep.ps1` set it to UTF-8 while they run); Git for
  Windows' paths, which decide which folders are worktrees of one repository
  (`git_branches_all`); the Unicode tables of the .NET Framework, which take the accents off
  in `pdf_grep` and may differ from perl's for rare letters; Office files read with .NET
  (`git_emails_all`); and `%APPDATA%\RStudio` (`rstudio_setup`).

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
- Its settings are those of this computer that suit any computer. Decide about these:
  `copilot_enabled`, `copilot_indexing_enabled` and `assistant` (Copilot on every computer),
  `default_latex_program` (LuaLaTeX), `text_rendering`, `posix_terminal_shell` (bash) and the
  `Chat` entry of `panes`. `document_author` is left out, as it is personal: decide whether it
  goes in.
- A setting changed in RStudio reaches the repository only by hand. Decide whether a `--save`
  that copies the shared keys back is wanted.
- A read-only `rstudio-prefs.json` is replaced (after a backup, keeping its permissions).
  Decide whether it should be left alone, as a link is.
- Git for Windows may check the files of `setup/rstudio/` out with CRLF line ends, and then
  every file looks changed next to a copy made on Linux. A `.gitattributes` line
  (`setup/rstudio/** text eol=lf`) would prevent it.

## git_branches_all

- `--delete-merged` has run only in test repositories (2026-12-17), never in a real one.
- A branch with no commits of its own (made with `git switch -c NNN --no-track
  origin/develop` and left) counts as merged, and `--delete-merged` deletes it; `(was <sha>)`
  brings it back. Decide whether it should have a state of its own instead.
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

- The letters are folded by taking the accents off (NFD), to lower case, and `ς` to `σ`, so
  ligatures (`ﬁ`, which some programs write) and the Turkish `İ` do not fold to `fi` and `i`.
  NFKD would fold ligatures too. Decide whether it is wanted.
- A phrase that the page breaks over two lines is not found, as each line is searched alone.
- `|` separates patterns, so a `|` itself cannot be searched for. Decide whether that needs an
  option.
- Files are read one at a time: a few hundred reports with many pages can take minutes.
  `in_parallel` could read 8 at a time.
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

- There are 41 scripts, and it is hard to tell them apart (2026-12-17). The README's table
  "Which script does what" lists them, and each one answers `--help` (`-?` on Windows).
  Decide whether these become options of another script, which would leave 39:
  - `r_manifest_check_all` as `r_manifest_update_all --check`, the way `--check` means
    "only shows what it would do" in the other scripts.
  - `r_pkgdown_stale_all` as `r_pkgdown_all --stale`, which would build only the sites
    that are out of date.
- `git_actions_all` and `r_actions_all` both read GitHub Actions: the first lists every
  workflow of every repository, the second only the build and check of each R package.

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
