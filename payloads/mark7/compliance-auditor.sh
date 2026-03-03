#!/bin/bash
# Title: Compliance Auditor
# Description: Audits all visible WiFi networks against security best practices — checks for WPA3, WPS, weak encryption, and generates a compliance report
# Category: Blue Team
# Author: bad-antics
# Version: 1.0
# Target: WiFi Pineapple Mark VII

# ═══════════════════════════════════════════════
#  Compliance Auditor — WiFi Security Policy Check
#  NullSec Pineapple Ops Center — Mark VII
# ═══════════════════════════════════════════════

IFACE="${1:-wlan1mon}"
SCAN_TIME="${2:-30}"
OUTDIR="/root/loot/compliance-auditor"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
REPORT="$OUTDIR/audit_${TIMESTAMP}.txt"
CSVOUT="/tmp/compliance_scan_$$"

mkdir -p "$OUTDIR"

echo "╔═══════════════════════════════════════╗"
echo "║  NullSec Compliance Auditor — Mark VII ║"
echo "╚═══════════════════════════════════════╝"
echo ""
echo "[*] Interface: $IFACE"
echo "[*] Scan Time: ${SCAN_TIME}s"
echo ""

# Ensure monitor mode
if ! iwconfig "$IFACE" 2>/dev/null | grep -q "Monitor"; then
    BASE_IFACE=$(echo "$IFACE" | sed 's/mon$//')
    echo "[*] Enabling monitor mode on $BASE_IFACE..."
    airmon-ng start "$BASE_IFACE" 2>/dev/null
fi

# Run scan
echo "[*] Scanning all channels for ${SCAN_TIME}s..."
timeout "$SCAN_TIME" airodump-ng "$IFACE" -w "$CSVOUT" --output-format csv 2>/dev/null &
sleep $((SCAN_TIME + 2))
killall airodump-ng 2>/dev/null

echo "[*] Scan complete. Analyzing results..."

# Parse results
CSV_FILE="${CSVOUT}-01.csv"
if [ ! -f "$CSV_FILE" ]; then
    echo "[!] No scan data captured. Check interface."
    exit 1
fi

# Count by security type
TOTAL=$(grep -cE "^([0-9A-Fa-f]{2}:){5}" "$CSV_FILE" 2>/dev/null || echo 0)
WPA3=$(grep -ci "WPA3" "$CSV_FILE" 2>/dev/null || echo 0)
WPA2=$(grep -i "WPA2" "$CSV_FILE" 2>/dev/null | grep -cvi "WPA3" || echo 0)
WEP=$(grep -ci "WEP" "$CSV_FILE" 2>/dev/null || echo 0)
OPEN=$(grep -E "^([0-9A-Fa-f]{2}:){5}" "$CSV_FILE" 2>/dev/null | grep -cE ",\s*OPN\s*," || echo 0)
HIDDEN=$(grep -E "^([0-9A-Fa-f]{2}:){5}" "$CSV_FILE" 2>/dev/null | awk -F',' '{gsub(/^ +| +$/,"",$14); if(length($14)<1) c++} END{print c+0}')

# Compliance score
FAILS=$((WEP + OPEN))
if [ "$TOTAL" -gt 0 ]; then
    COMPLIANCE_PCT=$(( ((TOTAL - FAILS) * 100) / TOTAL ))
else
    COMPLIANCE_PCT=100
fi

# Generate report
cat > "$REPORT" << EOF
╔══════════════════════════════════════════════════════════════╗
║           NullSec WiFi Compliance Audit Report               ║
║           Generated: $(date)           ║
╚══════════════════════════════════════════════════════════════╝

── Network Summary ──────────────────────────────────────────
  Total Networks:       $TOTAL
  WPA3 (Strongest):    $WPA3
  WPA2 (Standard):     $WPA2
  WEP (Vulnerable):    $WEP
  Open (No Auth):      $OPEN
  Hidden SSIDs:        $HIDDEN
  
  Compliance Score:    ${COMPLIANCE_PCT}%

── Compliance Checks ────────────────────────────────────────
EOF

# Run checks
if [ "$WEP" -gt 0 ]; then
    echo "  ⛔ FAIL: $WEP network(s) using WEP encryption" >> "$REPORT"
    echo "          WEP is trivially broken and must be replaced" >> "$REPORT"
fi

if [ "$OPEN" -gt 0 ]; then
    echo "  ⛔ FAIL: $OPEN open network(s) with no encryption" >> "$REPORT"
    echo "          All networks must use WPA2 or WPA3" >> "$REPORT"
fi

if [ "$WPA3" -eq 0 ] && [ "$TOTAL" -gt 0 ]; then
    echo "  ⚠️  WARN: No WPA3 adoption detected" >> "$REPORT"
    echo "          WPA3 migration should be planned" >> "$REPORT"
fi

if [ "$HIDDEN" -gt 0 ]; then
    echo "  ℹ️  INFO: $HIDDEN hidden network(s) detected" >> "$REPORT"
    echo "          Hidden SSIDs do not improve security" >> "$REPORT"
fi

if [ "$FAILS" -eq 0 ]; then
    echo "  ✅ PASS: No critically insecure networks detected" >> "$REPORT"
fi

# Add network inventory
echo "" >> "$REPORT"
echo "── Network Inventory ────────────────────────────────────" >> "$REPORT"
echo "" >> "$REPORT"
printf "  %-18s  %-4s  %-6s  %-14s  %s\n" "BSSID" "CH" "PWR" "SECURITY" "ESSID" >> "$REPORT"
echo "  ──────────────────  ────  ──────  ──────────────  ──────────────" >> "$REPORT"

grep -E "^([0-9A-Fa-f]{2}:){5}" "$CSV_FILE" 2>/dev/null | \
    sort -t',' -k9 -n -r | \
    awk -F',' '{
        gsub(/^ +| +$/,"",$1);
        gsub(/^ +| +$/,"",$4);
        gsub(/^ +| +$/,"",$6);
        gsub(/^ +| +$/,"",$9);
        gsub(/^ +| +$/,"",$14);
        printf "  %-18s  %-4s  %-6s  %-14s  %s\n", $1, $4, $9" dBm", $6, $14
    }' >> "$REPORT"

# Print results
echo ""
echo "═══════════════════════════════════════"
echo "  Compliance Audit Results"
echo "═══════════════════════════════════════"
echo "  Networks:    $TOTAL"
echo "  Failures:    $FAILS"
echo "  Score:       ${COMPLIANCE_PCT}%"
echo "═══════════════════════════════════════"
echo ""
echo "[✓] Report saved: $REPORT"

# Cleanup
rm -f "${CSVOUT}"* 2>/dev/null

exit 0
