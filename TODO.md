# TODO

## CI

- No GitHub Actions workflow checks the scripts. ShellCheck for the `.sh` files and
  PSScriptAnalyzer for the `.ps1` files would catch mistakes before they reach the machines.
  Neither is installed on the Windows PC or the Mint machines, so `shiny_server_install.sh`
  and `shiny_server_https.sh` were only checked with `bash -n`.

## File names

- `document.sh` prints the page size of a PDF, which the name doesn't say. It has no
  `.ps1` pair and no README section. Name to consider: `pdf_page_size.sh`.

## Fewer scripts

- There are 38 scripts, and it is hard to tell them apart (2026-12-13). The README's table
  "Which script does what" lists them, and each one answers `--help` (`-?` on Windows).
  Decide whether these become options of another script, which would leave 36:
  - `r_manifest_check_all` as `r_manifest_update_all --check`, the way `--check` means
    "only shows what it would do" in the other scripts.
  - `r_pkgdown_stale_all` as `r_pkgdown_all --stale`, which would build only the sites
    that are out of date.
- `git_actions_all` and `r_actions_all` both read GitHub Actions: the first lists every
  workflow of every repository, the second only the build and check of each R package.

## Executable bit

- These 15 scripts are committed as 100644, so they don't run by name on Linux:
  `document.sh`, `git/git_push_all.sh`, `git/git_push_checked_all.sh`,
  `monitor/hw_traffic.sh`, `monitor/hw_watch.sh`, `r/r_article_caches_stale_all.sh`,
  `r/r_cmd_check_all.sh`, `r/r_install_all.sh`, `r/r_install_dependencies.sh`,
  `r/r_install_dependencies_all.sh`, `r/r_manifest_update_all.sh`, `r/r_prepare_all.sh`,
  `r/r_shiny_deploy_all.sh`, `setup/shiny_server_https.sh` and
  `setup/shiny_server_install.sh`. The older ones lost the bit in the rename commit 114217d,
  and the new ones went in without it. GitHub Desktop drops every staged +x when it commits
  (b3b2263, 7b31953, 15bfd0d, d008b9c and d10ed02 all lost one), but keeps the 100755 of a
  file that HEAD already has. A staged +x also went missing without a commit (2026-12-14),
  so stage and commit it in one go, in PowerShell in the repository, while none of the 15
  has uncommitted changes (tried on a clone: 15 mode changes, no content):
  `git ls-files '*.sh' ':!lib' | ForEach-Object { git update-index --chmod=+x $_ }; git commit -m "Make the scripts executable"`
- On the Vostro (user-Vostro-3710, Linux Mint, where git's `core.fileMode` is true) all 15
  have +x in the working tree since 2026-12-14, so they run by name there, and a commit made
  there with git (in the terminal or VS Code) records 100755 together with any content
  changes. The recipe above is for a Windows clone.
- Since d10ed02, `r_prepare_all.sh` and `git_push_checked_all.sh` run the scripts they need
  with `bash`. Before, on a Linux clone, `r_prepare_all.sh`'s check and manifests steps
  failed with "Permission denied", and `git_push_checked_all.sh` stopped with
  "r_cmd_check_all.sh is needed in the r folder" (tested on gigabyte, 2026-12-14).

## Wording

Found while running every script on 2026-12-14; the results were right.

- "1 repositories": `git_status_all` ("1 repositories need attention", both versions) and
  `git_lfs_prune_all.sh` ("nothing to free in 1 other repositories").
- `git_status_all` lists `sedzinfo` after `sedzinfo.github.io` and
  `sedzinfo.r-universe.dev` in bash, and before them in PowerShell.
- `r_manifest_check_all.sh` needs jq, which its help doesn't say (the other scripts that
  need it say "Needs curl and jq"). No Linux machine here has jq.

## r_pkgdown_stale_all

- For rghcard and rsnp, whose `docs/` is in `.gitignore` because their pkgdown workflow
  builds and publishes the site, it compares with the preview built here in `docs/`, not
  with the site on GitHub. It could say so, or read the latest run of the pkgdown workflow,
  as `r_actions_all` reads the build and check.

## hw_watch

- On a PC the low-RAM tone is 20,000 Hz, as in the first version of the script, which most
  adults can't hear. On a board, and in `hw_watch.ps1`, it is 1,000 Hz.
- On a board it shows only the temperatures that the kernel keeps for the chip (its thermal
  zones). The Pi 5 (192.168.2.17) also has those of its NVMe drive and of its RP1 chip, in
  `/sys/class/hwmon` (`nvme`, `rp1_adc`), which it leaves out. On a board that is not a
  Pi, the kernel also has the limits of the chip, in the `trip_point_*` files of the zone:
  the Tinker Board slows down at 70°C and 80°C and shuts down at 115°C.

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
- golemcrypto fails on the server: `run_app()` calls `use_api_key()`, which stops without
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
