#!/bin/bash
# Profile the Starchart's zooms in the running DEBUG build: records Instruments' Time Profiler for
# 35 s while the app zooms into every solar system and back out (NightSkyModel's DEBUG zoom loop),
# then prints how much of the main thread went to the sky's drawing and to CPU-painted layers.
# Open Knowledge on the Starchart first. For honest numbers keep the window in front: a window on
# another Space is throttled. Usage: Scripts/profile_starchart_zooms.sh [output.trace]
# BENCH_LINE=1: with the Overseer's reply line typing throughout.
set -euo pipefail
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
OUT=${1:-/tmp/starchart-zooms.trace}
WORK=$(mktemp -d)
PID=$(pgrep -f "Sentient OS.app/Contents/MacOS/Sentient OS" | head -1)
[ -n "$PID" ] || { echo "Overseer OS isn't running"; exit 1; }
cat > "$WORK/post.swift" <<'SWIFT'
import Foundation
let name = CommandLine.arguments.count > 1 ? "com.overseeros.debug.starchartZoomBenchLine" : "com.overseeros.debug.starchartZoomBench"
DistributedNotificationCenter.default().postNotificationName(Notification.Name(name), object: nil, userInfo: nil, deliverImmediately: true)
SWIFT
xcrun swiftc "$WORK/post.swift" -o "$WORK/post"
rm -rf "$OUT"
xcrun xctrace record --template 'Time Profiler' --attach "$PID" --time-limit 35s --output "$OUT" > "$WORK/record.log" 2>&1 &
sleep 4
"$WORK/post" ${BENCH_LINE:+line}
wait
xcrun xctrace export --input "$OUT" --xpath '/trace-toc/run[@number="1"]/data/table[@schema="time-profile"]' > "$WORK/tp.xml"
python3 - "$WORK/tp.xml" <<'PY'
import sys, collections, xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1]).getroot()
byid = {el.get('id'): el for el in root.iter() if el.get('id')}
res = lambda el: byid[el.get('ref')] if el.get('ref') else el
keys = ['SkyRenderer.draw', 'NightSkyModel.tick', 'CA::Layer::display_', 'rgba64_shade_conic', 'CGDrawingLayer', 'PaintShapeLayer']
count, main = collections.Counter(), 0
for row in root.iter('row'):
    if 'Main Thread' not in res(row.find('thread')).get('fmt', ''): continue
    bt = row.find('tagged-backtrace')
    if bt is None: continue
    main += 1
    frames = [res(f).get('name', '') for f in res(bt).findall('frame')]
    for k in keys:
        if any(k in f for f in frames): count[k] += 1
print(f"main thread: {main} ms sampled")
for k in keys: print(f"  {count[k]:6d} ms  {k}  ({100 * count[k] / max(main, 1):.0f}%)")
PY
grep -a "Starchart bench\|Starchart frame" /tmp/sentient-dev.log | tail -5 || true
echo "Trace: $OUT"
