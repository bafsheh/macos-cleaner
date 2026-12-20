# Disk map

[Back to the quick start](../README.md)

Pick **Disk map** on the main menu to explore your home folder. Larger tiles
take up more disk space. Open a folder to see the next two levels. If an item
is too small to get its own tile, press `o` for the full folder list.

| Key | What it does |
|---|---|
| `1`-`9` | Open the numbered folder |
| `o` | Search all measured folders at this level, including those grouped under “more” |
| `a` | Rank apps and tools by space used. Press Enter to inspect their paths, then Enter again to reveal a path in Finder |
| `f` | Reveal a folder or a file of at least 1 MB in Finder |
| `u`, `←` or Backspace | Go up one level |
| `v` | Switch between category and cleanup colours |
| `d` | Inspect disk locations and local Time Machine snapshot count. Enter reveals a location in Finder |
| `r` | Select individual cleanup targets, preview the exact actions and confirm |
| `s` | Clear the session cache and rescan the current folder |
| `q` | Stop a running scan, or return to the main menu |

In the folder, owner and Finder lists, use `/` to filter, `s` to sort by name or
size, Enter to select and `q` to go back. These lists are read-only.

## Reading the map

- The scanner splits slow folders across workers. The map redraws as results
  arrive. A `~` before a size means it is still growing. If a scan stops early
  or skips paths, the header says **partial scan**. Press `o` to see which
  folders reported errors.
- Large files directly in the current folder can get their own tiles. Smaller
  files share a tile. The map uses allocated space from macOS `du`, so a sparse
  disk image can appear much smaller than its maximum size.
- **Space by owner** groups known paths, such as Docker Desktop, Xcode, npm
  and Homebrew. Each path contributes only the space left after subtracting
  its listed children. Unrecognized paths fall under **Other**. Open a folder
  for a more detailed breakdown.
- **Volume gap** compares the current folder with the used space on its volume.
  The difference can include other folders, snapshots and filesystem data.
  Estimates can run high when APFS clones share blocks or hard links span
  separate scan jobs. The gap stays blank during a partial scan.

Press `a` to see which apps and tools use space in this folder.
In this example, select **Xcode & developer tools** and press Return to
see which folder uses 8 GB.

![Space by owner with sample app and tool sizes](screenshots/owners.png)

## Where Disk Map searches

The map starts at home. Press **`d`** for a separate, read-only scan of common
storage locations. It covers installed apps, shared Library folders, developer
tools, Homebrew, local device backups, Xcode archives, Android SDKs, VM disks,
model downloads and more. It also asks Time Machine for the number of local
snapshots. This is a targeted inventory. It skips unrelated volumes and never
requests administrator access.

Press **`r`** to see cleanup choices. These cover your account even when you
have a subfolder open. Each eligible folder of at least 1 MB has its own row.
Use Space to toggle it, `/` to filter, and Enter to preview all selected actions.

| What it checks | What happens after confirmation |
|---|---|
| Individual app caches in `~/Library/Caches`, including Homebrew, pip, Yarn and pnpm | Move only the selected folders to Trash. Cloud sync staging caches are excluded |
| npm, Yarn Berry, Bun, Gradle, Maven, Cargo, Python tools, Xcode build data and user logs | Move the selected cache, build or log folder to Trash |
| Git-ignored project output | Move each selected folder to Trash after verifying its project again |
| Go build cache and downloaded modules in their default locations | Run `go clean -cache` or `go clean -modcache` separately |
| Unavailable simulator devices reported by Xcode | Check availability again, then delete only the selected device ID with `simctl` |
| Local Docker Desktop reclaimable space | Choose unused build cache, unused images or stopped containers separately. Removing a stopped container discards its writable data. Volumes and running containers are excluded |

Project discovery searches visible folders under home at any depth, with a
time limit. It skips hidden trees, Library, Downloads, media folders, app
bundles and mounted filesystems. It stops descending at a matched output.
JavaScript output needs a neighboring `package.json`, Rust `target` needs
`Cargo.toml`, and Python `.venv` or `venv` needs `pyvenv.cfg`. Git must ignore
the folder and have no tracked files inside. The current `VIRTUAL_ENV` is
excluded. The 30-day idle rule still applies to `node_modules`.

## Confirming cleanup

Only known caches start checked. Review the full paths and commands before
confirming. Disk Map skips redirected and replaced folders. It never falls
back to permanent deletion if moving a folder to Trash fails.

- **`y`** confirms ordinary Trash moves. Space is released only after you
  empty Trash. The header shows current free space.
- **`RUN`** confirms a selection that includes tool commands. Those commands
  bypass Trash. Docker estimates refer to space inside its VM.
- **`EMPTY`** permanently empties the local `~/.Trash` only. Select this row
  alone. If macOS blocks access, use Finder.

The other main-menu actions keep their own cleanup rules. Disk Map no longer
runs full Docker, Colima or model wipes, broad temp sweeps, worktree removals,
or installer deletions. Inspect backups, archives and models with `d`.

The owner view, file tiles, discovery rules and cleanup safeguards were
inspired by [Diskette](https://github.com/sepehr-dh99/diskette). The map
runs with the built-in Bash and AWK. Tool recommendations depend on the
corresponding local tools. Simulator discovery also uses the system Perl
JSON parser when available.
