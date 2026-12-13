# TODO

## CI

- No GitHub Actions workflow checks the scripts. ShellCheck for the `.sh` files and
  PSScriptAnalyzer for the `.ps1` files would catch mistakes before they reach the machines.

## File names

- `document.sh` prints the page size of a PDF, which the name doesn't say. It has no
  `.ps1` pair and no README section. Name to consider: `pdf_page_size.sh`.

## Executable bit

- `r/r_install_all.sh`, `r/r_install_dependencies.sh` and `document.sh` are committed as
  100644, so they don't run by name on Linux. Fix with `git add --chmod=+x` and commit
  from PowerShell, not GitHub Desktop.
