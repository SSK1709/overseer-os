#!/bin/bash
# Overseer OS: bring Sentient OS's updates into the fork.
#
#   overseer_update.sh check     fetch Sentient OS; say whether there's anything new (changes nothing)
#   overseer_update.sh run       merge what's new into a copy of `custom` (its own worktree), build it
#                                and run the tests; ends "ready" or "problem"
#   overseer_update.sh install   move `custom` up to the ready merge, install the app and check it
#                                (the app quits and relaunches); ends "updated" or "problem"
#   overseer_update.sh handoff   open Claude Code on the current problem
#   overseer_update.sh rollback  put back the build installed before the current one (the app quits
#                                and relaunches; rolling back again returns); ends "rolledBack"
#
# Your checkout is never touched until install, and install only fast-forwards `custom` when it's
# checked out with nothing uncommitted. A problem (a conflict, a failed build, a failing test, a
# failed check after installing) leaves everything where it was, writes a report and hands it to
# Claude Code: this project's Claude chat is resumed with the report (in a forked copy if that
# chat is open right now), in a Terminal window, so you see and approve what it does.
#
# Status: $UPDATES/status.json, read by the app (SentientUpdater). Logs: $UPDATES/logs/.
# Doc: Sentient OS macOS/Overseer/Updates/Documentation - Sentient Updates.md
set -u
SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
REPO="${OVERSEER_REPO:-$(cd "$(dirname "$0")/.." && pwd)}"
UPDATES="${OVERSEER_UPDATES_DIR:-$HOME/Library/Application Support/SentientOS/Updates}"
REMOTE="${OVERSEER_REMOTE:-upstream}"
UPSTREAM_BRANCH="${OVERSEER_UPSTREAM_BRANCH:-main}"
FORK="${OVERSEER_FORK_BRANCH:-custom}"
MIRROR="${OVERSEER_MIRROR_BRANCH:-main}"
WORKTREE="$UPDATES/worktree"
STATUS="$UPDATES/status.json"
REPORT="$UPDATES/problem.md"
KNOWN_FAILURES="Scripts/overseer_known_test_failures.txt"
SUITES="Scripts/overseer_test_suites.txt"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

mkdir -p "$UPDATES/logs"
MODE="${1:-run}"
LOG="$UPDATES/logs/$(date +%Y-%m-%d_%H%M%S)-$MODE.log"
exec >>"$LOG" 2>&1
echo "== overseer_update $MODE at $(date)"
cd "$REPO" || exit 1

# ---- status -------------------------------------------------------------------------------------
# status STATE STEP SUMMARY: rewrites status.json, keeping the fields this run doesn't know.
status() {
    STATE="$1" STEP="$2" SUMMARY="$3" python3 - "$STATUS" <<'EOF'
import json, os, sys, time
path = sys.argv[1]
try: d = json.load(open(path))
except Exception: d = {}
now = time.time()
d.update(state=os.environ["STATE"], step=os.environ["STEP"], summary=os.environ["SUMMARY"], updated=now)
for key in ("BRANCH", "UPSTREAM", "VERSION", "COMMITS", "LOG", "REPORT", "BUILT"):
    if os.environ.get("S_" + key) is not None: d[key.lower()] = os.environ["S_" + key]
if os.environ["STATE"] in ("upToDate", "ready", "problem", "updated", "postponed") and os.environ.get("S_CHECKED"):
    d["checked"] = now
if os.environ["STATE"] != "problem": d.pop("report", None)
tmp = path + ".tmp"; json.dump(d, open(tmp, "w"), indent=1); os.replace(tmp, path)
EOF
    echo "-- status: $1 / $2: $3"
}
export S_LOG="$LOG"

# ---- one at a time ------------------------------------------------------------------------------
LOCK="$UPDATES/lock"
if ! mkdir "$LOCK" 2>/dev/null; then
    if kill -0 "$(cat "$LOCK/pid" 2>/dev/null)" 2>/dev/null; then echo "another update is running"; exit 3; fi
    rm -rf "$LOCK"; mkdir "$LOCK" || exit 3
fi
echo $$ > "$LOCK/pid"
trap 'rm -rf "$LOCK"' EXIT

version_of() {   # MARKETING_VERSION (build N) at a commit
    git show "$1:Sentient OS macOS.xcodeproj/project.pbxproj" 2>/dev/null | python3 -c '
import re, sys
s = sys.stdin.read()
v = re.search(r"MARKETING_VERSION = ([^;]+);", s); b = re.search(r"CURRENT_PROJECT_VERSION = ([^;]+);", s)
print((v.group(1) if v else "?") + (" (build " + b.group(1) + ")" if b else ""))'
}

# ---- Claude Code --------------------------------------------------------------------------------
session_id() {
    if [ -n "${OVERSEER_CLAUDE_SESSION:-}" ]; then echo "$OVERSEER_CLAUDE_SESSION"
    elif [ -s "$UPDATES/claude-session" ]; then tr -d ' \n' < "$UPDATES/claude-session"
    fi
}

q() { local s=${1//\'/\'\\\'\'}; printf "'%s'" "$s"; }   # single-quoted for the shell

handoff() {
    [ -s "$REPORT" ] || { echo "no problem to hand off"; return 1; }
    local id prompt flags="" claude
    id="$(session_id)"
    claude="$(command -v claude || echo claude)"
    prompt="Overseer's automatic Sentient OS update stopped and needs you. Read the report at \"$REPORT\" first. Fix it in the update worktree \"$WORKTREE\" (branch $(git -C "$WORKTREE" branch --show-current 2>/dev/null || echo 'see the report')), not in my checkout. Then finish the way every change here is finished: build, run the test suites, commit to that branch (code and docs as separate commits, with the features document updated), and run \"$REPO/Scripts/overseer_update.sh install\", which moves custom up to it, deploys and verifies the permissions. Tell me what broke and what you changed."
    if [ -n "$id" ]; then
        local open="${OVERSEER_SESSION_OPEN:-}"
        # (ps, not pgrep: pgrep can't see the Claude app's arguments)
        if [ -z "$open" ]; then ps -ax -o command= | grep -qE -- "--resume[= ]$id( |$)" && open=1 || open=0; fi
        # The chat is open in the Claude app: two writers on one transcript would corrupt it, so
        # resume a copy that has all of its context instead.
        [ "$open" = 1 ] && flags="--fork-session"
        CMD="cd $(q "$REPO") && $(q "$claude") --resume $id $flags $(q "$prompt")"
    else
        CMD="cd $(q "$REPO") && $(q "$claude") $(q "$prompt")"
    fi
    local file="$UPDATES/handoff.command"
    printf '#!/bin/zsh -l\n# Overseer OS: Sentient update problem, %s\n%s\n' "$(date)" "$CMD" > "$file"
    chmod +x "$file"
    echo "handoff: $CMD"
    if [ -n "${OVERSEER_HANDOFF_CMD:-}" ]; then eval "$OVERSEER_HANDOFF_CMD \"\$file\""
    else open -a Terminal "$file"; fi
}

problem() {   # problem STEP SUMMARY DETAILS
    local step="$1" summary="$2" details="$3"
    {
        echo "# Sentient OS update problem: $step"
        echo
        echo "$summary"
        echo
        echo "- When: $(date)"
        if [ "$step" != rollback ]; then
            echo "- Merging: $REMOTE/$UPSTREAM_BRANCH ${S_UPSTREAM:-} (Sentient OS ${S_VERSION:-?}) into $FORK"
            echo "- Update branch: ${S_BRANCH:-none}, worktree: $WORKTREE"
        fi
        echo "- Your checkout ($REPO) and the installed app were left as they were."
        echo "- Full log: $LOG"
        echo
        echo "## Sentient OS commits in this update"
        echo '```'; echo "${S_COMMITS:-?}"; echo '```'
        echo
        echo "## Details"
        echo '```'; echo "$details" | head -150; echo '```'
    } > "$REPORT"
    S_REPORT="$REPORT" status problem "$step" "$summary"
    if [ "${OVERSEER_NO_HANDOFF:-}" != 1 ]; then handoff; fi
}

# ---- the steps ----------------------------------------------------------------------------------
fetch() {
    [ "${QUIET_FETCH:-}" = 1 ] || status checking fetch "Looking for Sentient OS updates…"
    if ! out="$(git fetch --quiet "$REMOTE" 2>&1)"; then
        echo "$out"; [ "${QUIET_FETCH:-}" = 1 ] && exit 1
        status offline fetch "Couldn't reach Sentient OS on GitHub. Trying again later."; exit 1
    fi
    UP="$(git rev-parse "$REMOTE/$UPSTREAM_BRANCH")"
    export S_UPSTREAM="${UP:0:7}" S_VERSION="$(version_of "$UP")"
    export S_COMMITS="$(git log --oneline "$FORK..$UP" | head -40)"
}

up_to_date() { git merge-base --is-ancestor "$UP" "$FORK"; }

cmd_check() {
    fetch
    if up_to_date; then S_CHECKED=1 status upToDate check "Up to date with Sentient OS $S_VERSION."
    else S_CHECKED=1 status available check "Sentient OS $S_VERSION is available ($(echo "$S_COMMITS" | grep -c .) new commits)."; fi
}

run_tests() {   # in the worktree; prints the failures, returns 1 if any aren't known
    local base="$1" dir="$UPDATES/tests" names=() t
    rm -rf "$dir"; mkdir -p "$dir"
    [ -f "$SUITES" ] && while read -r t; do t="${t%%#*}"; t="${t// /}"; [ -n "$t" ] && names+=("$t"); done < "$SUITES"
    while read -r t; do
        t="$(basename "$t" .py)"
        case "$t" in *_live) continue ;; esac
        [ -f "Scripts/$t.py" ] && names+=("$t")
    done < <(git diff --name-only "$base" HEAD -- 'Scripts/test_*.py')
    names=($(printf '%s\n' "${names[@]}" | sort -u))
    echo "tests: ${names[*]}"
    for t in "${names[@]}"; do
        [ -f "Scripts/$t.py" ] || continue
        ( perl -e 'alarm 900; exec @ARGV' python3 "Scripts/$t.py" > "$dir/$t.log" 2>&1; echo $? > "$dir/$t.exit" ) &
    done
    wait
    local bad=0 summary=""
    for t in "${names[@]}"; do
        [ -f "$dir/$t.exit" ] || continue
        local code; code="$(cat "$dir/$t.exit")"
        if [ "$code" = 0 ]; then summary+="pass  $t"$'\n'; continue; fi
        if [ "$code" = 2 ] && grep -q "error: the following arguments are required" "$dir/$t.log"; then summary+="skip  $t (needs arguments)"$'\n'; continue; fi
        if [ -f "$KNOWN_FAILURES" ] && grep -qx "$t" <(sed 's/#.*//; s/ //g' "$KNOWN_FAILURES"); then summary+="known $t"$'\n'; continue; fi
        bad=1; summary+="FAIL  $t"$'\n'
        FAILURES+="== $t (exit $code)"$'\n'"$(grep -E 'error:|FAIL|Error|assert' "$dir/$t.log" | head -15)"$'\n'"$(tail -15 "$dir/$t.log")"$'\n\n'
    done
    echo "$summary"
    TEST_SUMMARY="$summary"
    return $bad
}

field() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get(sys.argv[2],""))' "$STATUS" "$1" 2>/dev/null; }

cmd_run() {
    # A problem handed to Claude Code keeps its worktree until it's fixed or Sentient OS moves on;
    # "run --force" (Try again) starts over.
    local waiting=0
    if [ "${2:-}" != "--force" ] && [ "$(field state)" = problem ] && [ -d "$WORKTREE" ]; then waiting=1; fi
    QUIET_FETCH=$waiting fetch
    if [ $waiting = 1 ] && [ "$(field upstream)" = "$S_UPSTREAM" ]; then
        echo "still waiting on the fix for $(field step)"; return 0
    fi
    if up_to_date; then
        git branch -f "$MIRROR" "$UP" >/dev/null 2>&1
        S_CHECKED=1 status upToDate check "Up to date with Sentient OS $S_VERSION."; return 0
    fi
    local base; base="$(git rev-parse "$FORK")"
    export S_BRANCH="sync/sentient-$(echo "$S_VERSION" | sed 's/ (build /-b/; s/)//; s/[^A-Za-z0-9.-]/-/g')"
    status merging merge "Merging Sentient OS $S_VERSION into Overseer…"
    git worktree remove --force "$WORKTREE" >/dev/null 2>&1; rm -rf "$WORKTREE"; git worktree prune
    git branch -D "$S_BRANCH" >/dev/null 2>&1
    git worktree add -q -b "$S_BRANCH" "$WORKTREE" "$FORK" || { problem merge "Couldn't make a worktree for the update." "$(tail -5 "$LOG")"; return 1; }
    cd "$WORKTREE"
    if ! git merge --no-edit -m "Merge Sentient OS $S_VERSION" "$UP" >/dev/null 2>&1; then
        local files; files="$(git diff --name-only --diff-filter=U)"
        S_CHECKED=1 problem merge "Sentient OS $S_VERSION conflicts with Overseer's changes in $(echo "$files" | grep -c .) files." \
            "Conflicting files (the merge is left in progress in the worktree):"$'\n'"$files"
        return 1
    fi
    status building build "Building Overseer with Sentient OS ${S_VERSION}…"
    local blog="$UPDATES/build.log"
    if [ -n "${OVERSEER_BUILD_CMD:-}" ]; then eval "$OVERSEER_BUILD_CMD" > "$blog" 2>&1; local ok=$?
    else
        xcodebuild -project "Sentient OS macOS.xcodeproj" -scheme "Sentient OS macOS" -configuration Debug \
            -destination 'platform=macOS' -derivedDataPath "$UPDATES/DerivedData" build > "$blog" 2>&1
        grep -q "BUILD SUCCEEDED" "$blog"; local ok=$?
    fi
    if [ $ok != 0 ]; then
        S_CHECKED=1 problem build "Overseer doesn't build with Sentient OS $S_VERSION." "$(grep -E 'error:' "$blog" | sort -u | head -40)"$'\n'"Build log: $blog"
        return 1
    fi
    export S_BUILT="$(git rev-parse HEAD)"
    status testing tests "Running the tests…"
    FAILURES=""
    if [ -n "${OVERSEER_TEST_CMD:-}" ]; then
        if ! out="$(eval "$OVERSEER_TEST_CMD" 2>&1)"; then FAILURES="$out"; fi
        TEST_SUMMARY="$out"
    else
        run_tests "$base" || true
    fi
    if [ -n "$FAILURES" ]; then
        S_CHECKED=1 problem tests "Some tests fail with Sentient OS $S_VERSION." "$TEST_SUMMARY"$'\n'"$FAILURES"
        return 1
    fi
    echo "$TEST_SUMMARY" > "$UPDATES/tests-summary.txt"
    S_CHECKED=1 status ready install "Sentient OS $S_VERSION is merged, built and tested, ready to install."
}

cmd_install() {
    local branch; branch="$(field branch)"
    export S_BRANCH="$branch"
    [ -n "$branch" ] && git rev-parse -q --verify "refs/heads/$branch" >/dev/null || { echo "nothing ready"; status upToDate check "Nothing to install."; return 0; }
    if [ "$(git branch --show-current)" != "$FORK" ] || [ -n "$(git status --porcelain --untracked-files=no)" ]; then
        status postponed install "Waiting to install: your checkout isn't on $FORK with everything committed."
        return 0
    fi
    if ! git merge-base --is-ancestor "$FORK" "$branch"; then
        echo "$FORK moved on since the merge; merging again"; rm -rf "$LOCK"; trap - EXIT
        exec "$SELF" run --force
    fi
    UP="$(git rev-parse "$REMOTE/$UPSTREAM_BRANCH")"; export S_UPSTREAM="${UP:0:7}" S_VERSION="$(version_of "$UP")"
    local old; old="$(git rev-parse "$FORK")"
    status installing install "Installing Sentient OS ${S_VERSION}…"
    git merge --ff-only -q "$branch" || { problem install "Couldn't move $FORK up to the update." "$(tail -5 "$LOG")"; return 1; }
    git merge-base --is-ancestor "$MIRROR" "$UP" && git branch -f "$MIRROR" "$UP" >/dev/null 2>&1
    local app="$UPDATES/DerivedData/Build/Products/Debug/Sentient OS.app" out
    if [ -n "${OVERSEER_DEPLOY_CMD:-}" ]; then out="$(eval "$OVERSEER_DEPLOY_CMD" 2>&1)"
    elif [ -d "$app" ] && [ "$(field built)" = "$(git rev-parse HEAD)" ]; then out="$("$REPO/Scripts/overseer_deploy.sh" --app "$app" 2>&1)"
    else out="$("$REPO/Scripts/overseer_deploy.sh" 2>&1)"; fi
    local code=$?
    echo "$out"
    if [ $code != 0 ]; then
        problem install "Sentient OS $S_VERSION is in $FORK (was ${old:0:7}), but the installed app failed its checks." "$out"
        return 1
    fi
    git worktree remove --force "$WORKTREE" >/dev/null 2>&1
    git branch -d "$branch" >/dev/null 2>&1
    S_BRANCH="" S_CHECKED=1 status updated done "Updated to Sentient OS $S_VERSION. Everything checked out."
}

cmd_rollback() {
    local prev="$UPDATES/Previous" what out code
    [ -d "$prev/Sentient OS.app" ] || { status upToDate rollback "There's no previous build to roll back to."; return 0; }
    what="$(python3 - "$prev/build.json" <<'EOF'
import json, sys
try: b = json.load(open(sys.argv[1]))
except Exception: b = {}
s = "Overseer " + (b.get("version") or "?") + (" (build %s)" % b["build"] if b.get("build") else "")
print(s + (", commit " + b["commit"] if b.get("commit") else ""))
EOF
)"
    status installing rollback "Rolling back to ${what}…"
    if [ -n "${OVERSEER_ROLLBACK_CMD:-}" ]; then out="$(eval "$OVERSEER_ROLLBACK_CMD" 2>&1)"
    else out="$("$REPO/Scripts/overseer_deploy.sh" --rollback 2>&1)"; fi
    code=$?
    echo "$out"
    if [ $code != 0 ]; then
        problem rollback "Rolling back to $what didn't pass its checks." "$out"
        return 1
    fi
    status rolledBack rollback "Rolled back to $what. Roll back again to return; your next build or update replaces it."
}

case "$MODE" in
    check) cmd_check ;;
    run) cmd_run "$@" ;;
    install) cmd_install ;;
    handoff) handoff ;;
    rollback) cmd_rollback ;;
    *) echo "usage: $0 check|run|install|handoff|rollback"; exit 2 ;;
esac
