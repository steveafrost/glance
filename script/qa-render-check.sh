#!/bin/bash
# Build the app and render the QA popover and editor dumps on the running
# build with demo data. Fail if a PNG is missing, empty or blank, or if the
# running app's printed window height disagrees with the sum of its parts.
#
# script/qa-render-check.sh [OUTDIR] [DAY]
set -euo pipefail
cd "$(dirname "$0")/.."
source script/xcode-env.sh

OUTDIR=${1:-}
if [[ -z "$OUTDIR" ]]; then OUTDIR=/tmp/glance-qa-render; fi
DAY=${2:-}
if [[ -z "$DAY" ]]; then DAY=2026-03-09; fi
APP=build/Glance.app

mkdir -p "$OUTDIR"
WORK=$(mktemp -d /tmp/glance-qa-render.XXXXXX)
cleanup() {
  pkill -x Glance 2>/dev/null || true
  rm -rf "$WORK"
}
trap cleanup EXIT

cat > "$WORK/extract.swift" <<'SWIFT'
import AppKit
let args = CommandLine.arguments
let pb = NSPasteboard(name: .init("com.steveafrost.Glance.qa"))
if args.count > 1 && args[1] == "clear" {
    pb.clearContents()
    exit(0)
}
guard args.count > 2 else { exit(2) }
let which = args[1]
let type = NSPasteboard.PasteboardType(which == "window"
    ? "com.steveafrost.glance.window.png"
    : "com.steveafrost.glance.popover.png")
guard let data = pb.data(forType: type), !data.isEmpty else {
    FileHandle.standardError.write("no png on the QA pasteboard\n".data(using: .utf8)!)
    exit(1)
}
try data.write(to: URL(fileURLWithPath: args[2]))
SWIFT

cat > "$WORK/check.swift" <<'SWIFT'
import Foundation
import CoreGraphics
import ImageIO

guard CommandLine.arguments.count > 1,
      let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, nil),
      let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
    FileHandle.standardError.write("cannot read PNG\n".data(using: .utf8)!)
    exit(1)
}
let w = img.width, h = img.height
guard w >= 20, h >= 20 else {
    FileHandle.standardError.write("PNG is too small\n".data(using: .utf8)!)
    exit(1)
}
guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                          bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    exit(1)
}
ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
guard let raw = ctx.data else { exit(1) }
let px = raw.bindMemory(to: UInt8.self, capacity: w * h * 4)
var opaque = 0, minLum = 255, maxLum = 0, colors = Set<Int>()
var i = 0
while i + 3 < w * h * 4 {
    let a = Int(px[i + 3])
    if a > 16 {
        opaque += 1
        let r = Int(px[i]), g = Int(px[i + 1]), b = Int(px[i + 2])
        let lum = (r + g + b) / 3
        if lum < minLum { minLum = lum }
        if lum > maxLum { maxLum = lum }
        if colors.count < 64 { colors.insert((r >> 3) << 10 | (g >> 3) << 5 | (b >> 3)) }
    }
    i += 4
}
guard opaque > 100, maxLum - minLum > 8 || colors.count > 2 else {
    FileHandle.standardError.write("PNG is blank\n".data(using: .utf8)!)
    exit(1)
}
print("\(w)x\(h) opaque=\(opaque)")
SWIFT

swiftc -O "$WORK/extract.swift" -o "$WORK/extract"
swiftc -O "$WORK/check.swift" -o "$WORK/check"

./script/build-app.sh
[[ -d "$APP" ]] || { echo "qa-render-check: no $APP after build" >&2; exit 1; }

fail() {
  echo "qa-render-check: FAIL $1" >&2
  exit 1
}

val() {
  sed -n "s/^QA_SUMMARY $1=//p" "$LOG" | head -1 | tr -d '\r'
}

run_dump() {
  local name=$1 kind=$2 key=$3
  local png="$OUTDIR/$name.png"
  LOG="$OUTDIR/$name.log"
  rm -f "$png" "$LOG"
  pkill -x Glance 2>/dev/null || true
  sleep 0.5
  "$WORK/extract" clear
  "$APP/Contents/MacOS/Glance" --show --keep-open -theme mocha --qa-day "$DAY" --qa-demo-data --qa-keys "$key" > "$LOG" 2>&1 &
  local pid=$!
  local ok=0
  local i
  for i in $(seq 1 60); do
    if "$WORK/extract" "$kind" "$png" 2>/dev/null; then ok=1; break; fi
    if ! kill -0 "$pid" 2>/dev/null; then break; fi
    sleep 0.4
  done
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  if [[ $ok -ne 1 ]]; then
    echo "--- app stdout/stderr ---" >&2
    sed -n '1,160p' "$LOG" >&2 || true
    fail "$name: no PNG on the QA pasteboard"
  fi
  [[ -s "$png" ]] || fail "$name: PNG is empty"
  local checked
  if ! checked=$("$WORK/check" "$png" 2>&1); then fail "$name: $checked"; fi
  grep -q '^QA_SUMMARY ' "$LOG" || fail "$name: no QA_SUMMARY in stdout"

  echo "--- $name ($checked) ---"
  grep '^QA_SUMMARY ' "$LOG"

  local kind_val win_w win_h pad arrow sum
  kind_val=$(val kind)
  win_w=$(val window_width)
  win_h=$(val window_height)
  pad=$(val window_padding_height)
  arrow=$(val arrow_height)
  local expected_kind=$kind
  if [[ "$kind" == "window" ]]; then expected_kind=editor; fi
  [[ "$kind_val" == "$expected_kind" ]] || fail "$name: kind $kind_val != $expected_kind"
  local v
  for v in "$win_w" "$win_h" "$pad" "$arrow"; do
    [[ "$v" =~ ^[0-9]+$ ]] || fail "$name: missing numeric summary"
  done
  if [[ "$kind" == "popover" ]]; then
    local header quick up grid agenda gaps content_w content_h content_sum
    header=$(val header_height)
    quick=$(val quickadd_height)
    up=$(val upnext_height)
    grid=$(val grid_height)
    agenda=$(val agenda_height)
    gaps=$(val divider_gap_height)
    content_w=$(val content_width)
    content_h=$(val content_height)
    for v in "$header" "$quick" "$up" "$grid" "$agenda" "$gaps" "$content_w" "$content_h"; do
      [[ "$v" =~ ^[0-9]+$ ]] || fail "$name: missing popover part height"
    done
    sum=$((header + quick + up + grid + agenda + gaps + pad + arrow))
    [[ "$sum" -eq "$win_h" ]] || fail "$name: window_height $win_h != parts sum $sum"
    content_sum=$((header + quick + up + grid + agenda + gaps))
    [[ "$content_sum" -eq "$content_h" ]] || fail "$name: content_height $content_h != content parts sum $content_sum"
    [[ "$((content_w + pad))" -eq "$win_w" ]] || fail "$name: window_width $win_w != content_width + padding"
  else
    local editor
    editor=$(val editor_height)
    [[ "$editor" =~ ^[0-9]+$ ]] || fail "$name: missing editor_height"
    sum=$((editor + pad + arrow))
    [[ "$sum" -eq "$win_h" ]] || fail "$name: window_height $win_h != editor parts sum $sum"
  fi

  local rows
  rows=$(grep -c '^QA_SUMMARY row=' "$LOG" || true)
  [[ "$rows" -gt 0 ]] || fail "$name: no row text in summary"

  case "$name" in
    quickadd-message)
      grep -Fq 'QA_SUMMARY row=quickadd field=Dentist at 25:00 message=' "$LOG" || fail "$name: quick add sample line or message missing"
      ;;
    search)
      grep -Fq 'QA_SUMMARY selected_search=0' "$LOG" || fail "$name: no selected result"
      grep -Fq 'QA_SUMMARY row=search event ' "$LOG" || fail "$name: no search result rows"
      ;;
    upnext-join)
      grep -Fq 'join=true' "$LOG" || fail "$name: Join button missing"
      ;;
    upnext-now)
      grep -Fq 'QA_SUMMARY row=upnext Now |' "$LOG" || fail "$name: Now state missing"
      ;;
    upnext-empty)
      grep -Fq 'QA_SUMMARY row=upnext Nothing coming up' "$LOG" || fail "$name: empty state missing"
      ;;
    editor-repeat-alert)
      grep -Fq 'QA_SUMMARY row=Repeat | Every Week' "$LOG" || fail "$name: Every Week missing"
      grep -Fq 'QA_SUMMARY row=Alert | 10 Minutes Before' "$LOG" || fail "$name: 10 Minutes Before missing"
      ;;
    editor-custom)
      grep -Fq 'QA_SUMMARY row=Repeat | Custom (unchanged)' "$LOG" || fail "$name: custom Repeat missing"
      grep -Fq 'QA_SUMMARY row=Alert | Custom (unchanged)' "$LOG" || fail "$name: custom Alert missing"
      ;;
  esac
  echo "qa-render-check: $name OK: $win_w x $win_h, rows=$rows, $checked"
}

run_dump quickadd-message popover dump-quickadd-message
run_dump search popover dump-search
run_dump upnext-join popover dump-upnext-join
run_dump upnext-now popover dump-upnext-now
run_dump upnext-empty popover dump-upnext-empty
run_dump editor-repeat-alert window dump-editor-repeat-alert
run_dump editor-custom window dump-editor-custom

echo "qa-render-check: OK ($OUTDIR)"
