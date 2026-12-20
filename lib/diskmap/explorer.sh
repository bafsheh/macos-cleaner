#!/usr/bin/env bash
# Read-only navigation. The picker returns original paths, never display labels.
DM_DEST=''

_dm_rows() {
    DM_ROOT="$1" DM_ISSUES="$DM_LISTING.issues" awk -v mode="$2" -v selected="${3:-}" -f "$LIB_DIR/diskmap/explorer.awk" "$DM_LISTING"
}

# Reject links at any level, including directories replaced since the scan.
_dm_under_home() {
    local p=$1
    [[ $p == "$HOME" || $p == "$HOME"/* ]] || return 1
    [[ $p != *[[:cntrl:]]* && $p/ != */../* && $p/ != */./* && $p != *//* ]] || return 1
    while [[ $p != "$HOME" ]]; do
        [[ ! -L $p ]] || return 1
        p=${p%/*}
    done
}

# shellcheck disable=SC2034  # results read by actions/disk_map.sh
_dm_explore() {
    local root=$1 rows="$DM_DIR/picker.tsv" title verb mode pick
    DM_DEST=''
    case $2 in
        o|O) mode=folders; title="Folders"; verb=open ;;
        f|F) mode=finder; title="All folders and files ≥ 1 MB"; verb=reveal ;;
        a|A) mode=owners; title="Space by owner"; verb=inspect ;;
        *) return 1 ;;
    esac
    _dm_rows "$root" "$mode" > "$rows"
    ui_picker --single --sort size --verb "$verb" --hint "$(_dm_tilde "$root") $DM_PARTIAL" "$title" "$rows"
    (( PICKER_CANCELLED )) && return 0
    pick=${PICKER_RESULT[0]}
    if [[ $mode == owners ]]; then
        _dm_rows "$root" paths "$pick" > "$rows"
        ui_picker --single --sort size --verb reveal --hint "Own size, excluding listed children" "$pick" "$rows"
        (( PICKER_CANCELLED )) && return 0
        pick=${PICKER_RESULT[0]}
    fi
    if [[ ! -e $pick ]] || ! _dm_under_home "$pick"; then
        _dm_bottom "  Path changed. Press s to rescan."; sleep 1
    elif [[ $mode == folders ]]; then
        [[ -d $pick ]] && DM_DEST=$pick
    elif ! open -R "$pick" 2>/dev/null; then
        _dm_bottom "  Finder could not reveal this item."; sleep 1
    fi
}

# A separate read-only inventory. These paths never enter the action list.
# Keep roots disjoint so e.g. an iOS backup is not also counted as app data.
_dm_locations() {
    cat <<EOF
Applications|/Applications
System developer tools|/Library/Developer
Shared app data|/Library/Application Support
Shared caches|/Library/Caches
Shared logs|/Library/Logs
Homebrew|/opt/homebrew
Intel Homebrew packages|/usr/local/Cellar
Intel Homebrew apps|/usr/local/Caskroom
User applications|$HOME/Applications
Downloads|$HOME/Downloads
Device backups|$HOME/Library/Application Support/MobileSync/Backup
Xcode archives|$HOME/Library/Developer/Xcode/Archives
iOS simulators|$HOME/Library/Developer/CoreSimulator
Android SDK|$HOME/Library/Android/sdk
Android virtual devices|$HOME/.android/avd
Docker VM disks|$HOME/Library/Containers/com.docker.docker/Data/vms
Colima|$HOME/.colima
Lima|$HOME/.lima
OrbStack|$HOME/.orbstack
OrbStack app data|$HOME/Library/Group Containers/HUAQ24HBR6.dev.orbstack
Podman|$HOME/.local/share/containers
Minikube|$HOME/.minikube
Parallels|$HOME/Parallels
Virtual machines|$HOME/Virtual Machines.localized
UTM|$HOME/Library/Containers/com.utmapp.UTM
Ollama models|$HOME/.ollama/models
Hugging Face|$HOME/.cache/huggingface
LM Studio|$HOME/.lmstudio/models
Rust toolchains|$HOME/.rustup
EOF
}

_dm_measure_locations() {
    local dir=$1 label p result kb snapshots
    snapshots=$(run_timeout 6 tmutil listlocalsnapshots / 2>/dev/null) &&
        awk '/^com\.apple\.TimeMachine\./ { n++ } END { print n+0 }' <<< "$snapshots" > "$dir/snapshots"
    while IFS='|' read -r label p; do
        [[ -d $p && ! -L $p && $p != *[[:cntrl:]]* ]] || continue
        if [[ $p == "$HOME"/* ]]; then _dm_under_home "$p" || continue; fi
        if result=$(run_timeout "$SCAN_TIMEOUT" du -skx "$p" 2>/dev/null); then
            kb=${result%%$'\t'*}
            [[ $kb =~ ^[0-9]+$ ]] || continue
        else
            kb=-2; label="$label (incomplete)"
        fi
        printf '%s\t%s\t%s\t%s\n' "$p" "$label" "$(_dm_tilde "$p")" "$kb" >> "$dir/rows"
    done <<< "$(_dm_locations)"
}

# shellcheck disable=SC2034  # status read by ui_picker
_dm_locations_poll() {
    local count
    PICKER_BUSY=0 PICKER_NOTE='Read-only'
    kill -0 "$DM_LOCATIONS_PID" 2>/dev/null && PICKER_BUSY=1
    if [[ -s $DM_LOCATIONS_DIR/snapshots ]] && read -r count < "$DM_LOCATIONS_DIR/snapshots"; then
        PICKER_NOTE="$count local Time Machine snapshots"
    fi
}

_dm_inspect_disk() {
    DM_LOCATIONS_DIR=$(mktemp -d "$DM_DIR/locations.XXXXXX") || return 1
    : > "$DM_LOCATIONS_DIR/rows"
    _dm_measure_locations "$DM_LOCATIONS_DIR" </dev/null >/dev/null 2>&1 &
    DM_LOCATIONS_PID=$!
    ui_picker --single --sort size --verb reveal --poll _dm_locations_poll \
        --hint 'Read-only · Enter reveals in Finder' 'Disk locations' "$DM_LOCATIONS_DIR/rows"
    kill -0 "$DM_LOCATIONS_PID" 2>/dev/null && kill_tree "$DM_LOCATIONS_PID"
    wait "$DM_LOCATIONS_PID" 2>/dev/null
    DM_LOCATIONS_PID=''
    (( PICKER_CANCELLED )) && return 0
    local pick=${PICKER_RESULT[0]}
    [[ -d $pick && ! -L $pick ]] && open -R "$pick" 2>/dev/null
}
