#!/usr/bin/env bash
# Status Trio — battery / charging-power diagnostics (read-only).
#
# Purpose: let a user (for example on a Hackintosh with VirtualSMC) collect the
# facts needed to explain why the "Charger input" / "充电器输入" row reads
# unavailable. It changes nothing, needs no sudo, installs nothing, and writes
# one plain-text report the user can send back.
#
# Usage:
#   bash scripts/collect-power-diagnostics.sh [output-file]
# Default output: ~/Desktop/status-trio-power-diagnostics-<timestamp>.txt
set -u

OUT="${1:-$HOME/Desktop/status-trio-power-diagnostics-$(date +%Y%m%d-%H%M%S).txt}"

# Redact device identifiers before the report can be shared publicly.
redact() {
  sed -E \
    -e 's/(Serial Number[^:]*: ).*/\1[redacted]/' \
    -e 's/("Serial" = ")[^"]*"/\1[redacted]"/' \
    -e 's/("BatterySerialNumber" = ")[^"]*"/\1[redacted]"/' \
    -e 's/(Hardware UUID: ).*/\1[redacted]/' \
    -e 's/(Provisioning UDID: ).*/\1[redacted]/'
}
say() { printf '\n== %s ==\n' "$*"; }

{
echo "Status Trio power diagnostics"
echo "generated: $(date '+%Y-%m-%d %H:%M:%S %z')"

say "System"
sw_vers
echo "arch: $(uname -m)"
echo "hw.model: $(sysctl -n hw.model 2>/dev/null)"
echo "cpu: $(sysctl -n machdep.cpu.brand_string 2>/dev/null)"

say "Power source (pmset)"
pmset -g batt 2>&1
pmset -g ps 2>&1

# Keep the battery/power sections; drop the long, irrelevant wake schedule.
say "Hardware + Power (system_profiler)"
system_profiler SPHardwareDataType SPPowerDataType 2>/dev/null | sed '/^ *Power Events:/,$d' | redact

# Top-level keys only: " = " with spaces, so a nested blob cannot match.
say "AppleSmartBattery registry (top-level subset)"
ioreg -rn AppleSmartBattery 2>/dev/null \
  | grep -E '^[[:space:]]*"(ExternalConnected|IsCharging|CurrentCapacity|MaxCapacity|Voltage|InstantAmperage|Amperage|CycleCount|Temperature)" = ' \
  | sed -E 's/^[[:space:]]+//' | sort -u

# PowerTelemetryData is the app's fallback source for charger input.
say "PowerTelemetryData (fallback source for charger input)"
ioreg -rn AppleSmartBattery 2>/dev/null | grep -o '"PowerTelemetryData" = {[^}]*}' | head -1 \
  | grep -oE '"(SystemPowerIn|SystemVoltageIn|SystemCurrentIn|BatteryPower|AdapterEfficiencyLoss)"=[0-9]+' \
  || echo "PowerTelemetryData: absent or unreadable"

# Intel-era fallback: BatteryData.AdapterPower / SystemPower are 32-bit
# integers carrying IEEE-754 float bits (used by many open-source monitors).
say "BatteryData power (Intel fallback: 32-bit float bits)"
BATTERY_DATA=$(ioreg -rn AppleSmartBattery 2>/dev/null | grep -o '"BatteryData" = {[^}]*}' | head -1)
for key in AdapterPower SystemPower BatteryPower; do
  raw=$(printf '%s' "$BATTERY_DATA" | grep -oE "\"$key\"=[0-9]+" | head -1 | cut -d= -f2)
  if [ -n "${raw:-}" ]; then
    watts=$(perl -e 'printf "%.2f", unpack("f",pack("L",$ARGV[0]))' "$raw" 2>/dev/null)
    printf '%s: raw=%s -> %s W\n' "$key" "$raw" "$watts"
  else
    printf '%s: absent/empty\n' "$key"
  fi
done

say "SMC / VirtualSMC presence"
ioreg -l 2>/dev/null | grep -qi virtualsmc && echo "VirtualSMC: detected" || echo "VirtualSMC: not detected"
kmutil showloaded 2>/dev/null | grep -iE 'virtualsmc|applesmc' || echo "kmutil: no SMC entries (may require root)"
ioreg -c AppleSMC -r 2>/dev/null | grep -q AppleSMC && echo "AppleSMC service: present" || echo "AppleSMC service: absent"

# Raw SMC keys. This is the only piece built-in tools cannot show.
say "SMC raw keys (PDTR=PSTR=adapter-input/system-total floats)"
TMP="$(mktemp -d 2>/dev/null || echo /tmp/stdiag.$$)"; mkdir -p "$TMP"
cat > "$TMP/smc.swift" <<'SWIFT'
import Foundation
import IOKit
func cc(_ s: String) -> UInt32? { let b = Array(s.utf8); guard b.count == 4, b.allSatisfy({ $0 < 128 }) else { return nil }; return b.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) } }
func le32(_ x: [UInt8], _ o: Int) -> UInt32 { (0..<4).reduce(UInt32(0)) { $0 | UInt32(x[o + $1]) << (UInt32($1) * 8) } }
func tn(_ t: UInt32) -> String { String(bytes: [UInt8((t >> 24) & 255), UInt8((t >> 16) & 255), UInt8((t >> 8) & 255), UInt8(t & 255)], encoding: .ascii) ?? "?" }
let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
guard svc != 0 else { print("AppleSMC: service not found"); exit(0) }
defer { IOObjectRelease(svc) }
var c: io_connect_t = 0
guard IOServiceOpen(svc, mach_task_self_, 0, &c) == KERN_SUCCESS else { print("AppleSMC: open failed"); exit(0) }
defer { IOServiceClose(c) }
func ex(_ r: [UInt8]) -> [UInt8]? { var o = [UInt8](repeating: 0, count: 80); var s = 80; let k = r.withUnsafeBytes { i in o.withUnsafeMutableBytes { m in IOConnectCallStructMethod(c, 2, i.baseAddress, i.count, m.baseAddress, &s) } }; return (k == KERN_SUCCESS && s == 80) ? o : nil }
for name in ["PDTR", "PSTR", "ACID", "AC-N"] {
  guard let key = cc(name) else { continue }
  var q = [UInt8](repeating: 0, count: 80)
  for x in 0..<4 { q[x] = UInt8(truncatingIfNeeded: key >> (UInt32(x) * 8)) }
  q[42] = 9
  guard let info = ex(q), info[40] == 0 else { print("\(name): no such key"); continue }
  let sz = le32(info, 28), ty = le32(info, 32)
  q.replaceSubrange(28..<32, with: info[28..<32]); q[42] = 5
  guard let resp = ex(q), resp[40] == 0 else { print("\(name): read failed"); continue }
  let pay = Array(resp[48..<(48 + Int(sz))])
  let hex = pay.map { String(format: "%02x", $0) }.joined()
  var val = ""
  if ty == 0x666c7420, sz == 4 { val = String(format: " = %.3f", Float(bitPattern: le32(pay, 0))) }
  print("\(name): type=\(tn(ty)) size=\(sz) bytes=\(hex)\(val)")
}
SWIFT
if command -v xcrun >/dev/null 2>&1 && xcrun --find swiftc >/dev/null 2>&1; then
  if xcrun swiftc -O -module-cache-path "$TMP/mc" "$TMP/smc.swift" -o "$TMP/smc" >/dev/null 2>"$TMP/err"; then
    "$TMP/smc"
  else
    echo "(SMC reader compile failed; built-in probes above still apply)"
    sed -n '1,3p' "$TMP/err" 2>/dev/null
  fi
else
  echo "(swiftc unavailable — raw SMC keys skipped; built-in probes above still apply)"
fi
rm -rf "$TMP" 2>/dev/null

say "Summary"
# The app can obtain charger input from any of three independent sources:
#   1. SMC PDTR                         (Apple Silicon; some Intel, model-dependent)
#   2. PowerTelemetryData.SystemPowerIn (Apple Silicon battery key)
#   3. BatteryData.AdapterPower         (many genuine Intel Macs)
ioreg -rn AppleSmartBattery 2>/dev/null | grep -q '"PowerTelemetryData"' \
  && echo "PowerTelemetryData: present" || echo "PowerTelemetryData: absent"
printf '%s' "$BATTERY_DATA" | grep -qE '"AdapterPower"=[0-9]+' \
  && echo "BatteryData.AdapterPower: present" || echo "BatteryData.AdapterPower: absent/empty"
echo "Charger-input sources = SMC PDTR (see SMC section) | PowerTelemetryData.SystemPowerIn | BatteryData.AdapterPower."
echo "Diagnosis: if all three are absent, the 'Charger input' row correctly reads unavailable;"
echo "no software can recover it (typical of AMD/VirtualSMC Hackintosh and some Intel Macs)."
} > "$OUT" 2>&1

echo "Wrote: $OUT"
