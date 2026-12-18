#!/usr/bin/env bash
# Exact home-relative cache roots. Discovery, tile colours and the final
# permission check use this same list. No arbitrary path from the UI is trusted.
_dm_rec_paths() {
    local p
    case $1 in
        trash)    printf '%s\n' "$HOME/.Trash" ;;
        npm)      printf '%s\n' "$HOME"/.npm/{_cacache,_npx,_logs} ;;
        jscache)  printf '%s\n' "$HOME"/.yarn/{cache,berry/cache} "$HOME/.cache/yarn" \
                                "$HOME/Library/pnpm/store" "$HOME/.pnpm-store" "$HOME/.bun/install/cache" ;;
        gradle)   printf '%s\n' "$HOME"/.gradle/{caches,wrapper/dists} "$HOME/.m2/repository" ;;
        xcode)    printf '%s\n' "$HOME"/Library/Developer/Xcode/{DerivedData,DocumentationCache} \
                                "$HOME/Library/Developer/CoreSimulator/Caches" ;;
        support)  for p in iOS watchOS tvOS visionOS; do
                      printf '%s\n' "$HOME/Library/Developer/Xcode/$p DeviceSupport"
                  done ;;
        tools)    for p in uv pip pipenv puppeteer chrome-devtools-mcp selenium node-gyp pypoetry \
                           pre-commit turbo Cypress playwright deno; do
                      printf '%s\n' "$HOME/.cache/$p"
                  done ;;
        cargo)    printf '%s\n' "$HOME"/.cargo/{registry,git} ;;
        logs)     printf '%s\n' "$HOME/Library/Logs" ;;
        gobuild)  printf '%s\n' "$HOME/Library/Caches/go-build" ;;
        gomod)    printf '%s\n' "$HOME/go/pkg/mod" ;;
        appcache)
            _dm_under_home "$HOME/Library/Caches" || return 1
            for p in "$HOME"/Library/Caches/*; do
                [[ -d $p ]] && _dm_app_cache "$p" && printf '%s\n' "$p"
            done ;;
        projects) cat "$DM_DIR/list_projects" ;;
    esac
}

_dm_app_cache() {
    [[ ${1%/*} == "$HOME/Library/Caches" && ${1##*/} != .* && ${1##*/} != go-build &&
       ! $1 =~ $SWEEP_SKIP_RE ]] && _dm_under_home "$1"
}

# A project output must be reproducible, ignored, untracked and inside home.
# Check again just before the move, including the project-specific marker.
_dm_project_candidate() {
    local p=$1 parent=${1%/*} name=${1##*/} marker tracked recent nested
    _dm_under_home "$p" && [[ -d $p && ! -e $p/.git ]] || return 1
    case $p in
        "$HOME"/Library/*|"$HOME"/Downloads/*|"$HOME"/Pictures/*|"$HOME"/Music/*|\
        "$HOME"/Movies/*|"$HOME"/Applications/*|"$HOME"/.*/*|*/.git/*|*/.claude/worktrees/*) return 1 ;;
    esac
    case $name in
        node_modules)
            recent=$(find "$parent" -maxdepth 1 -mtime -30 -print -quit 2>/dev/null) || return 1
            [[ -z $recent ]] || return 1
            marker="$parent/package.json" ;;
        .next|.turbo) marker="$parent/package.json" ;;
        target) marker="$parent/Cargo.toml" ;;
        .venv|venv) marker="$p/pyvenv.cfg" ;;
        *) return 1 ;;
    esac
    [[ -f $marker && ! -L $marker ]] || return 1
    [[ -z ${VIRTUAL_ENV:-} || ! $p -ef $VIRTUAL_ENV ]] || return 1
    [[ -z ${PROJECT_KEEP_RE:-} || ! $p =~ $PROJECT_KEEP_RE ]] || return 1
    git -C "$parent" check-ignore -q -- "$name" 2>/dev/null || return 1
    tracked=$(git -C "$parent" ls-files -- "$name" 2>/dev/null) || return 1
    [[ -z $tracked ]] || return 1
    nested=$(find -x "$p" -maxdepth 4 -name .git -print -quit 2>/dev/null) || return 1
    [[ -z $nested ]]
}

# Search visible project trees at any depth. Do not descend into an output,
# cross filesystems, follow links, or pass line breaks through the TSV format.
_dm_scan_projects() {
    local p
    mkdir -p "$DM_DIR/recs.d"
    : > "$DM_DIR/list_projects"
    run_timeout "$SCAN_TIMEOUT" find -x "$HOME" -mindepth 1 -type d \
        \( -name Library -o -path "$HOME/Downloads" -o -path "$HOME/Pictures" \
           -o -path "$HOME/Movies" -o -path "$HOME/Music" -o -path "$HOME/Applications" \
           -o -name '*.app' -o -name '*.photoslibrary' \) -prune -o \
        -type d \( -name node_modules -o -name .next -o -name .turbo -o -name target \
                     -o -name .venv -o -name venv \) -prune -print0 -o \
        -type d -name '.*' -prune > "$DM_DIR/devscan" 2>/dev/null || : > "$DM_DIR/recs.d/partial"

    while IFS= read -r -d '' p; do
        _dm_project_candidate "$p" && printf '%s\n' "$p" >> "$DM_DIR/list_projects"
    done < "$DM_DIR/devscan"
    return 0
}

# One group per background job. "review" rows never start checked.
_dm_recs_table() {
    cat <<'RECS'
trash|review|Permanently empty home Trash
npm|safe|npm cache
jscache|safe|JS package cache
gradle|review|Gradle or Maven downloads
xcode|safe|Xcode cache
support|review|Xcode device support
tools|safe|Tool cache
cargo|review|Cargo downloads
appcache|safe|App cache
logs|review|User logs
projects|review|Project output
gobuild|review|Go build cache
gomod|review|Go module downloads
sims|review|Unavailable simulator
docker|review|Docker Desktop
RECS
}

# Only well-known disposable caches are preselected. Third-party apps may
# store offline content in their caches, so all others require review.
_dm_cache_risk() {
    case ${1##*/} in
        Homebrew|pip|uv|pypoetry|pnpm|Yarn|Cypress|ms-playwright) REPLY=safe ;;
        *) REPLY=review ;;
    esac
}

_dm_stamp() {
    _dm_under_home "$1" && [[ $1 != "$HOME" && -d $1 && -O $1 ]] || return 1
    stat -f '%d:%i:%c:%m' "$1" 2>/dev/null
}

_dm_allowed() {
    local key=$1 p=$2
    case $key in
        projects) _dm_project_candidate "$p" ;;
        appcache) _dm_app_cache "$p" ;;
        sims) [[ ${p%/*} == "$HOME/Library/Developer/CoreSimulator/Devices" ]] &&
              _dm_dead_devices | grep -Fx -- "${p##*/}" >/dev/null ;;
        npm|jscache|gradle|xcode|support|tools|cargo|logs|gobuild|gomod|trash)
            _dm_rec_paths "$key" | grep -Fx -- "$p" >/dev/null ;;
        *) return 1 ;;
    esac
}
