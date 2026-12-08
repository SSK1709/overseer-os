#!/bin/bash
# Overseer OS: install a build into build/Sentient OS.app, relaunch it, and check everything the
# fork depends on. Exits 1, listing what failed, if any check fails.
#
#   Scripts/overseer_deploy.sh               build from this checkout, then install and check
#   Scripts/overseer_deploy.sh --app PATH    install an app that's already built (the updater's)
#
# Checks: the code signature, the designated requirement (the fork's own identifier and team),
# the Team ID, the wake helper running and armed, the 3:00 wake scheduled, and the login item
# enabled. Doc: Sentient OS macOS/Overseer/Updates/Documentation - Sentient Updates.md
set -u
REPO="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
DERIVED="${OVERSEER_DERIVED_DATA:-$HOME/Library/Application Support/SentientOS/Updates/DerivedData}"
BUNDLE_ID="com.overseeros.app"
TEAM="2UT5YJ255C"
APP=""
if [ "${1:-}" = "--app" ]; then APP="${2:?--app needs a path}"; fi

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
mkdir -p build
rm -rf "build/Sentient OS.app" && ditto "$APP" "build/Sentient OS.app" && open "build/Sentient OS.app" \
    || { echo "FAILED: couldn't install the app"; exit 1; }
sleep "${OVERSEER_SETTLE_SECONDS:-25}"

A="build/Sentient OS.app"
failed=()
check() { if eval "$2" >/dev/null 2>&1; then echo "ok: $1"; else echo "FAILED: $1"; failed+=("$1"); fi; }
check "code signature" "codesign --verify --deep --strict \"$A\""
check "designated requirement" "[ \"\$(codesign -dr - \"$A\" 2>&1 | grep -c 'identifier \"$BUNDLE_ID\".*WUZF9VTQZ6')\" = 1 ]"
check "Team ID $TEAM" "codesign -dv \"$A\" 2>&1 | grep -q 'TeamIdentifier=$TEAM'"
check "wake helper running" "launchctl print system/$BUNDLE_ID.WakeHelper 2>/dev/null | grep -m1 'state =' | grep -q running"
check "wake helper armed" "tail -1 \"$HOME/Library/Logs/SentientOS/scheduler.log\" | grep -q 'armed for'"
check "3:00 wake scheduled" "pmset -g sched | grep -q \"03:00:00 by 'pmset'\""
check "login item enabled" "perl -e 'alarm 100; exec @ARGV' sfltool dumpbtm 2>/dev/null | grep -B2 -A14 'Identifier: 16.$BUNDLE_ID.WakeHelper' | grep -m1 Disposition | grep -q 'enabled, allowed'"
check "app running" "pgrep -f 'build/Sentient OS.app/Contents/MacOS/Sentient OS'"

if [ ${#failed[@]} -gt 0 ]; then echo "Deploy checks failed: ${failed[*]}"; exit 1; fi
echo "Deployed and verified."
