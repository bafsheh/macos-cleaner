# Settings and logs

[Back to the quick start](../README.md)

Settings apply to one run. For example, from the project folder, run this
command to set a 30-second timeout.

```bash
CMD_TIMEOUT=30 /bin/bash mac_cleaner.sh
```

Leave the `*_ASSUME_YES` options off for interactive use. They skip confirmation
for actions that can permanently remove data.

| Variable | Default | What it controls |
|---|---|---|
| `CMD_TIMEOUT` | `60` | Max seconds for any single command |
| `DIR_TIMEOUT` | `120` | Max seconds to delete one folder |
| `SCAN_TIMEOUT` | `60` | Max seconds for project scans |
| `CLEAN_JOBS` | `4` | Cleanup sections run at the same time (`1` = one at a time) |
| `PY_SCAN_ROOTS` | auto | Folders to scan for Python caches |
| `JS_SCAN_ROOTS` | auto | Folders to scan for JavaScript caches (auto includes `~/Desktop`) |
| `TEMP_AGE_DAYS` | `3` | Temp items untouched this many days are removed |
| `DM_JOBS` | CPU count (max 16) | How many folders are measured at the same time (disk map and disk usage report) |
| `DU_SPLIT_SECS` | `1` | A folder still being measured after this many seconds is split up and shared between the scanners |
| `REPORT_TIMEOUT` | `90` | Max seconds the clean-up waits for its disk usage report. What was measured by then is still listed |
| `SHUTDOWN_DELAY` | `15` | Seconds in the cancellable shutdown countdown |
| `WORKTREE_SCAN_ROOTS` | auto | Folders to scan for stale git worktrees |
| `WORKTREE_AGE_DAYS` | `7` | Worktrees untouched this many days are candidates |
| `WORKTREE_KEEP_RE` | unset | Regex of worktree paths never removed (e.g. one an MCP server runs from) |
| `PROJECT_SCAN_ROOTS` | auto | Folders to scan for project build folders |
| `PROJECT_QUIET_HOURS` | `24` | Skip a repo with Git activity (commit, checkout …) this recently |
| `PROJECT_KEEP_RE` | unset | Regex of project-folder paths never removed |
| `DOCKER_INFO_TIMEOUT` | `20` | Seconds to wait for the Docker daemon before skipping Docker |
| `KILL_APPS_ASSUME_YES` | `0` | Set `1` to quit apps without confirmation |
| `WORKTREE_CLEAN_ASSUME_YES` | `0` | Set `1` to remove stale worktrees without confirmation |
| `PROJECT_CLEAN_ASSUME_YES` | `0` | Set `1` to delete project build folders without confirmation |
| `DOCKER_CLEAN_ASSUME_YES` | `0` | Set `1` to allow the Docker wipe without confirmation |
| `COLIMA_CLEAN_ASSUME_YES` | `0` | Set `1` to allow the Colima delete without confirmation |
| `OLLAMA_CLEAN_ASSUME_YES` | `0` | Set `1` to allow the Ollama wipe without confirmation |
| `UNINSTALL_ASSUME_YES` | `0` | Set `1` to uninstall the chosen apps without confirmation (their own items only, never the review items) |
| `UNINSTALL_APP_ROOTS` | `/Applications:~/Applications` | Colon-separated folders listed in the uninstaller |
| `UNINSTALL_SPOTLIGHT` | `1` | Set `0` to skip Spotlight when looking for apps and leftovers elsewhere |
| `UNINSTALL_JOBS` | CPU count (max 6) | How many apps the uninstall list measures at the same time |
| `UNINSTALL_NO_SUDO` | `0` | Set `1` so the uninstaller never asks for your password. It skips root-owned items |
| `SHUTDOWN_ASSUME_YES` | `0` | Set `1` to allow a scheduled shutdown without an interactive terminal |
| `DOCKER_TIMEOUT` | `300` | Seconds per command during Docker cleanup |
| `MAC_CLEANER_LOG` | temp folder | Write the run log to this file |
| `NO_COLOR` | unset | Set to turn off coloured output |

## Logs

The run log is a text file named `mac_cleaner_YYYYMMDD_HHMMSS.log` in the
temporary folder (`$TMPDIR`). Check it for command results, elapsed times,
space freed and paths searched during an uninstall. Check for private paths
before sharing it. Set `MAC_CLEANER_LOG` to choose another file.

## Running without an interactive terminal

The main menu falls back to numbered prompts. Disk map prints a single view.
Use an interactive Terminal window to explore the map or select items.

If you use Homebrew, `brew install coreutils` adds optional timeout support.
