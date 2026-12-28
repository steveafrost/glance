#!/bin/bash
# Build the app and render the QA popover and editor dumps on the running
# build with demo data. Fail if a PNG is missing, empty or blank, or if the
# running app's printed window height disagrees with the sum of its parts.
#
# script/qa-render-check.sh [OUTDIR] [DAY] [TODAY]
set -euo pipefail
cd "$(dirname "$0")/.."
source script/xcode-env.sh

OUTDIR=${1:-}
if [[ -z "$OUTDIR" ]]; then OUTDIR=/tmp/glance-qa-render; fi
DAY=${2:-}
if [[ -z "$DAY" ]]; then DAY=2026-03-09; fi
TODAY=${3:-}
if [[ -z "$TODAY" ]]; then TODAY=2026-03-10; fi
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
let mode = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "whole"
if mode == "settings-body" {
    let bx = 106, by = 260
    let bw = w - bx * 2, bh = h - by - 76
    guard bw > 0, bh > 0, let crop = img.cropping(to: CGRect(x: bx, y: by, width: bw, height: bh)),
          let bctx = CGContext(data: nil, width: bw, height: bh, bitsPerComponent: 8,
                               bytesPerRow: bw * 4, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        FileHandle.standardError.write("settings body crop failed\n".data(using: .utf8)!)
        exit(1)
    }
    bctx.draw(crop, in: CGRect(x: 0, y: 0, width: bw, height: bh))
    guard let braw = bctx.data else { exit(1) }
    let bpx = braw.bindMemory(to: UInt8.self, capacity: bw * bh * 4)
    var bopaque = 0, bmin = 255, bmax = 0, bcolors = Set<Int>()
    var bi = 0
    while bi + 3 < bw * bh * 4 {
        if Int(bpx[bi + 3]) > 16 {
            bopaque += 1
            let r = Int(bpx[bi]), g = Int(bpx[bi + 1]), b = Int(bpx[bi + 2])
            let lum = (r + g + b) / 3
            if lum < bmin { bmin = lum }
            if lum > bmax { bmax = lum }
            if bcolors.count < 64 { bcolors.insert((r >> 3) << 10 | (g >> 3) << 5 | (b >> 3)) }
        }
        bi += 4
    }
    let blum = bmax - bmin
    guard bopaque > 1000, bcolors.count > 1, blum > 16 else {
        FileHandle.standardError.write("settings body is blank or flat: \(bw)x\(bh) opaque=\(bopaque) colors=\(bcolors.count) lum=\(blum)\n".data(using: .utf8)!)
        exit(1)
    }
    print("\(w)x\(h) opaque=\(opaque) body=\(bw)x\(bh) opaque=\(bopaque) colors=\(bcolors.count) lum=\(blum)")
    exit(0)
}
print("\(w)x\(h) opaque=\(opaque)")
struct CalLayoutCheck {
    static func pixels(_ image: CGImage, _ rect: CGRect) -> ([UInt8], Int, Int) {
        let rw = Int(rect.width), rh = Int(rect.height)
        guard rw > 0, rh > 0, let crop = image.cropping(to: rect),
              let c = CGContext(data: nil, width: rw, height: rh, bitsPerComponent: 8,
                                bytesPerRow: rw * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            FileHandle.standardError.write("calendar region crop failed".data(using: .utf8)!)
            exit(1)
        }
        c.draw(crop, in: CGRect(x: 0, y: 0, width: rw, height: rh))
        guard let data = c.data else { exit(1) }
        let buf = UnsafeBufferPointer(start: data.bindMemory(to: UInt8.self, capacity: rw * rh * 4), count: rw * rh * 4)
        return (Array(buf), rw, rh)
    }
    static func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> (Int, Int, Int) {
        let (p, _, _) = pixels(image, CGRect(x: x, y: y, width: 1, height: 1))
        return (Int(p[0]), Int(p[1]), Int(p[2]))
    }
    static func run(_ image: CGImage) -> (failures: [String], report: String) {
        let w = image.width, h = image.height
        if w != 1120 || h != 530 {
            return (["size"], String(w) + "x" + String(h) + " unexpected size")
        }
        func stat(_ rect: CGRect, _ bg: (Int, Int, Int)) -> (Int, Int, Int) {
            let (p, rw, rh) = pixels(image, rect)
            var opaque = 0, detail = 0, i = 0
            while i + 3 < p.count {
                if Int(p[i + 3]) > 16 {
                    opaque += 1
                    let d = abs(Int(p[i]) - bg.0) + abs(Int(p[i + 1]) - bg.1) + abs(Int(p[i + 2]) - bg.2)
                    if d > 35 { detail += 1 }
                }
                i += 4
            }
            return (opaque, detail, rw * rh)
        }
        let hbg = pixel(image, 900, 50)
        let bg1 = pixel(image, 600, 325)
        let bg2 = pixel(image, 600, 407)
        var failures: [String] = []
        var report: [String] = []
        func check(_ name: String, _ rect: CGRect, _ bg: (Int, Int, Int), _ minOpaque: Int, _ minDetail: Int) {
            let s = stat(rect, bg)
            report.append(name + "=" + String(s.0) + "/" + String(s.2) + ",detail=" + String(s.1))
            if s.0 < minOpaque || s.1 < minDetail { failures.append(name) }
        }
        check("window-1", CGRect(x: 58, y: 45, width: 28, height: 56), hbg, 1489, 70)
        check("window-2", CGRect(x: 104, y: 45, width: 28, height: 56), hbg, 1489, 70)
        check("window-3", CGRect(x: 150, y: 45, width: 28, height: 56), hbg, 1489, 70)
        check("tabs", CGRect(x: 480, y: 45, width: 160, height: 60), hbg, 9120, 600)
        check("row1", CGRect(x: 80, y: 300, width: 960, height: 50), bg1, 45600, 1000)
        check("row1-label", CGRect(x: 80, y: 300, width: 220, height: 50), bg1, 10450, 400)
        check("row1-switch", CGRect(x: 920, y: 300, width: 120, height: 50), bg1, 5700, 400)
        check("row2", CGRect(x: 80, y: 382, width: 960, height: 50), bg2, 45600, 1000)
        check("row2-label", CGRect(x: 80, y: 382, width: 220, height: 50), bg2, 10450, 400)
        check("row2-switch", CGRect(x: 920, y: 382, width: 120, height: 50), bg2, 5700, 400)
        check("card-bottom", CGRect(x: 80, y: 460, width: 960, height: 30), bg2, 27360, 0)
        return (failures, report.joined(separator: " "))
    }
}
if mode == "settings-calendars-layout" {
    let result = CalLayoutCheck.run(img)
    print(String(w) + "x" + String(h) + " " + result.report)
    if !result.failures.isEmpty {
        FileHandle.standardError.write(("calendars layout failed: " + result.failures.joined(separator: ",")).data(using: .utf8)!)
        exit(1)
    }
    print("calendars layout ok")
    exit(0)
}

SWIFT

swiftc -O "$WORK/extract.swift" -o "$WORK/extract"
swiftc -O "$WORK/check.swift" -o "$WORK/check"

./script/build-app.sh
[[ -d "$APP" ]] || { echo "qa-render-check: no $APP after build" >&2; exit 1; }

fail() {
  echo "qa-render-check: FAIL $1" >&2
  exit 1
}

pass_check() {
  echo "qa-render-check: CHECK PASS $1"
}

fail_check() {
  echo "qa-render-check: CHECK FAIL $1" >&2
  exit 1
}

check_docs_settings_bodies() {
  local f out bad=0
  for f in docs/settings-general-latte.png docs/settings-general-mocha.png docs/settings-appearance-latte.png docs/settings-appearance-mocha.png docs/settings-calendars-latte.png docs/settings-calendars-mocha.png; do
    if [[ ! -f "$f" ]]; then
      echo "qa-render-check: CHECK FAIL docs $f missing" >&2
      bad=1
      continue
    fi
    if out=$("$WORK/check" "$f" settings-body 2>&1); then
      pass_check "docs $f body has content ($out)"
    else
      echo "qa-render-check: CHECK FAIL docs $f body: $out" >&2
      bad=1
    fi
    if [[ "$f" == *settings-calendars* ]]; then
      local layout
      if layout=$("$WORK/check" "$f" settings-calendars-layout 2>&1); then
        pass_check "docs $f calendars layout ($layout)"
      else
        echo "qa-render-check: CHECK FAIL docs $f calendars layout: $layout" >&2
        bad=1
      fi
    fi
  done
  [[ $bad -eq 0 ]] || fail "checked-in docs settings images have blank or flat bodies"
}

check_docs_settings_bodies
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
  "$APP/Contents/MacOS/Glance" --show --keep-open -theme mocha --qa-day "$DAY" --qa-today "$TODAY" --qa-demo-data --qa-keys "$key" > "$LOG" 2>&1 &
  local pid=$!
  local ok=0
  local i
  for i in $(seq 1 60); do
    if "$WORK/extract" "$kind" "$png" 2>/dev/null; then ok=1; break; fi
    if ! kill -0 "$pid" 2>/dev/null; then break; fi
    sleep 0.4
  done
  sleep 1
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
  grep -q '^QA_A11Y surface=' "$LOG" || fail "$name: no QA_A11Y in stdout"
  grep '^QA_A11Y ' "$LOG" > "$LOG.a11y"
  cat "$LOG.a11y"
  local NLOG="$LOG.norm"
  perl -CSD -pe 's/\x{202F}/ /g; s/\x{00A0}/ /g' "$LOG" > "$NLOG"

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

  local today_label selected_label
  today_label=$(LC_ALL=C date -j -f "%Y-%m-%d" "$TODAY" "+%B %d, %Y" | sed 's/ 0\([0-9]\),/ \1,/')
  selected_label=$(LC_ALL=C date -j -f "%Y-%m-%d" "$DAY" "+%B %d, %Y" | sed 's/ 0\([0-9]\),/ \1,/')
  if [[ "$kind" == "popover" ]]; then
    if grep -Eq '^QA_A11Y surface='"$name"' role=AXButton .*label="[^"]*'"$today_label"'[^"]*today' "$NLOG"; then
      pass_check "$name: today day cell includes $today_label and today"
    else
      fail_check "$name: today day cell includes $today_label and today"
    fi
    if grep -Eq '^QA_A11Y surface='"$name"' role=AXButton .*label="[^"]*'"$selected_label"'[^"]*selected' "$NLOG"; then
      pass_check "$name: selected day cell includes $selected_label and selected"
    else
      fail_check "$name: selected day cell includes $selected_label and selected"
    fi
    local empty_label
    empty_label=$(grep -E '^QA_A11Y surface='"$name"' role=AX(Button|CheckBox|PopUpButton|TextField|DateField|ComboBox|Slider|SearchField|RadioButton|Link|Incrementor) ' "$NLOG" | grep ' label=""' | head -1 || true)
    if [[ -z "$empty_label" ]]; then
      pass_check "$name: no interactive control has an empty label"
    else
      echo "$empty_label" >&2
      fail_check "$name: interactive control has an empty label"
    fi

    local up up_time up_title expected_upnext
    up=$(grep '^QA_SUMMARY row=upnext ' "$NLOG" | head -1 | sed 's/^QA_SUMMARY row=upnext //')
    if [[ "$up" == "Nothing coming up" ]]; then
      expected_upnext="Nothing coming up"
    else
      up_time="${up%% | *}"
      rest="${up#* | }"
      up_title="${rest%% | *}"
      expected_upnext="$up_time, $up_title"
    fi
    if grep -Fq "QA_A11Y surface=$name role=AXGroup label=\"$expected_upnext\"" "$NLOG"; then
      pass_check "$name: Up next line matches the drawn row ($expected_upnext)"
    else
      fail_check "$name: Up next line matches the drawn row ($expected_upnext)"
    fi
  fi

  case "$name" in
    quickadd-message)
      grep -Fq 'QA_SUMMARY row=quickadd field=Dentist at 25:00 message=' "$LOG" || fail "$name: quick add sample line or message missing"
      if grep -Fq 'QA_A11Y surface=quickadd-message role=AXTextField label="Quick add event"' "$NLOG" && grep -Fq 'That time' "$NLOG"; then
        pass_check "$name: quick add field label and inline message present"
      else
        fail_check "$name: quick add field label and inline message present"
      fi
      ;;
    search)
      grep -Fq 'QA_SUMMARY selected_search=0' "$LOG" || fail "$name: no selected result"
      grep -Fq 'QA_SUMMARY row=search event ' "$LOG" || fail "$name: no search result rows"
      if grep -Fq 'QA_A11Y surface=search role=AXTextField label="Search events"' "$NLOG" && grep -Eq '^QA_A11Y surface=search .*label="[^"]*Lunch with Priya[^"]*selected' "$NLOG"; then
        pass_check "$name: search field label and selected result state present"
      else
        fail_check "$name: search field label and selected result state present"
      fi
      ;;
    upnext-join)
      grep -Fq 'join=true' "$LOG" || fail "$name: Join button missing"
      if [[ -n "${up_title:-}" ]] && grep -Fq "QA_A11Y surface=$name role=AXButton label=\"Join Google Meet meeting for $up_title\"" "$NLOG"; then
        pass_check "$name: Join button names its event"
      else
        fail_check "$name: Join button names its event"
      fi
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
      if grep -Fq 'QA_A11Y surface=editor-repeat-alert role=AXPopUpButton label="Repeat, Every Week"' "$NLOG"; then
        pass_check "$name: Repeat popup reports Every Week"
      else
        fail_check "$name: Repeat popup reports Every Week"
      fi
      if grep -Fq 'QA_A11Y surface=editor-repeat-alert role=AXPopUpButton label="Alert, 10 Minutes Before"' "$NLOG"; then
        pass_check "$name: Alert popup reports 10 Minutes Before"
      else
        fail_check "$name: Alert popup reports 10 Minutes Before"
      fi
      ;;
    editor-custom)
      grep -Fq 'QA_SUMMARY row=Repeat | Custom (unchanged)' "$LOG" || fail "$name: custom Repeat missing"
      grep -Fq 'QA_SUMMARY row=Alert | Custom (unchanged)' "$LOG" || fail "$name: custom Alert missing"
      ;;
  esac
  echo "qa-render-check: $name OK: $win_w x $win_h, rows=$rows, $checked"
}

run_settings() {
  local name=$1 tab=$2
  local png="$OUTDIR/$name.png"
  LOG="$OUTDIR/$name.log"
  rm -f "$png" "$LOG"
  pkill -x Glance 2>/dev/null || true
  sleep 0.5
  "$WORK/extract" clear
  "$APP/Contents/MacOS/Glance" --show --keep-open -theme mocha --qa-day "$DAY" --qa-today "$TODAY" --qa-demo-data --qa-keys "cmd+comma,tab-$tab,dump-settings" > "$LOG" 2>&1 &
  local pid=$!
  local ok=0
  local i
  for i in $(seq 1 80); do
    if "$WORK/extract" window "$png" 2>/dev/null; then ok=1; break; fi
    if ! kill -0 "$pid" 2>/dev/null; then break; fi
    sleep 0.4
  done
  sleep 1
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  if [[ $ok -ne 1 ]]; then
    echo "--- app stdout/stderr ---" >&2
    sed -n '1,160p' "$LOG" >&2 || true
    fail "$name: no PNG on the QA pasteboard"
  fi
  [[ -s "$png" ]] || fail "$name: PNG is empty"
  local checked
  if ! checked=$("$WORK/check" "$png" settings-body 2>&1); then fail "$name: $checked"; fi
  if [[ "$name" == "settings-calendars" ]]; then
    local layout
    if layout=$("$WORK/check" "$png" settings-calendars-layout 2>&1); then
      pass_check "$name: calendars layout ($layout)"
    else
      fail_check "$name: calendars layout: $layout"
    fi
  fi
  grep -q '^QA_SUMMARY ' "$LOG" || fail "$name: no QA_SUMMARY in stdout"
  echo "--- $name ($checked) ---"
  grep '^QA_SUMMARY ' "$LOG"
  grep -q '^QA_A11Y surface=' "$LOG" || fail "$name: no QA_A11Y in stdout"
  grep '^QA_A11Y ' "$LOG" > "$LOG.a11y"
  cat "$LOG.a11y"
  local NLOG="$LOG.norm"
  perl -CSD -pe 's/\x{202F}/ /g; s/\x{00A0}/ /g' "$LOG" > "$NLOG"
  local kind_val surface_val win_w win_h win_title title
  kind_val=$(val kind)
  surface_val=$(val surface)
  win_w=$(val window_width)
  win_h=$(val window_height)
  win_title=$(val window_title)
  [[ "$kind_val" == "settings" ]] || fail "$name: kind $kind_val != settings"
  [[ "$surface_val" == "$name" ]] || fail "$name: surface $surface_val != $name"
  local v
  for v in "$win_w" "$win_h"; do
    [[ "$v" =~ ^[0-9]+$ ]] || fail "$name: missing numeric summary"
  done
  if grep -Fq "QA_A11Y surface=$name role=AXWindow label=\"$win_title\"" "$NLOG"; then
    pass_check "$name: window title exposed ($win_title)"
  else
    fail_check "$name: window title exposed ($win_title)"
  fi
  case "$name" in
    settings-general) title=General ;;
    settings-appearance) title=Appearance ;;
    settings-calendars) title=Calendars ;;
  esac
  if [[ "$name" == settings-general ]]; then
    if grep -Fq 'QA_A11Y surface=settings-general role=AXIncrementor label="Meeting lead time"' "$NLOG" && grep -Fq 'QA_A11Y surface=settings-general role=AXIncrementor label="Agenda length"' "$NLOG"; then
      pass_check "$name: General steppers are AXIncrementor"
    else
      fail_check "$name: General steppers are AXIncrementor"
    fi
  fi
  if grep -Fq "QA_A11Y surface=$name role=AXButton label=\"$title, selected\"" "$NLOG"; then
    pass_check "$name: tab selector reports $title selected"
  else
    fail_check "$name: tab selector reports $title selected"
  fi
  local empty_label
  empty_label=$(grep -E '^QA_A11Y surface='$name' role=AX(Button|CheckBox|PopUpButton|TextField|DateField|ComboBox|Slider|SearchField|RadioButton|Link|Incrementor|MenuButton|Unknown) ' "$NLOG" | grep ' label=""' | head -1 || true)
  if [[ -z "$empty_label" ]]; then
    pass_check "$name: no interactive control has an empty label"
  else
    echo "$empty_label" >&2
    fail_check "$name: interactive control has an empty label"
  fi
  case "$name" in
    settings-general)
      if grep -Fq 'QA_A11Y surface=settings-general role=AXHeading label="Menu bar"' "$NLOG" && grep -Fq 'QA_A11Y surface=settings-general role=AXHeading label="Agenda"' "$NLOG"; then
        pass_check "$name: tab headings exposed (Menu bar, Agenda)"
      else
        fail_check "$name: tab headings exposed (Menu bar, Agenda)"
      fi
      if grep -Eq '^QA_A11Y surface=settings-general role=AX(PopUpButton|MenuButton) label="Icon, Outline"' "$NLOG"; then
        pass_check "$name: Icon popup reports Outline"
      else
        fail_check "$name: Icon popup reports Outline"
      fi
      if grep -Eq '^QA_A11Y surface=settings-general role=AX(PopUpButton|MenuButton) label="Clock, [^"]+"' "$NLOG"; then
        pass_check "$name: Clock popup reports its current value"
      else
        fail_check "$name: Clock popup reports its current value"
      fi
      ;;
    settings-appearance)
      if grep -Fq 'QA_A11Y surface=settings-appearance role=AXHeading label="Theme"' "$NLOG" && grep -Fq 'QA_A11Y surface=settings-appearance role=AXHeading label="Calendar"' "$NLOG"; then
        pass_check "$name: tab headings exposed (Theme, Calendar)"
      else
        fail_check "$name: tab headings exposed (Theme, Calendar)"
      fi
      if grep -Eq '^QA_A11Y surface=settings-appearance role=AX(PopUpButton|MenuButton) label="Week starts on, [^"]+"' "$NLOG"; then
        pass_check "$name: Week starts on popup reports its current value"
      else
        fail_check "$name: Week starts on popup reports its current value"
      fi
      ;;
    settings-calendars)
      if grep -Fq 'QA_A11Y surface=settings-calendars role=AXHeading label="Demo"' "$NLOG"; then
        pass_check "$name: tab heading exposed (Demo)"
      else
        fail_check "$name: tab heading exposed (Demo)"
      fi
      ;;
  esac
  echo "qa-render-check: $name OK: $win_w x $win_h, $checked"
}

run_settings_focus() {
  local name=settings-focus
  local png="$OUTDIR/$name.png"
  LOG="$OUTDIR/$name.log"
  rm -f "$png" "$LOG"
  pkill -x Glance 2>/dev/null || true
  sleep 0.5
  "$WORK/extract" clear
  "$APP/Contents/MacOS/Glance" --show --keep-open -theme mocha --qa-day "$DAY" --qa-today "$TODAY" --qa-demo-data --qa-keys "cmd+comma,tab-general,tab,tab,tab,tab,tab,tab,tab,tab,shift+tab,dump-settings" > "$LOG" 2>&1 &
  local pid=$!
  local ok=0
  local i
  for i in $(seq 1 100); do
    if "$WORK/extract" window "$png" 2>/dev/null; then ok=1; break; fi
    if ! kill -0 "$pid" 2>/dev/null; then break; fi
    sleep 0.4
  done
  sleep 1
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  if [[ $ok -ne 1 ]]; then
    echo "--- app stdout/stderr ---" >&2
    sed -n '1,160p' "$LOG" >&2 || true
    fail "$name: no PNG on the QA pasteboard"
  fi
  [[ -s "$png" ]] || fail "$name: PNG is empty"
  local checked
  if ! checked=$("$WORK/check" "$png" settings-body 2>&1); then fail "$name: $checked"; fi
  grep -q '^QA_FOCUS ' "$LOG" || fail "$name: no QA_FOCUS in stdout"
  echo "--- $name ($checked) ---"
  grep '^QA_FOCUS ' "$LOG"
  local actual expected
  actual=$(sed -n 's/^QA_FOCUS tab=general control=//p' "$LOG" | tr '\n' '|')
  expected="General|Appearance|Calendars|Open at login|Show or hide calendar|Icon|Clock|Meeting lead time|Clock|"
  if [[ "$actual" == "$expected" ]]; then
    pass_check "$name: Tab and Shift-Tab reach settings controls in order"
  else
    echo "actual: $actual" >&2
    echo "expected: $expected" >&2
    fail_check "$name: Tab and Shift-Tab reach settings controls in order"
  fi
  echo "qa-render-check: $name OK: $checked"
}

key_line() { grep -Fm1 "QA_KEY|stage=$1|" "$LOG" || true; }
key_check() {
  local stage=$1 fragment=$2 desc=$3 line
  line=$(key_line "$stage")
  if [[ -n "$line" && "$line" == *"$fragment"* ]]; then
    pass_check "$desc"
  else
    echo "stage $stage missing [$fragment]: $line" >&2
    fail_check "$desc"
  fi
}

run_settings_keyboard() {
  local name=settings-keyboard
  LOG="$OUTDIR/$name.log"
  rm -f "$LOG"
  pkill -x Glance 2>/dev/null || true
  sleep 0.5
  "$APP/Contents/MacOS/Glance" --show --keep-open -theme mocha --qa-day "$DAY" --qa-today "$TODAY" --qa-demo-data --qa-preferences com.steveafrost.Glance.qa.settingskeys --qa-keys "cmd+comma,tab-general,settings-keyboard-test" > "$LOG" 2>&1 &
  local pid=$!
  local i
  for i in $(seq 1 300); do
    if grep -q '^QA_KEY|stage=final|' "$LOG"; then break; fi
    if ! kill -0 "$pid" 2>/dev/null; then break; fi
    sleep 0.5
  done
  sleep 0.5
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  grep '^QA_KEY|' "$LOG" > "$LOG.key" || true
  cat "$LOG.key"
  grep -q '^QA_KEY|stage=final|' "$LOG" || fail "$name: keyboard test did not finish"
  key_check initial 'focus=none|title=General' 'keyboard: Settings starts unfocused on General'
  key_check initial '|ax_focused=0|' 'keyboard: no control is focused before Tab'
  key_check tab-general 'focus=General|' 'keyboard: Tab reaches General'
  key_check tab-general '|ax_role=AXButton|ax_label=General, selected|ax_focused=1|' 'keyboard: General is the focused AX button'
  key_check tab-appearance 'focus=Appearance|' 'keyboard: Tab reaches Appearance'
  key_check tab-appearance '|ax_role=AXButton|ax_label=Appearance|ax_focused=1|' 'keyboard: Appearance is the focused AX button'
  key_check tab-calendars 'focus=Calendars|' 'keyboard: Tab reaches Calendars'
  key_check tab-calendars '|ax_role=AXButton|ax_label=Calendars|ax_focused=1|' 'keyboard: Calendars is the focused AX button'
  key_check shift-tab-appearance '|focus=Appearance|title=General|' 'keyboard: Shift-Tab returns to Appearance'
  key_check shift-tab-appearance '|ax_role=AXButton|ax_label=Appearance|ax_focused=1|' 'keyboard: Shift-Tab focuses the Appearance AX button'
  key_check activate-appearance 'title=Appearance' 'keyboard: Space selects Appearance'
  key_check activate-appearance '|ax_focused=0|' 'keyboard: selecting a tab clears the focus flag'
  key_check activate-general 'title=General' 'keyboard: Space selects General'
  key_check activate-calendars 'title=Calendars' 'keyboard: Space selects Calendars'
  key_check activate-general-again 'title=General' 'keyboard: Space returns to General'
  key_check lead-initial 'focus=Meeting lead time|' 'keyboard: Tab reaches Meeting lead time'
  key_check lead-initial '|ax_role=AXIncrementor|ax_label=Meeting lead time|ax_focused=1|' 'keyboard: Meeting lead time is a focused AXIncrementor'
  key_check lead-initial 'meeting_lead=5' 'keyboard: Meeting lead time starts at 5'
  key_check lead-up 'meeting_lead=6' 'keyboard: Up raises Meeting lead time to 6'
  key_check lead-down 'meeting_lead=5' 'keyboard: Down restores Meeting lead time to 5'
  key_check lead-max 'meeting_lead=30' 'keyboard: Meeting lead time clamps at 30'
  key_check lead-max-still 'meeting_lead=30' 'keyboard: Meeting lead time stays at 30 at the upper bound'
  key_check lead-min 'meeting_lead=0' 'keyboard: Meeting lead time clamps at 0'
  key_check lead-min-still 'meeting_lead=0' 'keyboard: Meeting lead time stays at 0 at the lower bound'
  key_check lead-restored 'meeting_lead=5' 'keyboard: Meeting lead time restored to 5'
  key_check top-right-initial '|ax_role=AXCheckBox|ax_label=Open at the top right of the screen|ax_focused=1|' 'keyboard: General switch is a focused AXCheckBox'
  key_check top-right-initial 'always_top_right=0' 'keyboard: General switch starts off'
  key_check top-right-space 'always_top_right=1' 'keyboard: Space turns the General switch on'
  key_check top-right-restored 'always_top_right=0' 'keyboard: Space restores the General switch off'
  key_check agenda-initial 'focus=Agenda length|' 'keyboard: Tab reaches Agenda length'
  key_check agenda-initial '|ax_role=AXIncrementor|ax_label=Agenda length|ax_focused=1|' 'keyboard: Agenda length is a focused AXIncrementor'
  key_check agenda-initial 'agenda_days=7' 'keyboard: Agenda length starts at 7'
  key_check agenda-up 'agenda_days=8' 'keyboard: Up raises Agenda length to 8'
  key_check agenda-down 'agenda_days=7' 'keyboard: Down restores Agenda length to 7'
  key_check agenda-min 'agenda_days=1' 'keyboard: Agenda length clamps at 1'
  key_check agenda-min-still 'agenda_days=1' 'keyboard: Agenda length stays at 1 at the lower bound'
  key_check agenda-max 'agenda_days=31' 'keyboard: Agenda length clamps at 31'
  key_check agenda-max-still 'agenda_days=31' 'keyboard: Agenda length stays at 31 at the upper bound'
  key_check agenda-restored 'agenda_days=7' 'keyboard: Agenda length restored to 7'
  key_check week-numbers-initial '|ax_role=AXCheckBox|ax_label=Show week numbers|ax_focused=1|' 'keyboard: Appearance switch is a focused AXCheckBox'
  key_check week-numbers-initial 'show_week_numbers=0' 'keyboard: Appearance switch starts off'
  key_check week-numbers-space 'show_week_numbers=1' 'keyboard: Space turns the Appearance switch on'
  key_check week-numbers-restored 'show_week_numbers=0' 'keyboard: Space restores the Appearance switch off'
  key_check personal-initial '|ax_role=AXCheckBox|ax_label=Personal, Demo|ax_focused=1|' 'keyboard: Calendars switch is a focused AXCheckBox'
  key_check personal-initial 'calendars=all' 'keyboard: Calendars switch starts on'
  key_check personal-off 'calendars=1' 'keyboard: Space turns the Calendars switch off'
  key_check personal-restored 'calendars=all' 'keyboard: Space restores the Calendars switch on'
  key_check final 'meeting_lead=5 agenda_days=7 always_top_right=0 show_week_numbers=0 show_event_dots=1 calendars=all theme=mocha' 'keyboard: demo preferences restored to starting values'
  if grep -q 'ax_role=AXUnknown' "$LOG.key"; then
    fail_check "$name: no focused control is AXUnknown"
  else
    pass_check "$name: no focused control is AXUnknown"
  fi
  echo "qa-render-check: $name OK: $LOG.key"
}

soft_check() {
  local stage=$1 fragment=$2 desc=$3 line
  line=$(key_line "$stage")
  if [[ -n "$line" && "$line" == *"$fragment"* ]]; then
    pass_check "$desc"
  else
    echo "stage $stage missing [$fragment]: $line" >&2
    echo "qa-render-check: CHECK FAIL $desc" >&2
    SOFT_BAD=1
  fi
}
soft_ends() {
  local stage=$1 suffix=$2 desc=$3 line
  line=$(key_line "$stage")
  if [[ -n "$line" && "$line" == *"$suffix" ]]; then
    pass_check "$desc"
  else
    echo "stage $stage does not end with [$suffix]: $line" >&2
    echo "qa-render-check: CHECK FAIL $desc" >&2
    SOFT_BAD=1
  fi
}

run_settings_calendar_keyboard() {
  local name=settings-calendar-keyboard
  local suite=com.steveafrost.Glance.qa.twocalendars
  LOG="$OUTDIR/$name.log"
  rm -f "$LOG"
  pkill -x Glance 2>/dev/null || true
  defaults delete "$suite" >/dev/null 2>&1 || true
  sleep 0.5
  "$APP/Contents/MacOS/Glance" --show --keep-open -theme mocha --qa-day "$DAY" --qa-today "$TODAY" --qa-demo-data --qa-two-accounts --qa-preferences "$suite" --qa-keys "cmd+comma,tab-calendars,settings-calendar-keyboard-test" > "$LOG" 2>&1 &
  local pid=$!
  local i
  for i in $(seq 1 300); do
    if grep -q '^QA_KEY|stage=final|' "$LOG"; then break; fi
    if ! kill -0 "$pid" 2>/dev/null; then break; fi
    sleep 0.5
  done
  sleep 0.5
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  grep '^QA_KEY|' "$LOG" > "$LOG.key" || true
  cat "$LOG.key"
  grep -q '^QA_KEY|stage=final|' "$LOG" || fail "$name: calendar keyboard test did not finish"
  SOFT_BAD=0
  soft_check initial 'focus=none|title=Calendars' 'calendars keyboard: starts on Calendars with no focus'
  soft_check initial '|ax_focused=0|' 'calendars keyboard: no control is focused at start'
  soft_ends initial '|selected_ids=demo-acme-work,demo-studio-work' 'calendars keyboard: initial demo selection has both Work calendars'
  soft_check focus-general 'focus=General|title=Calendars' 'calendars keyboard: Tab reaches General'
  soft_check focus-appearance 'focus=Appearance|title=Calendars' 'calendars keyboard: Tab reaches Appearance'
  soft_check focus-calendars 'focus=Calendars|title=Calendars' 'calendars keyboard: Tab reaches Calendars'
  soft_check focus-group-acme 'focus=Show or hide all for Acme|' 'calendars keyboard: Tab reaches Acme group control'
  soft_check focus-group-acme '|ax_role=AXButton|ax_label=Hide all in Acme|ax_focused=1|' 'calendars keyboard: Acme group control is focused with account name'
  soft_check focus-group-acme '|ax_id=glance.showAll.Acme|' 'calendars keyboard: Acme group control has stable identity'
  soft_check focus-work-acme 'focus=Work, Acme|' 'calendars keyboard: Tab reaches first Work with account name'
  soft_check focus-work-acme '|ax_role=AXCheckBox|ax_label=Work, Acme|ax_focused=1|' 'calendars keyboard: first Work is focused with account name'
  soft_check focus-work-acme '|ax_id=glance.calendar.demo-acme-work|' 'calendars keyboard: first Work focuses its own row'
  soft_ends focus-work-acme '|selected_ids=demo-acme-work,demo-studio-work' 'calendars keyboard: first Work does not change selection on focus'
  soft_check focus-group-studio 'focus=Show or hide all for Studio|' 'calendars keyboard: Tab reaches Studio group control'
  soft_check focus-group-studio '|ax_role=AXButton|ax_label=Hide all in Studio|ax_focused=1|' 'calendars keyboard: Studio group control is focused with account name'
  soft_check focus-group-studio '|ax_id=glance.showAll.Studio|' 'calendars keyboard: Studio group control has stable identity'
  soft_check focus-work-studio 'focus=Work, Studio|' 'calendars keyboard: Tab reaches second Work with account name'
  soft_check focus-work-studio '|ax_role=AXCheckBox|ax_label=Work, Studio|ax_focused=1|' 'calendars keyboard: second Work is focused with account name'
  soft_check focus-work-studio '|ax_id=glance.calendar.demo-studio-work|' 'calendars keyboard: second Work focuses its own row'
  soft_ends focus-work-studio '|selected_ids=demo-acme-work,demo-studio-work' 'calendars keyboard: second Work does not change selection on focus'
  soft_check shift-tab-group-studio 'focus=Show or hide all for Studio|' 'calendars keyboard: Shift-Tab reaches Studio group control'
  soft_check shift-tab-group-studio '|ax_id=glance.showAll.Studio|' 'calendars keyboard: Shift-Tab focuses Studio group identity'
  soft_check shift-tab-work-acme 'focus=Work, Acme|' 'calendars keyboard: Shift-Tab reaches first Work again'
  soft_check shift-tab-work-acme '|ax_id=glance.calendar.demo-acme-work|' 'calendars keyboard: Shift-Tab focuses first Work identity'
  soft_check tab-group-studio-again 'focus=Show or hide all for Studio|' 'calendars keyboard: Tab returns to Studio group control'
  soft_check tab-work-studio-again 'focus=Work, Studio|' 'calendars keyboard: Tab returns to second Work'
  soft_check work-studio-off 'focus=Work, Studio|' 'calendars keyboard: second Work keeps focus after Space'
  soft_check work-studio-off '|ax_role=AXCheckBox|ax_label=Work, Studio|ax_focused=1|' 'calendars keyboard: second Work stays focused as its own AXCheckBox'
  soft_check work-studio-off '|ax_id=glance.calendar.demo-studio-work|' 'calendars keyboard: Space toggles the second Work target'
  soft_ends work-studio-off '|selected_ids=demo-acme-work' 'calendars keyboard: Space disables only the second Work; first Work stays enabled'
  soft_check work-studio-on 'focus=Work, Studio|' 'calendars keyboard: second Work keeps focus on restore'
  soft_ends work-studio-on '|selected_ids=demo-acme-work,demo-studio-work' 'calendars keyboard: Space restores both Work calendars'
  soft_check focus-group-studio-hide 'focus=Show or hide all for Studio|' 'calendars keyboard: Shift-Tab reaches Studio Hide all'
  soft_check focus-group-studio-hide '|ax_role=AXButton|ax_label=Hide all in Studio|ax_focused=1|' 'calendars keyboard: Studio Hide all is focused with account name'
  soft_check focus-group-studio-hide '|ax_id=glance.showAll.Studio|' 'calendars keyboard: Studio Hide all focuses its group identity'
  soft_check group-studio-hide-all 'focus=Show or hide all for Studio|' 'calendars keyboard: Studio group control keeps focus after Hide all'
  soft_check group-studio-hide-all '|ax_role=AXButton|ax_label=Show all in Studio|ax_focused=1|' 'calendars keyboard: Studio Hide all changes to Show all in Studio'
  soft_check group-studio-hide-all '|ax_id=glance.showAll.Studio|' 'calendars keyboard: Hide all activates the Studio group, not Acme'
  soft_ends group-studio-hide-all '|selected_ids=demo-acme-work' 'calendars keyboard: Hide all disables only Studio; Acme unchanged'
  soft_check group-studio-show-all 'focus=Show or hide all for Studio|' 'calendars keyboard: Studio group control keeps focus after Show all'
  soft_check group-studio-show-all '|ax_role=AXButton|ax_label=Hide all in Studio|ax_focused=1|' 'calendars keyboard: Studio Show all changes back to Hide all in Studio'
  soft_ends group-studio-show-all '|selected_ids=demo-acme-work,demo-studio-work' 'calendars keyboard: Show all restores both Work calendars'
  soft_ends final '|selected_ids=demo-acme-work,demo-studio-work' 'calendars keyboard: final demo selection restored exactly'
  soft_check final 'meeting_lead=5 agenda_days=7 always_top_right=0 show_week_numbers=0 show_event_dots=1 calendars=all theme=mocha' 'calendars keyboard: other demo preferences restored'
  [[ $SOFT_BAD -eq 0 ]] || fail "$name: calendar keyboard checks failed"
  echo "qa-render-check: $name OK: $LOG.key"
}

run_popover_keyboard() {
  local name=popover-keyboard
  LOG="$OUTDIR/$name.log"
  rm -f "$LOG"
  pkill -x Glance 2>/dev/null || true
  sleep 0.5
  "$APP/Contents/MacOS/Glance" --show --keep-open -theme mocha --qa-day "$DAY" --qa-today "$DAY" --qa-now 2026-03-09T08:00 --qa-demo-data --qa-preferences com.steveafrost.Glance.qa.popoverkeys --qa-keys "popover-keyboard-test" > "$LOG" 2>&1 &
  local pid=$!
  local i
  for i in $(seq 1 300); do
    if grep -q '^QA_KEY|stage=final|' "$LOG"; then break; fi
    if ! kill -0 "$pid" 2>/dev/null; then break; fi
    sleep 0.5
  done
  sleep 0.5
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  grep '^QA_KEY|' "$LOG" > "$LOG.key" || true
  cat "$LOG.key"
  grep -q '^QA_KEY|stage=final|' "$LOG" || fail "$name: popover keyboard test did not finish"
  local initial_events
  initial_events=$(key_line initial | sed -n 's/.*|agenda_events=\([0-9]*\)|.*/\1/p')
  key_check initial 'focus=grid|' 'popover keyboard: starts with focus on the grid'
  key_check initial '|visible=1|' 'popover keyboard: popover is visible'
  key_check initial '|focus_label=Join Google Meet meeting for Standup|' 'popover keyboard: Up next Join names Standup'
  key_check join-tab 'focus=join|' 'popover keyboard: Tab reaches the Up next Join button'
  key_check join-tab '|focus_label=Join Google Meet meeting for Standup|' 'popover keyboard: Join button names its event on Tab focus'
  key_check agenda-after-join 'focus=agenda|' 'popover keyboard: Tab leaves Join for the agenda'
  key_check join-shift-tab 'focus=join|' 'popover keyboard: Shift-Tab returns to Join'
  key_check join-shift-tab '|focus_label=Join Google Meet meeting for Standup|' 'popover keyboard: Join button names its event on Shift-Tab focus'
  key_check grid-after-join 'focus=grid|' 'popover keyboard: Shift-Tab returns to the grid'
  key_check quickadd-tab-1 'focus=join|' 'popover keyboard: Tab from grid steps through Join'
  key_check quickadd-tab-2 'focus=agenda|' 'popover keyboard: Tab from Join steps through agenda'
  key_check quickadd-tab-3 'focus=quickadd|' 'popover keyboard: Tab reaches the quick add field'
  key_check quickadd-typed '|quickadd=Dentist Fri 14:00|' 'popover keyboard: quick add field holds the typed line'
  key_check quickadd-editor '|editor=1|' 'popover keyboard: Return opens the editor'
  key_check quickadd-editor '|focus=editor-title|' 'popover keyboard: editor focuses the title field'
  key_check quickadd-editor '|title=Dentist|start=2026-03-13 14:00|end=2026-03-13 15:00|repeat=Never|alert=None|calendar=Work|' 'popover keyboard: editor has Dentist on Friday 14:00 to 15:00'
  key_check quickadd-esc 'focus=grid|' 'popover keyboard: Esc in editor returns focus to grid'
  key_check quickadd-esc '|visible=1|' 'popover keyboard: Esc in editor keeps the popover open'
  key_check quickadd-esc '|editor=0|' 'popover keyboard: Esc closes the editor'
  key_check quickadd-esc "|agenda_events=$initial_events|" 'popover keyboard: Esc adds no agenda event'
  key_check search-open 'focus=search|' 'popover keyboard: Cmd-F focuses search'
  key_check search-open '|query=|' 'popover keyboard: search starts with an empty query'
  key_check search-typed '|search=1|query=lunch|matches=2|selected=0|selected_title=Lunch with Priya|' 'popover keyboard: typing lunch finds two events and selects Lunch with Priya'
  key_check search-typed '|quickadd_visible=0|' 'popover keyboard: search replaces the quick add bar'
  key_check search-down '|matches=2|selected=1|selected_title=Team lunch|' 'popover keyboard: Down selects Team lunch'
  key_check search-up '|matches=2|selected=0|selected_title=Lunch with Priya|' 'popover keyboard: Up returns to Lunch with Priya'
  key_check search-return-editor '|editor=1|' 'popover keyboard: Return opens the selected search event'
  key_check search-return-editor '|title=Lunch with Priya|start=2026-03-02 13:30|end=2026-03-02 14:30|repeat=Never|alert=None|calendar=Personal|' 'popover keyboard: editor shows Lunch with Priya'
  key_check search-editor-esc 'focus=grid|' 'popover keyboard: Esc in search editor returns focus to grid'
  key_check search-editor-esc '|visible=1|search=0|query=|' 'popover keyboard: search is closed and quick add is back'
  key_check search-editor-esc '|quickadd_visible=1|' 'popover keyboard: quick add is visible again'
  key_check search-editor-esc '|editor=0|' 'popover keyboard: search editor is closed'
  key_check search-esc-before '|search=1|query=lunch|matches=2|' 'popover keyboard: search is open with lunch before Esc'
  key_check search-esc '|visible=1|search=0|query=|matches=0|' 'popover keyboard: Esc closes search but keeps the popover'
  key_check search-esc '|quickadd_visible=1|' 'popover keyboard: quick add bar is back after Esc closes search'
  key_check search-esc 'focus=grid|' 'popover keyboard: Esc in search returns focus to grid'
  key_check final 'focus=grid|' 'popover keyboard: final focus is on the grid'
  key_check final '|visible=1|search=0|query=|' 'popover keyboard: final popover is visible with no search'
  key_check final '|editor=0|' 'popover keyboard: final editor is closed'
  echo "qa-render-check: $name OK: $LOG.key"
}

run_popover_save_case() {
  local token=$1
  local name="popover-save-$token"
  LOG="$OUTDIR/$name.log"
  rm -f "$LOG"
  pkill -x Glance 2>/dev/null || true
  sleep 0.5
  "$APP/Contents/MacOS/Glance" --show --keep-open -theme mocha --qa-day 2026-03-09 --qa-today 2026-03-09 --qa-now 2026-03-09T08:00 --qa-demo-data --qa-preferences com.steveafrost.Glance.qa.popoversave --qa-keys "popover-save-$token" > "$LOG" 2>&1 &
  local pid=$!
  local i
  for i in $(seq 1 300); do
    if grep -q '^QA_KEY|stage=final|' "$LOG"; then break; fi
    if ! kill -0 "$pid" 2>/dev/null; then break; fi
    sleep 0.5
  done
  sleep 0.5
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  grep '^QA_KEY|' "$LOG" > "$LOG.key" || true
  cat "$LOG.key"
  grep -q '^QA_KEY|stage=final|' "$LOG" || fail "$name: save test did not finish"
}

run_popover_save() {
  local name=popover-save
  run_popover_save_case create
  key_check editor-opened '|editor=1|' 'editor save: Return opens the editor from quick add'
  key_check editor-opened '|title=Standup|start=2026-03-09 09:00|end=2026-03-09 10:00|repeat=Every Day|alert=None|calendar=Work|' 'editor save: quick add fills Standup every day 9:00 with alert None'
  key_check create-saved '|editor=0|' 'editor save: Return saves and closes the editor'
  key_check create-saved '|visible=1|search=0|' 'editor save: popover stays open after Save'
  key_check create-saved '|agenda_events=7|agenda_titles=Standup,Standup,Write release notes,Coffee with Sam,Roadmap workshop,1:1 with Dana,Retro|' 'editor save: new event appears in the agenda at 9:00'
  key_check create-saved '|grid_selected=4|' 'editor save: new event count appears in the month grid'
  key_check create-store '|count=17|' 'editor save: store gains one record'
  key_check create-store 'id=demo-qa-1|title=Standup|start=2026-03-09 09:00|end=2026-03-09 10:00|repeat=daily|alert=none|calendar=Work' 'editor save: stored record has id, title, dates, repeat, alert and calendar'
  run_popover_save_case edit
  key_check search-typed '|matches=1|selected=0|selected_title=Dentist|' 'editor save edit: search finds Dentist'
  key_check editor-opened '|title=Dentist|start=2026-03-06 15:00|end=2026-03-06 15:45|repeat=Never|alert=None|calendar=Personal|' 'editor save edit: editor opens the demo Dentist event'
  key_check title-typed '|title=Dentist edited|' 'editor save edit: typing replaces the title'
  key_check edit-saved '|editor=0|' 'editor save edit: Save closes the editor'
  key_check edit-saved '|agenda_events=6|agenda_titles=Dentist edited,Standup,Write release notes,Coffee with Sam,Roadmap workshop,1:1 with Dana|' 'editor save edit: agenda shows Dentist edited'
  key_check edit-saved '|grid_selected=1|' 'editor save edit: month grid keeps one event on 6 March'
  key_check edit-store '|count=16|' 'editor save edit: store keeps the original record count'
  key_check edit-store 'id=demo-3|title=Dentist edited|start=2026-03-06 15:00|end=2026-03-06 15:45|repeat=never|alert=none|calendar=Personal' 'editor save edit: stored record has the edited title and original dates'
  run_popover_save_case delete
  key_check editor-opened '|title=Dentist|start=2026-03-06 15:00|end=2026-03-06 15:45|' 'editor save delete: editor opens Dentist from clean demo state'
  key_check delete-done '|editor=0|' 'editor save delete: confirmation closes the editor'
  key_check delete-done '|agenda_events=5|agenda_titles=Standup,Write release notes,Coffee with Sam,Roadmap workshop,1:1 with Dana|' 'editor save delete: agenda no longer shows Dentist'
  key_check delete-done '|grid_selected=0|' 'editor save delete: month grid count for 6 March is zero'
  key_check delete-store '|count=15|' 'editor save delete: store drops one record'
  if grep -F 'id=demo-3|' "$LOG.key" >/dev/null; then
    fail_check 'editor save delete: deleted record is gone from the store'
  else
    pass_check 'editor save delete: deleted record is gone from the store'
  fi
  echo "qa-render-check: $name OK: $OUTDIR/$name-*.log.key"
}

run_popover_quickadd_natural() {
  local name="popover-quickadd-natural"
  LOG="$OUTDIR/$name.log"
  rm -f "$LOG"
  pkill -x Glance 2>/dev/null || true
  sleep 0.5
  "$APP/Contents/MacOS/Glance" --show --keep-open -theme mocha --qa-day 2026-03-09 --qa-today 2026-03-09 --qa-now 2026-03-09T08:00 --qa-demo-data --qa-preferences com.steveafrost.Glance.qa.quickaddnatural --qa-keys "popover-quickadd-natural" > "$LOG" 2>&1 &
  local pid=$!
  local i
  for i in $(seq 1 300); do
    if grep -q '^QA_KEY|stage=final|' "$LOG"; then break; fi
    if ! kill -0 "$pid" 2>/dev/null; then break; fi
    sleep 0.5
  done
  sleep 0.5
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  grep '^QA_KEY|' "$LOG" > "$LOG.key" || true
  cat "$LOG.key"
  grep -q '^QA_KEY|stage=final|' "$LOG" || fail "$name: quick add test did not finish"
  key_check quickadd-typed '|quickadd=Standup weekdays 9:00 #Personal|' 'quick add natural: field holds the typed line'
  key_check editor-opened '|title=Standup|start=2026-03-09 09:00|end=2026-03-09 10:00|repeat=Every Weekday|alert=None|calendar=Personal|' 'quick add natural: weekdays and #Personal fill the editor'
  key_check escaped '|editor=0|' 'quick add natural: Esc closes the editor'
  echo "qa-render-check: $name OK: $OUTDIR/$name.log.key"
}

run_dump quickadd-message popover dump-quickadd-message
run_dump search popover dump-search
run_dump upnext-join popover dump-upnext-join
run_dump upnext-now popover dump-upnext-now
run_dump upnext-empty popover dump-upnext-empty
run_dump editor-repeat-alert window dump-editor-repeat-alert
run_dump editor-custom window dump-editor-custom
run_settings settings-general general
run_settings settings-appearance appearance
run_settings settings-calendars calendars
run_settings_focus
run_settings_keyboard
run_settings_calendar_keyboard
run_popover_save
run_popover_quickadd_natural
run_popover_keyboard

echo "qa-render-check: OK ($OUTDIR)"
