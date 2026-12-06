#!/bin/bash
# TerminaPro's updater. A LaunchAgent runs this every few minutes on every Mac.
#
#   main  is production. Whatever is merged there is what every Mac should be running.
#   dist  holds one commit: the signed app built from main, plus a manifest.
#
# A Mac with the role "builder" (the one that holds the Developer ID certificate) notices
# when main has moved, tests and builds it, and publishes the signed app to dist. Every
# Mac, builder included, then installs whatever dist holds if it is not already running it.
#
# Nothing is installed unless it is signed by the expected team and matches its checksum.
set -uo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin
export GIT_TERMINAL_PROMPT=0
export GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ConnectTimeout=15"

STATE="$HOME/Library/Application Support/TerminaPro"
LOG_DIR="$HOME/Library/Logs/TerminaPro"
LOG="$LOG_DIR/update.log"
REPO="${TERMINAPRO_REPO:-git@github.com:MattnCTRL/terminapro.git}"
TEAM="H8DRV6UU4M"
BUNDLE_ID="com.nublear.terminapro"
APP="/Applications/TerminaPro.app"
DIST="$STATE/dist"

mkdir -p "$STATE/bin" "$LOG_DIR"
log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG"; }
plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist" 2>/dev/null; }
manifest() { sed -n "s/^$1=//p" "$DIST/manifest.txt" 2>/dev/null | head -n 1; }

role=$(cat "$STATE/role" 2>/dev/null || echo consumer)

# One run at a time. A lock left by a run that died is cleared after 30 minutes.
LOCK="$STATE/update.lock"
if ! mkdir "$LOCK" 2>/dev/null; then
    if [ -n "$(find "$LOCK" -maxdepth 0 -mmin +30 2>/dev/null)" ]; then
        rmdir "$LOCK" 2>/dev/null
        mkdir "$LOCK" 2>/dev/null || exit 0
    else
        exit 0
    fi
fi
trap 'rmdir "$LOCK" 2>/dev/null' EXIT

# Keep the log from growing without limit.
if [ -f "$LOG" ] && [ "$(wc -l < "$LOG")" -gt 2000 ]; then
    tail -n 1000 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"
fi

# Brings the local copy of the dist branch up to date. Fails quietly if dist does not exist yet.
fetch_dist() {
    if [ ! -d "$DIST/.git" ]; then
        git init -q "$DIST" && git -C "$DIST" remote add origin "$REPO" || return 1
    fi
    git -C "$DIST" fetch -q --depth 1 origin dist 2>/dev/null || return 1
    git -C "$DIST" reset -q --hard FETCH_HEAD
}

# Builder only: if main has moved past what is published, build it and publish it.
build_release() {
    local src="$STATE/builder" target published work sha version team
    if [ ! -d "$src/.git" ]; then
        git clone -q --branch main "$REPO" "$src" || { log "builder: could not clone $REPO"; return 1; }
    fi
    git -C "$src" fetch -q origin main || { log "builder: could not reach the repository"; return 1; }
    target=$(git -C "$src" rev-parse origin/main)
    published=$(manifest commit)
    [ "$target" = "$published" ] && return 0
    # A commit that failed to build is not retried every five minutes; a new commit clears it.
    [ "$target" = "$(cat "$STATE/failed-commit" 2>/dev/null)" ] && return 0

    log "builder: main is at ${target:0:7} (published: ${published:0:7}); building"
    git -C "$src" reset -q --hard "$target"
    local buildlog="$LOG_DIR/build-${target:0:7}.log"
    if ! ( cd "$src" && swift test ) > "$buildlog" 2>&1; then
        echo "$target" > "$STATE/failed-commit"
        log "builder: tests FAILED for ${target:0:7}; nothing published. See $buildlog"
        return 1
    fi
    if ! ( cd "$src" && ./scripts/build-app.sh ) >> "$buildlog" 2>&1; then
        echo "$target" > "$STATE/failed-commit"
        log "builder: build FAILED for ${target:0:7}; nothing published. See $buildlog"
        return 1
    fi
    team=$(codesign -dv "$src/build/TerminaPro.app" 2>&1 | sed -n 's/^TeamIdentifier=//p')
    if [ "$team" != "$TEAM" ]; then
        echo "$target" > "$STATE/failed-commit"
        log "builder: the build is not signed by team $TEAM (got '${team:-none}'); nothing published"
        return 1
    fi

    work="$STATE/publish"
    rm -rf "$work" && mkdir -p "$work"
    ditto -c -k --keepParent "$src/build/TerminaPro.app" "$work/TerminaPro.zip"
    sha=$(shasum -a 256 "$work/TerminaPro.zip" | cut -d' ' -f1)
    version=$(plist "$src/build/TerminaPro.app" CFBundleShortVersionString)
    {
        echo "commit=$target"
        echo "version=$version"
        echo "sha256=$sha"
        echo "built_at=$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
    } > "$work/manifest.txt"
    # dist is a single commit, replaced each time, so the repository does not fill with old builds.
    if ( cd "$work" && git init -q -b dist && git add -A \
            && git -c user.name="TerminaPro builder" -c user.email="builder@terminapro.invalid" \
                commit -q -m "TerminaPro $version (${target:0:7})" \
            && git push -q -f "$REPO" dist:dist ) >> "$buildlog" 2>&1; then
        rm -f "$STATE/failed-commit"
        log "builder: published TerminaPro $version (${target:0:7})"
    else
        log "builder: built ${target:0:7} but could not publish it. See $buildlog"
        return 1
    fi
    rm -rf "$work"
}

# Every Mac: install what dist holds, if this Mac is not already running it.
install_release() {
    [ -f "$DIST/manifest.txt" ] && [ -f "$DIST/TerminaPro.zip" ] || return 0
    local commit sha installed applied actual tmp new team id embedded running version
    commit=$(manifest commit)
    sha=$(manifest sha256)
    version=$(manifest version)
    [ -n "$commit" ] && [ -n "$sha" ] || { log "the published manifest is incomplete; not installing"; return 1; }

    installed=$(plist "$APP" TerminaProCommit)
    [ "$installed" = "$commit" ] && return 0
    # A build made by hand from uncommitted work is left alone until a newer release appears.
    applied=$(cat "$STATE/applied-commit" 2>/dev/null)
    case "$installed" in *-dirty) [ "$applied" = "$commit" ] && return 0 ;; esac

    actual=$(shasum -a 256 "$DIST/TerminaPro.zip" | cut -d' ' -f1)
    if [ "$actual" != "$sha" ]; then
        log "REFUSED ${commit:0:7}: the download does not match its checksum"
        return 1
    fi
    tmp=$(mktemp -d)
    ditto -x -k "$DIST/TerminaPro.zip" "$tmp"
    new="$tmp/TerminaPro.app"
    team=$(codesign -dv "$new" 2>&1 | sed -n 's/^TeamIdentifier=//p')
    id=$(codesign -dv "$new" 2>&1 | sed -n 's/^Identifier=//p')
    embedded=$(plist "$new" TerminaProCommit)
    if ! codesign --verify --deep --strict "$new" 2>/dev/null \
        || [ "$team" != "$TEAM" ] || [ "$id" != "$BUNDLE_ID" ] || [ "$embedded" != "$commit" ]; then
        log "REFUSED ${commit:0:7}: signature check failed (team '${team:-none}', id '${id:-none}', commit '${embedded:0:7}')"
        rm -rf "$tmp"
        return 1
    fi

    running=$(pgrep -x TerminaPro | head -n 1)
    if [ -n "$running" ]; then
        pkill -x TerminaPro
        sleep 1
    fi
    rm -rf "$APP"
    ditto "$new" "$APP"
    rm -rf "$tmp"
    echo "$commit" > "$STATE/applied-commit"

    # The updater updates itself too. Written beside, then moved into place, so the copy
    # of this script that is running right now is not disturbed.
    if [ -f "$APP/Contents/Resources/update.sh" ]; then
        cp "$APP/Contents/Resources/update.sh" "$STATE/bin/update.sh.new" \
            && chmod +x "$STATE/bin/update.sh.new" \
            && mv "$STATE/bin/update.sh.new" "$STATE/bin/update.sh"
    fi

    # Reopen only if it was open: if you quit it on purpose, it stays quit.
    [ -n "$running" ] && open "$APP"
    log "installed TerminaPro $version (${commit:0:7}); was ${installed:0:7}"
}

fetch_dist
if [ "$role" = "builder" ]; then
    build_release && fetch_dist
fi
install_release
date '+%Y-%m-%d %H:%M:%S' > "$STATE/last-check"
exit 0
