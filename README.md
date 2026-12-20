# macOS Cleaner

[راهنمای فارسی](README.fa.md) · macOS 12 or later

Find out what's filling your Mac, clear selected caches or uninstall apps from Terminal.
Start with **Disk map** to explore your folders without deleting anything.

![Disk map showing Projects at 20 GB and Library at 14.5 GB](docs/screenshots/disk-map.png)

*Screenshots use sample data. Larger rectangles mean more disk space.*

## 1. Download once

Press `⌘ Space`, type `Terminal` and press `Return`. Paste the command below and
press `Return` to download the version shown here. If macOS asks to install
developer tools, finish the installation and run the command again.

```bash
git clone --branch improve/disk-map-explorer https://github.com/bafsheh/macos-cleaner.git ~/macos-cleaner
```

## 2. Open macOS Cleaner

Run this command now and each time you want to open the menu.

```bash
/bin/bash ~/macos-cleaner/mac_cleaner.sh
```

Press `↓` once to highlight **Disk map**, then press `Return`.

![Main menu with Disk map highlighted](docs/screenshots/menu.png)

## 3. Find large folders

Press a folder's number to open it. In the example above, `1` opens **Projects**.
Press `u` to go up, `o` to list all folders or `q` to go back after the scan.

## 4. Review before cleaning (optional)

In **Disk map**, press `r`. The list covers your whole account, even inside a
subfolder. Some caches are already checked.

![Disk map cleanup with five caches selected and two items unchecked](docs/screenshots/review.png)

1. Move with `↑` and `↓`. Press `Space` to check or uncheck a row.
2. Press `Return` to preview every selected action. At the prompt, press `Return` again to cancel.
3. At **Move the selected folders to Trash?**, type `y` and press `Return` to confirm. Space is freed when you empty Trash.

> **Permanent actions** · `RUN` runs tools that bypass Trash. `EMPTY` empties your local Trash.
> In **Cleanup & maintenance**, `Return` starts the selected actions. **Clean up** can empty Trash on connected drives too.

## Other options

From the main menu, choose **Uninstall → Apps** to find an app and review its files, or **Exit** to quit.

[Disk map keys and search locations](docs/disk-map.md) · [Maintenance and uninstall](docs/maintenance.md) · [Troubleshooting](docs/maintenance.md#troubleshooting) · [Settings](docs/settings.md) · [Contributing](CONTRIBUTING.md) · [MIT license](LICENSE)
