#!/bin/bash
# Profile the main thread while the Overseer's box is asked a question (DEBUG build, Starchart in
# front): records Instruments' Time Profiler for 25 s while SidekickComposer's DEBUG hook types
# QUESTION into the box and sends it, then lists the main thread's stalls (gaps of 50 ms+ with the
# same work on top) and what they were doing. Uses one real AI request.
# Usage: Scripts/profile_overseer_ask.sh "tell me about nebulae" [output.trace]
set -euo pipefail
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
Q=${1:-"tell me about nebulae"}
OUT=${2:-/tmp/overseer-ask.trace}
WORK=$(mktemp -d)
PID=$(pgrep -f "Sentient OS.app/Contents/MacOS/Sentient OS" | head -1)
[ -n "$PID" ] || { echo "Overseer OS isn't running"; exit 1; }
cat > "$WORK/post.swift" <<'SWIFT'
import Foundation
let center = DistributedNotificationCenter.default()
center.postNotificationName(Notification.Name("com.overseeros.debug.openBox"), object: nil, userInfo: nil, deliverImmediately: true)
Thread.sleep(forTimeInterval: 1.0)
center.postNotificationName(Notification.Name("com.overseeros.debug.ask"), object: nil,
    userInfo: ["text": CommandLine.arguments[1]], deliverImmediately: true)
SWIFT
xcrun swiftc "$WORK/post.swift" -o "$WORK/post"
rm -rf "$OUT"
xcrun xctrace record --template 'Time Profiler' --attach "$PID" --time-limit 25s --output "$OUT" > "$WORK/record.log" 2>&1 &
sleep 3
"$WORK/post" "$Q"
wait
xcrun xctrace export --input "$OUT" --xpath '/trace-toc/run[@number="1"]/data/table[@schema="time-profile"]' > "$WORK/tp.xml"
python3 - "$WORK/tp.xml" <<'PY'
import sys, collections, xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1]).getroot()
byid = {el.get('id'): el for el in root.iter() if el.get('id')}
res = lambda el: byid[el.get('ref')] if el.get('ref') else el
samples = []
for row in root.iter('row'):
    if 'Main Thread' not in res(row.find('thread')).get('fmt', ''): continue
    bt = row.find('tagged-backtrace')
    if bt is None: continue
    t = int(res(row.find('sample-time')).text) / 1e6
    frames = [res(f).get('name', '') for f in res(bt).findall('frame')]
    samples.append((t, frames))
samples.sort()
# A stall: consecutive 1 ms samples that never return to the run loop's wait.
idle = lambda fr: any(k in fr[0] for k in ('mach_msg', '__psynch', 'kevent')) if fr else True
runs, cur = [], []
for t, fr in samples:
    if idle(fr):
        if cur: runs.append(cur); cur = []
    else:
        if cur and t - cur[-1][0] > 5: runs.append(cur); cur = []
        cur.append((t, fr))
if cur: runs.append(cur)
mine = lambda fr: [f for f in fr if any(k in f for k in ('Overseer', 'Sidekick', 'Starchart', 'NightSky', 'Sky', 'Command', 'Voice', 'Conversation', 'Speech'))]
for r in runs:
    ms = r[-1][0] - r[0][0]
    if ms < 50: continue
    tops = collections.Counter()
    for _, fr in r:
        m = mine(fr)
        tops[(m[0] if m else fr[0])[:110]] += 1
    print(f"stall {ms:.0f} ms at {r[0][0]/1000:.2f} s:")
    for name, n in tops.most_common(6): print(f"   {n:5d}  {name}")
PY
