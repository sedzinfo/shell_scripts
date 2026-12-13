# TODO

## CI

- No GitHub Actions workflow checks the scripts. ShellCheck for the `.sh` files and
  PSScriptAnalyzer for the `.ps1` files would catch mistakes before they reach the machines.
  Neither is installed on the Windows PC or the Mint machines, so `shiny_server_install.sh`
  was only checked with `bash -n`.

## File names

- `document.sh` prints the page size of a PDF, which the name doesn't say. It has no
  `.ps1` pair and no README section. Name to consider: `pdf_page_size.sh`.

## Executable bit

- These scripts are committed as 100644, so they don't run by name on Linux:
  `document.sh`, `git/git_push_checked_all.sh`, `monitor/hw_traffic.sh`,
  `monitor/hw_watch.sh`, `monitor/hw_watch_pi.sh`, `r/r_article_caches_stale_all.sh`,
  `r/r_cmd_check_all.sh`, `r/r_install_all.sh`, `r/r_install_dependencies.sh`,
  `r/r_manifest_update_all.sh` and `r/r_prepare_all.sh`. Most of them lost the bit in the
  rename commit 114217d. The new `setup/shiny_server_install.sh` needs it too. Fix with
  `git add --chmod=+x` and commit from PowerShell, not GitHub Desktop, which drops the mode.

## shiny_server_install

- Only `--check` has run so far, on all 8 machines of `~/.ssh/machines.txt`. A real install
  has not run yet: on a Pi from apt, on a PC from Posit's `.deb`, and on gigabyte, where
  Posit's 1.5.26 would take the place of Ubuntu's 1.5.20 package. Check after each that
  the apps in `/srv/shiny-server` and `/etc/shiny-server/shiny-server.conf` are still there.
