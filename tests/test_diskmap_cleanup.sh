#!/usr/bin/env bash
# All inputs are in the test runner's temporary home. Stand-ins for external
# actions never talk to Finder, a Docker daemon, Xcode or a Go installation.
dm_fixture() {
    DM_DIR="$TEST_TMP/map"
    mkdir -p "$DM_DIR/recs.d"
    _dm_trash() { mv "$1" "$TEST_TMP/recovered"; }
    make_stub docker
    make_stub xcrun
    make_stub go
}

dm_blob() {
    mkdir -p "$1"
    dd if=/dev/zero of="$1/sample" bs=1024 count=1200 2>/dev/null
}

test_disk_map_discovery_finds_deep_project_markers_and_prunes() {
    dm_fixture
    local project="$HOME/Studio/clients/one/two/three/four/five/six/my app" p
    mkdir -p "$project"
    git -C "$project" init -q
    printf 'target/\n.venv/\nvenv/\n' > "$project/.gitignore"
    touch "$project/Cargo.toml"
    for p in target .venv venv; do dm_blob "$project/$p"; done
    touch "$project/.venv/pyvenv.cfg"
    mkdir -p "$project/target/nested/target"; touch "$project/target/nested/Cargo.toml"
    _dm_scan_projects
    assert "deep Rust build found" grep -Fxq "$project/target" "$DM_DIR/list_projects"
    assert "marked Python environment found" grep -Fxq "$project/.venv" "$DM_DIR/list_projects"
    assert "nested outputs and unmarked venv excluded" test "$(wc -l < "$DM_DIR/list_projects")" -eq 2
    refute "no marker means no cleanup" _dm_project_candidate "$project/venv"
}

test_disk_map_discovery_uses_individual_app_caches_without_cloud_data() {
    dm_fixture
    local base="$HOME/Library/Caches" p
    for p in Homebrew pip Yarn 'Example App' com.apple.bird CloudKit go-build; do dm_blob "$base/$p"; done
    ln -s "$HOME" "$base/linked"
    _dm_recs_row 00 appcache safe 'App cache'
    local file="$DM_DIR/recs.d/00.row"
    assert "separate rows for each permitted folder" test "$(wc -l < "$file")" -eq 4
    for p in Homebrew pip Yarn 'Example App'; do
        assert "exact cache location for $p" grep -Fq "$base/$p" "$file"
    done
    refute "no sync data, duplicate Go action or link" grep -Eq 'bird|CloudKit|go-build|linked' "$file"
    _dm_status "$base/com.apple.bird"
    assert "tile never recommends iCloud staging" test "$REPLY" = -
}

test_disk_map_discovery_checks_static_paths_and_trashes_only_one() {
    dm_fixture
    local p="$HOME/.yarn/berry/cache" other="$HOME/.bun/install/cache"
    dm_blob "$p"; dm_blob "$other"
    _dm_recs_row 00 jscache safe 'JS cache'
    assert "Yarn Berry is covered" grep -Fq "$p" "$DM_DIR/recs.d/00.row"
    local stamp; stamp=$(_dm_stamp "$p")
    assert "recoverable removal" _dm_apply jscache "$p" "$stamp"
    assert "only selected path went to Trash" test -e "$TEST_TMP/recovered/sample" -a -e "$other/sample"
    assert "moving to Trash does not free disk blocks" test "$TOTAL_FREED_KB" -eq 0
}

test_disk_map_discovery_rechecks_identity_and_refuses_unsafe_targets() {
    dm_fixture
    local p="$HOME/.npm/_cacache" stamp
    dm_blob "$p"
    stamp=$(_dm_stamp "$p")
    mv "$p" "$p.old"; dm_blob "$p"
    refute "replacement refused" _dm_apply npm "$p" "$stamp"
    refute "wrong group refused" _dm_apply npm "$HOME" "$(_dm_stamp "$HOME")"
    _dm_trash() { return 1; }
    refute "no permanent fallback" _dm_apply npm "$p" "$(_dm_stamp "$p")"
    assert "new files survive" test -e "$p/sample"
}

test_disk_map_discovery_scopes_docker_to_reclaimable_local_data() {
    dm_fixture
    _dm_docker_socket() { printf '%s' "$TEST_TMP/docker.sock"; }
    cat > "$TEST_TMP/bin/docker" <<'STUB'
#!/bin/bash
echo "$*" >> "$TEST_TMP/docker.log"
if [[ $* == *'system df'* ]]; then
    printf 'Containers\t0B (0%%)\nBuild Cache\t4.5GB (80%%)\nImages\t50MB (10%%)\nLocal Volumes\t1GB (25%%)\n'
fi
STUB
    _dm_recs_row 00 docker review Docker
    local file="$DM_DIR/recs.d/00.row"
    assert "only two reclaimable groups" test "$(wc -l < "$file")" -eq 2
    assert "build cache is opt-in" grep -q '^dockerbuild[[:space:]]review' "$file"
    refute "no volumes or zero-byte containers" grep -Eqi 'volume|containers' "$file"
    assert "local builder cleanup" _dm_apply dockerbuild "$TEST_TMP/docker.sock" -
    assert "pinned daemon + narrow command" grep -Fq -- "--host unix://$TEST_TMP/docker.sock builder prune -a -f" "$TEST_TMP/docker.log"
    refute "never run full teardown" grep -Eq 'volume|system prune|stop|rm ' "$TEST_TMP/docker.log"
}

test_disk_map_discovery_preserves_available_simulators() {
    dm_fixture
    local base="$HOME/Library/Developer/CoreSimulator/Devices" dead=12345678-1234-1234-1234-123456789ABC live=AAAAAAAA-1234-1234-1234-123456789ABC
    dm_blob "$base/$dead"; dm_blob "$base/$live"
    cat > "$TEST_TMP/bin/xcrun" <<'STUB'
#!/bin/bash
echo "$*" >> "$TEST_TMP/sims.log"
if [[ $* == *list* ]]; then cat "$TEST_TMP/devices.json"; fi
STUB
    printf '{"devices":{"runtime":[{"udid":"%s","isAvailable":false},{"udid":"%s","isAvailable":true}]}}' "$dead" "$live" > "$TEST_TMP/devices.json"
    _dm_recs_row 00 sims review Simulators
    assert "only unavailable device" grep -Fq "$dead" "$DM_DIR/recs.d/00.row"
    refute "bootable devices excluded" grep -Fq "$live" "$DM_DIR/recs.d/00.row"
    assert "delete the selected ID" _dm_apply sims "$base/$dead" "$(_dm_stamp "$base/$dead")"
    assert "single device" grep -Fxq "simctl delete $dead" "$TEST_TMP/sims.log"
    echo '{"devices":{}}' > "$TEST_TMP/devices.json"
    refute "availability checked again" _dm_apply sims "$base/$dead" "$(_dm_stamp "$base/$dead")"
    assert "no other delete or erase" test "$(grep -Ec 'delete|erase|shutdown' "$TEST_TMP/sims.log")" -eq 1
}

test_disk_map_discovery_read_only_locations_and_snapshots() {
    dm_fixture
    local backup="$HOME/Library/Application Support/MobileSync/Backup"
    dm_blob "$backup"
    _dm_locations() { printf 'Device backups|%s\n' "$backup"; }
    make_stub tmutil "com.apple.TimeMachine.2026-12-17-120000.local"
    make_stub open
    _dm_inspect_disk <<< '1' >/dev/null
    assert "snapshots counted" test "$(cat "$DM_LOCATIONS_DIR/snapshots")" = 1
    assert "backup is revealed in Finder" grep -Fxq "open -R $backup" "$TEST_TMP/calls.log"
    refute "backups are never cleanup candidates" _dm_allowed appcache "$backup"
    assert "no deletion" test -e "$backup/sample"
}

test_disk_map_discovery_separates_go_actions() {
    dm_fixture
    local path="$HOME/go/pkg/mod"
    dm_blob "$path"
    _dm_recs_row 00 gomod review 'Go downloads'
    assert "module cache is opt-in" grep -q '^gomod[[:space:]]review' "$DM_DIR/recs.d/00.row"
    assert "Go owns removal" _dm_apply gomod "$path" "$(_dm_stamp "$path")"
    assert "only selected cache" grep -Fxq 'go clean -modcache' "$TEST_TMP/calls.log"
    refute "cannot run Go against another path" _dm_apply gomod "$HOME" "$(_dm_stamp "$path")"
}

test_disk_map_discovery_cancel_and_confirm_one_target() {
    dm_fixture
    dm_blob "$HOME/.npm/_cacache"
    dm_blob "$HOME/.npm/_logs"
    _dm_recs_row 00 npm safe 'npm cache'
    _dm_recs_poll
    local output="$TEST_TMP/preview"
    refute "no automatic cleanup" _dm_recommend <<< $'1\nn\n' > "$output"
    assert "shows the exact path" grep -Fq \~/.npm/_cacache "$output"
    assert "the preview says how it cleans" grep -Fq 'Move to Trash' "$output"
    assert "cancel kept both" test -d "$HOME/.npm/_cacache" -a -d "$HOME/.npm/_logs"
    assert "confirmed" _dm_recommend <<< $'1\ny\nx' > "$output"
    assert "only selected item moved" test ! -e "$HOME/.npm/_cacache" -a -e "$HOME/.npm/_logs/sample"
    assert "no fake space saving" grep -q 'moved to Trash' "$output"
}

test_disk_map_discovery_empty_trash_requires_its_own_confirmation() {
    dm_fixture
    dm_blob "$HOME/.Trash"; dm_blob "$HOME/.npm/_cacache"
    _dm_recs_row 00 trash review 'Empty home Trash'
    _dm_recs_row 01 npm safe 'npm cache'
    _dm_recs_poll
    _clean_trash_dir() { echo "$1" > "$TEST_TMP/emptied"; }
    refute "yes alone is insufficient" _dm_recommend <<< $'1\ny\n' >/dev/null
    refute "cannot mix emptying and new moves" _dm_recommend <<< $'a\nEMPTY\n' >/dev/null
    assert "no actions ran" test ! -e "$TEST_TMP/emptied" -a ! -e "$TEST_TMP/recovered"
    assert "explicit request runs" _dm_recommend <<< $'1\nEMPTY\nx' >/dev/null
    assert "only measured home trash" grep -Fxq "$HOME/.Trash" "$TEST_TMP/emptied"
}

test_disk_map_discovery_keeps_redirected_paths_out_of_scan() {
    dm_fixture
    dm_blob "$TEST_TMP/elsewhere/_cacache"
    ln -s "$TEST_TMP/elsewhere" "$HOME/.npm"
    _dm_recs_row 00 npm safe 'npm cache'
    refute "symlinked parent skipped" test -s "$DM_DIR/recs.d/00.row"
    refute "offline/synced storage excluded" _dm_allowed appcache "$HOME/Library/Caches/com.apple.bird"
    refute "no wildcard under containers" _dm_allowed appcache "$HOME/Library/Containers/com.example.data"
    refute "no archive deletion" _dm_allowed xcode "$HOME/Library/Developer/Xcode/Archives"
    refute "no arbitrary job key" _dm_allowed unknown "$HOME/Downloads"
}

test_disk_map_discovery_tool_command_needs_typed_confirmation() {
    dm_fixture
    dm_blob "$HOME/Library/Caches/go-build"
    _dm_recs_row 00 gobuild review 'Go build cache'
    _dm_recs_poll
    local output="$TEST_TMP/preview"
    refute "a plain yes cannot run tools" _dm_recommend <<< $'1\ny\n' > "$output"
    assert "preview identifies the command" grep -Fq 'go clean -cache' "$output"
    assert "no command ran" test ! -f "$TEST_TMP/calls.log"
    assert "explicit confirmation runs the command" _dm_recommend <<< $'1\nRUN\nx' > "$output"
    assert "one action ran" grep -Fxq 'go clean -cache' "$TEST_TMP/calls.log"
}

test_disk_map_discovery_protects_active_environments_and_nested_repositories() {
    dm_fixture
    local p="$HOME/Studio/app/.venv"
    mkdir -p "$p"
    git -C "$HOME/Studio/app" init -q
    echo .venv > "$HOME/Studio/app/.gitignore"
    touch "$p/pyvenv.cfg"
    export VIRTUAL_ENV=$p
    refute "active environment stays" _dm_project_candidate "$p"
    unset VIRTUAL_ENV
    assert "inactive, marked and ignored" _dm_project_candidate "$p"
    mkdir -p "$p/child/.git"
    refute "nested repository stays" _dm_project_candidate "$p"
}
