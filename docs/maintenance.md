# Maintenance and uninstall

[Quick start](../README.md) · [Disk map](disk-map.md) · [Settings and logs](settings.md)

## Cleanup & maintenance

1. Save your work. Check Trash on your Mac and any connected drives.
2. Open **Cleanup & maintenance**. Use `↑` and `↓` to move and `Space` to tick individual actions.
3. Check all selected rows before pressing `Return`. It starts the queue in menu order.
   Some actions run immediately. Choose **Back** to leave without running the queue.

| Menu item | Effect |
|---|---|
| Clean up | Runs the [full cleanup](#full-cleanup), including Trash, Xcode archives and local Time Machine snapshots. Use [Disk map](disk-map.md) for individual choices. |
| Empty Trash | Empties Trash across volumes, including iCloud Drive and connected drives. Finder may request permission. |
| Clean temp files | Removes stale temporary files (3 days by default) and old Claude Code sessions. |
| Free up memory | Releases inactive and cached RAM. |
| Flush DNS cache | Refreshes cached website addresses. Requires administrator access. |
| Free common dev ports | Stops processes using ports such as 3000, 5173 and 8080. |
| Kill all open apps | Quits apps except terminals and the app hosting this session. Save changes first. |
| Stale git worktrees | Offers to remove clean, pushed worktrees idle for at least 7 days. Keeps branches. |
| Project build dirs | Offers to delete Git-ignored build folders like `node_modules`, `.venv` and `target` in inactive projects. Reinstall dependencies afterwards. Inspired by [plonge](https://github.com/mattt/plonge). |
| Docker | Removes all containers, images and build cache. Container data can be lost. |
| Colima | Deletes virtual machines and their data disks, including Docker volumes. |
| Ollama / llama | Removes downloaded models and caches. You will need to download models again. |
| Shut down Mac when done | Shuts down after the queue finishes. Press any key during the countdown to cancel shutdown. |

## Uninstall

1. Open **Uninstall** and choose **Apps**. The list fills in as the scan runs.
2. Press `/` and type part of a name. Press `Return` to keep the filter or `Esc` to clear it. Press `s` to sort by name or size.
3. Use `Space` to select apps and `Return` to review. If nothing is checked, the highlighted app is used.
4. Read the paths under **Belongs to the app** and **Needs your review**. Settings, saved data and background services may be removed.
5. Leave the answer blank to cancel. Choose `y` for the app and its own items or `a` to include all review items too. To choose individually, press `c`. **All items start checked in this list.** Untick anything you want to keep before confirming.
6. Read the receipt to see which items were removed or skipped.

The uninstaller checks bundle IDs and names, protects shared data for related
installed apps and leaves Keychain entries alone. It can stop services, remove
login items and reset privacy permissions for the app.

Choose **Packages & command-line tools** to find Homebrew, npm, pip, Cargo
and RubyGems packages or standalone binaries by name.

## Troubleshooting

| Problem | What to try |
|---|---|
| Git is missing | Accept the macOS prompt to install developer tools, then retry the download. |
| Destination already exists | If you already downloaded this version, skip the clone command and [open the menu](../README.md#2-open-macos-cleaner). |
| Permission denied or missing file | Run `/bin/bash ~/macos-cleaner/mac_cleaner.sh`. If you downloaded elsewhere, use that path and keep `lib/` beside the script. |
| A step asks for my password | Some system actions require administrator access. Check the action before entering a password. Browsing Disk map needs no password. |
| macOS blocks a folder | You can leave it untouched. If access is necessary, review **System Settings → Privacy & Security → Full Disk Access** for your terminal and reopen it after changes. |
| Trash stays full | Check Finder. Disk map only empties local Trash. The maintenance action may ask for permission to control Finder. |
| The disk report takes too long | Press `s` during the **Clean up** report to skip measurement. Cleanup continues. |
| An app is missing | Check `/Applications`, `~/Applications` and Spotlight. System apps are excluded. |
| I want to check what ran | Read the [run log](settings.md#logs). |

## Full cleanup

**Clean up** checks the areas below. It skips tools it does not find.
Back up anything you want to keep before running this action.

| # | Area |
|---|------|
| 0 | Disk usage report before cleaning (info only). Shows live progress. Press `s` to skip it |
| 1 | Trash, yours, iCloud Drive's, and your Trash on connected drives (via Finder if needed) |
| 2 | System and app caches and logs in your Library |
| 3 | Browser caches (every profile), Safari, Chrome, Firefox, Brave, Arc, Edge, plus Electron apps like Slack, Discord, Notion, Figma |
| 4 | Xcode, DerivedData, Archives, device support, SwiftUI Previews, Simulator caches, unavailable simulators |
| 5 | Apple dev tools, Swift PM, CocoaPods, Carthage, Mint |
| 6 | Homebrew, orphaned packages, cleanup, logs |
| 7 | JavaScript / Node, npm and npx, yarn (1 and 2+), pnpm, bun, deno, volta, nvm, turbo, Puppeteer, Playwright |
| 8 | JavaScript project caches, `.next/cache`, `.turbo`, jest, eslint |
| 9 | Python tools, pip, uv, poetry, pipenv, hatch, pdm, pyenv, conda |
| 10 | Python project caches, `__pycache__`, pytest, mypy, ruff |
| 11 | Go, build, module, test, and fuzz caches |
| 12 | Rust, Cargo (honours `CARGO_HOME`), rustup, sccache |
| 13 | C / C++, ccache, Conan, vcpkg |
| 14 | Ruby, gem cleanup, downloaded `.gem` files, Bundler cache |
| 15 | PHP, Composer, PHPStan, Psalm, PHP-CS-Fixer |
| 16 | .NET, NuGet local caches |
| 17 | Java / Kotlin, Gradle (honours `GRADLE_USER_HOME`), Maven, SBT, Ivy2, SDKMAN |
| 18 | Android, SDK and build caches |
| 19 | Docker, unused images and build cache |
| 20 | Cloud / DevOps, Terraform, Pulumi, Ansible, kubectl, AWS, GCP, Azure |
| 21 | Local database dev logs |
| 22 | Code editors, VS Code, Cursor, JetBrains, Sublime, Zed, and more |
| 23 | AI assistants, ChatGPT, Perplexity, LM Studio, Ollama, and more |
| 24 | Mail caches |
| 25 | Microsoft Office, Teams, Outlook, OneDrive, Edge (caches) |
| 26 | Adobe Creative Cloud, media cache, per-app caches, logs (projects and presets stay) |
| 27 | Photos app caches |
| 28 | Time Machine local snapshots |
| 29 | Quick Look thumbnails and old iOS update files |
| 30 | System caches and logs (needs your password) |
| 31 | Temporary files untouched for 3+ days, plus old Claude Code session folders |
| 32 | "System Data", app container caches, crash and diagnostic reports |
| 33 | More toolchains, Zig global cache, Elixir Hex packages, Erlang rebar3 Hex cache, mise download cache |
| (end) | Disk usage report after cleaning, plus a summary box with the biggest wins |
