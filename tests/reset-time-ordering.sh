#!/bin/bash
# Unit tests for reset parsing, anchoring relative windows, and display ordering.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TMP_SWIFT="$(mktemp /tmp/show-llm-usage-reset-time.XXXXXX.swift)"
trap 'rm -f "$TMP_SWIFT"' EXIT

{
  echo 'import Foundation'
  awk '
    /^\/\/\/ Parses absolute reset-date strings/ { in_reset = 1 }
    /^func parseGenericItems/ { in_reset = 0 }
    in_reset { print }
  ' "$SCRIPT_DIR/Sources/main.swift"
  cat <<'SWIFT'

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
        exit(1)
    }
}

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
let now = calendar.date(from: DateComponents(year: 2026, month: 7, day: 20, hour: 12))!
let fetchedAt = calendar.date(from: DateComponents(year: 2026, month: 7, day: 20, hour: 11))!

let stale = parseResetEpoch(
    from: "重設於2026年7月19日 晚上9:39",
    now: now,
    calendar: calendar
)
let nextWeek = parseResetEpoch(
    from: "重設於2026年7月26日 晚上9:39",
    now: now,
    calendar: calendar
)
let yearlessPast = parseResetEpoch(
    from: "7/19 21:39",
    now: now,
    calendar: calendar
)

expect(stale != nil && stale! < now.timeIntervalSince1970, "explicit stale reset should remain in the past")
expect(nextWeek != nil && nextWeek! > now.timeIntervalSince1970, "future reset should remain in the future")
expect(yearlessPast != nil && yearlessPast! < now.timeIntervalSince1970, "recent year-less reset must not jump to next year")

let anchored = parseResetSeconds(
    from: "3 分鐘後重置",
    referenceDate: fetchedAt,
    now: now,
    calendar: calendar
)
expect(anchored == -3420, "relative reset should be anchored to fetched_at")

let ordered = sortedResetKeys([
    (key: "grok", resetEpoch: stale),
    (key: "codex", resetEpoch: nextWeek),
    (key: "zai", resetEpoch: now.addingTimeInterval(3600).timeIntervalSince1970),
    (key: "unknown", resetEpoch: nil),
], now: now)
expect(ordered == ["zai", "codex", "grok", "unknown"], "future resets should sort first; stale and unknown should sink")

print("reset-time-ordering.sh: passed")
SWIFT
} > "$TMP_SWIFT"

swift "$TMP_SWIFT"
