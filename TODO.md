# TODO

## CI

- The workflow `lint` (2026-12-14) has not run on GitHub yet: it runs after the push. Its
  steps passed on MS-7D86, but the step "Windows PowerShell 5.1 reads every .ps1" ran there
  only in PowerShell 7, so its first run on `windows-latest` is the real test.

## Waiting for Enter after a double-click

- Added 2026-12-15 (`lib/helpers.sh`, `lib/helpers.ps1`). On Linux it ran in gnome-terminal
  windows opened the way Nemo's *Run in Terminal* opens them, but not yet from a real
  double-click in Nemo.
- The `.ps1` part has not run on Windows: only in PowerShell 7 on Linux, with stand-ins for
  Windows' answers (the parent process, explorer.exe). Try *Run with PowerShell* in Windows
  PowerShell 5.1 and in PowerShell 7: the window should wait for Enter, and a script started
  from a PowerShell window should not. There the window waits after Ctrl+C too; in bash
  Ctrl+C closes it.
- `hw_traffic.sh` was not tried, as speedometer is not installed on this PC: if speedometer
  ends normally on Ctrl+C, its window waits for Enter.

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

## r_pkgdown_stale_all

- The sites that GitHub builds (rghcard, rsnp) are read from their pkgdown workflow since
  2026-12-15. A failed or running run, a workflow with no successful run or no runs, and
  a workflow GitHub does not have were tried only with made-up answers from GitHub, as
  none happened for real; the `.ps1` ran only in PowerShell 7 on Linux, not yet on Windows.
- The `.sh` and the `.ps1` sort the changed files differently: bash's `sort` (en_US) puts
  `README.md` between `R/design.R` and `R/plot_normal.R`, `Sort-Object` does not, and
  `_pkgdown.yml` comes first in one and last in the other. With more than 8 files they
  then show different ones. This was so before 2026-12-15 too.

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

## Ideas

- The function that asks GitHub (`api` in bash, `Get-GitHub` in PowerShell) is copied in
  `r_actions_all` and `r_pkgdown_stale_all`. It could move to `lib/helpers.sh` and
  `lib/helpers.ps1`, so that a fix reaches both.
