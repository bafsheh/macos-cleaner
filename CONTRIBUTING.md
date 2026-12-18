# Contributing to macOS Cleaner

[Back to the quick start](README.md)

Bug reports and pull requests are welcome. When you add a new cache path, include
the tool name and version and the macOS version where you confirmed it. To add a
new maintenance action, drop a file in [lib/actions/](lib/actions/), source it in
[mac_cleaner.sh](mac_cleaner.sh), and register it in the arrays in
[lib/menu.sh](lib/menu.sh). Destructive actions ask through `confirm_action` in
[lib/helpers/exec.sh](lib/helpers/exec.sh), so they never run unattended without
their `*_ASSUME_YES=1`.

The code runs on the Bash that ships with macOS (3.2), so nothing has to be
installed. Each function has a header comment that says what it does, its
arguments, the globals it reads or writes, and what it returns.

Do not use process substitution (`< <(cmd)`) in code
that runs repeatedly (per frame, per poll, per item). Bash 3.2 keeps its file
descriptor open until the script is back at its top level, and a loop runs out of
them. Use `$(cmd)` with a here-string, a glob, or a file. The reason is written up
in [lib/core.sh](lib/core.sh), and [tests/test_long_runs.sh](tests/test_long_runs.sh)
checks the repeating paths under the 256-file limit of a Terminal window.

Every bug fix comes with a test in [tests/](tests/) that fails without the fix.
Run the tests with the version of Bash included with macOS.

```bash
/bin/bash tests/run_tests.sh              # everything
/bin/bash tests/run_tests.sh uninstall    # only tests with "uninstall" in the name
```

The tests use a throwaway home folder and stand-ins for `tccutil`, `osascript`,
`launchctl`, `brew` and `docker`. CI also runs
[ShellCheck](https://www.shellcheck.net) on every shell script.

```bash
shellcheck --severity=warning -x mac_cleaner.sh lib/*.sh lib/*/*.sh tests/*.sh
```

## Project structure

```
mac_cleaner.sh            # entry point: loads lib/* then shows the menu
lib/
├─ colors.sh              # colour palette (truecolor / 256 / 16 / none)
├─ core.sh                # runtime flags, macOS guard, counters, timeouts
├─ logging.sh             # status lines, summary cards, plain-text log file
├─ helpers.sh             # loads helpers/
├─ helpers/
│  ├─ measure.sh          # disk and folder sizes, "biggest wins" ledger
│  ├─ exec.sh             # timeouts, logged commands, the y/N gate
│  ├─ process.sh          # stop a process tree, wait for a PID, own ancestry
│  ├─ parallel.sh         # run cleanup sections side by side, live panel
│  ├─ duscan.sh           # fast parallel folder measurement (splits slow folders)
│  ├─ macos.sh            # privacy (TCC) checks, Trash, Time Machine snapshots
│  ├─ clean.sh            # empty folders, sweep caches, purge stale temp items
│  └─ scan.sh             # where projects live, sweep build artefacts
├─ ui.sh                  # loads ui/
├─ ui/
│  ├─ term.sh             # cursor, alternate screen, window size, key polling
│  ├─ widgets.sh          # progress bar, spinner, live status line, banner
│  ├─ select.sh           # arrow-key menu and checkbox list
│  └─ picker.sh           # scrollable, filterable list that updates live
├─ uninstaller.sh         # uninstall menu, loads uninstall/
├─ uninstall/
│  ├─ apps.sh             # find and measure every app (background scan)
│  ├─ leftovers.sh        # find what one app left behind (parallel search)
│  ├─ remove.sh           # uninstall one app: guard, permissions, receipt
│  └─ packages.sh         # Homebrew / npm / pip / Cargo / gem / binaries
├─ menu.sh                # main menu, action registry, queue runner
├─ diskmap.awk            # treemap layout used by the disk map
├─ diskmap/
│  ├─ tiles.sh            # tile selection, categories and cleanup colours
│  ├─ explorer.awk        # owner totals and path lists from the scan
│  ├─ explorer.sh         # searchable lists and Finder reveal
│  ├─ targets.sh          # search locations and project checks
│  ├─ actions.sh          # tool probes, Trash and scoped cleanup
│  └─ recommendations.sh  # measurements, picker and action preview
└─ actions/
   ├─ cleanup.sh          # the full disk clean-up
   ├─ temp_clean.sh       # stale temp files and old Claude Code sessions
   ├─ free_memory.sh      # release inactive RAM
   ├─ flush_dns.sh        # flush the DNS cache
   ├─ free_ports.sh       # free common dev ports
   ├─ kill_apps.sh        # quit open apps (spares terminals and its own host)
   ├─ worktree_clean.sh   # remove clean, pushed, idle git worktrees
   ├─ project_clean.sh    # delete Git-ignored build folders (plonge rules)
   ├─ docker_clean.sh     # remove all Docker containers and images
   ├─ colima_clean.sh     # delete Colima VMs and their data disks
   ├─ ollama_clean.sh     # remove all Ollama models and caches
   └─ disk_map.sh         # interactive treemap of your home folder
tests/
├─ run_tests.sh           # runner: throwaway HOME, stub system tools
├─ test_cleanup.sh        # Trash, Docker, project folders, clean helpers
├─ test_uninstall.sh      # app list, leftover matching, delete guard, full flow
├─ test_ui.sh             # key parser, progress bar, picker, menus, logging
├─ test_diskscan.sh       # folder scanner, disk usage report, disk map
├─ test_diskmap_cleanup.sh # discovery, action scope, confirmation and path checks
└─ test_long_runs.sh      # long-running screens must not run out of open files
```
