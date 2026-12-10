#!/bin/bash
# Overseer OS: install a build into build/Sentient OS.app, relaunch it, and check everything the
# fork depends on. Exits 1, listing what failed, if any check fails.
#
#   Scripts/overseer_deploy.sh               build from this checkout, then install and check
#   Scripts/overseer_deploy.sh --app PATH    install an app that's already built (the updater's)
#   Scripts/overseer_deploy.sh --rollback    put back the build that was installed before this one
#
# Every install keeps the app it replaces in Updates/Previous (with what it was: version, build,
# commit), so a bad build or update can be undone. Rolling back swaps the two, so rolling back
# again returns to where you were.
#
# Signing comes from Sentient OS's own Signing.xcconfig and your gitignored Signing.local.xcconfig
# (DEVELOPMENT_TEAM); the bundle ID from the Xcode project. Nothing here is specific to one Mac.
#
# Checks: the code signature, the designated requirement (the fork's identifier, signed with a real
# certificate so privacy grants survive rebuilds), the Team ID, the wake helper running and armed,
# the 3:00 wake scheduled, and the login item enabled.
# Doc: Sentient OS macOS/Overseer/Updates/Documentation - Sentient Updates.md
set -u
REPO="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
DERIVED="${OVERSEER_DERIVED_DATA:-$HOME/Library/Application Support/SentientOS/Updates/DerivedData}"
BUNDLE_ID="${OVERSEER_BUNDLE_ID:-$(grep -m1 'PRODUCT_BUNDLE_IDENTIFIER = ' "Sentient OS macOS.xcodeproj/project.pbxproj" | sed 's/.*= *//; s/;.*//')}"
# The local file is included last, so its team wins.
TEAM="${OVERSEER_TEAM:-$(grep -hE '^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=' Signing.xcconfig Signing.local.xcconfig 2>/dev/null | tail -1 | sed 's/.*=[[:space:]]*//; s/[[:space:]]*$//')}"
[ -n "$BUNDLE_ID" ] && [ -n "$TEAM" ] || { echo "FAILED: no bundle ID or signing team (see Signing.local.xcconfig)"; exit 1; }
UPDATES="${OVERSEER_UPDATES_DIR:-$HOME/Library/Application Support/SentientOS/Updates}"
PREV="$UPDATES/Previous"
APP=""
ROLLBACK=0
case "${1:-}" in
    --app) APP="${2:?--app needs a path}" ;;
    --rollback) ROLLBACK=1 ;;
esac

# describe APP COMMIT: what a build is, as JSON (version, build, commit, when installed).
describe() {   # describe APP COMMIT [WHEN]
    local info="$1/Contents/Info.plist"
    printf '{"version": "%s", "build": "%s", "commit": "%s", "installed": %s}\n' \
        "$(plutil -extract CFBundleShortVersionString raw "$info" 2>/dev/null)" \
        "$(plutil -extract CFBundleVersion raw "$info" 2>/dev/null)" "$2" "${3:-$(date +%s)}"
}

if [ $ROLLBACK = 1 ]; then
    [ -d "$PREV/Sentient OS.app" ] || { echo "FAILED: there's no previous build to roll back to"; exit 1; }
    STAGE="$UPDATES/rollback-stage"
    rm -rf "$STAGE" && mkdir -p "$STAGE" && mv "$PREV/Sentient OS.app" "$STAGE/" || { echo "FAILED: couldn't set the previous build aside"; exit 1; }
    cp "$PREV/build.json" "$STAGE/build.json" 2>/dev/null
    APP="$STAGE/Sentient OS.app"
fi

if [ -z "$APP" ]; then
    LOG="$DERIVED/../build.log"
    mkdir -p "$DERIVED"
    xcodebuild -project "Sentient OS macOS.xcodeproj" -scheme "Sentient OS macOS" -configuration Debug \
        -destination 'platform=macOS' -derivedDataPath "$DERIVED" build > "$LOG" 2>&1
    if ! grep -q "BUILD SUCCEEDED" "$LOG"; then
        echo "FAILED: build (see $LOG)"; grep -E "error:" "$LOG" | sort -u | head -20; exit 1
    fi
    APP="$DERIVED/Build/Products/Debug/Sentient OS.app"
fi
[ -d "$APP" ] || { echo "FAILED: no app at $APP"; exit 1; }

osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1; sleep 3
pkill -f "build/Sentient OS.app/Contents/MacOS" 2>/dev/null; sleep 1
mkdir -p build "$PREV"
# Keep what's installed as the previous build, with its record.
if [ -d "build/Sentient OS.app" ]; then
    rm -rf "$PREV/Sentient OS.app" && mv "build/Sentient OS.app" "$PREV/Sentient OS.app"
    if [ -f "$UPDATES/installed.json" ]; then cp "$UPDATES/installed.json" "$PREV/build.json"
    else describe "$PREV/Sentient OS.app" "" "$(stat -f %m "$PREV/Sentient OS.app")" > "$PREV/build.json"; fi
fi
if ! ditto "$APP" "build/Sentient OS.app"; then
    rm -rf "build/Sentient OS.app"; mv "$PREV/Sentient OS.app" "build/Sentient OS.app" 2>/dev/null
    echo "FAILED: couldn't install the app (the one you had is back)"; exit 1
fi
if [ $ROLLBACK = 1 ] && [ -f "$STAGE/build.json" ]; then cp "$STAGE/build.json" "$UPDATES/installed.json"
elif [ $ROLLBACK = 1 ]; then describe "build/Sentient OS.app" "" > "$UPDATES/installed.json"
else
    commit="$(git rev-parse --short HEAD 2>/dev/null)"
    [ -n "$(git status --porcelain --untracked-files=no 2>/dev/null)" ] && commit="$commit+changes"
    describe "build/Sentient OS.app" "$commit" > "$UPDATES/installed.json"
fi
[ $ROLLBACK = 1 ] && rm -rf "$STAGE"
open "build/Sentient OS.app" || { echo "FAILED: couldn't open the app"; exit 1; }
sleep "${OVERSEER_SETTLE_SECONDS:-25}"

A="build/Sentient OS.app"
failed=()
check() { if eval "$2" >/dev/null 2>&1; then echo "ok: $1"; else echo "FAILED: $1"; failed+=("$1"); fi; }
check "code signature" "codesign --verify --deep --strict \"$A\""
check "designated requirement" "codesign -dr - \"$A\" 2>&1 | grep -q 'identifier \"$BUNDLE_ID\" and anchor apple generic and certificate leaf'"
check "Team ID $TEAM" "codesign -dv \"$A\" 2>&1 | grep -q 'TeamIdentifier=$TEAM'"
check "wake helper running" "launchctl print system/$BUNDLE_ID.WakeHelper 2>/dev/null | grep -m1 'state =' | grep -q running"
check "wake helper armed" "tail -1 \"$HOME/Library/Logs/SentientOS/scheduler.log\" | grep -q 'armed for'"
check "3:00 wake scheduled" "pmset -g sched | grep -q \"03:00:00 by 'pmset'\""
check "login item enabled" "perl -e 'alarm 100; exec @ARGV' sfltool dumpbtm 2>/dev/null | grep -B2 -A14 'Identifier: 16.$BUNDLE_ID.WakeHelper' | grep -m1 Disposition | grep -q 'enabled, allowed'"
check "app running" "pgrep -f 'build/Sentient OS.app/Contents/MacOS/Sentient OS'"

if [ ${#failed[@]} -gt 0 ]; then echo "Deploy checks failed: ${failed[*]}"; exit 1; fi
echo "Deployed and verified."
