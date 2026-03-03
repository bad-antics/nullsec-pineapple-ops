#!/bin/bash
# Title: Rogue AP Detector
# Description: Hunts for rogue access points, evil twins, and unauthorized SSIDs by comparing against a whitelist of known-good APs
# Category: Blue Team
# Author: bad-antics
# Version: 1.0
# Target: WiFi Pineapple Mark VII

# ═══════════════════════════════════════════════
#  Rogue AP Detector — Evil Twin & Rogue Hunter
#  NullSec Pineapple Ops Center — Mark VII
# ═══════════════════════════════════════════════

IFACE="${1:-wlan1mon}"
SCAN_TIME="${2:-45}"
OUTDIR="/root/loot/rogue-detector"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
RESULTS="$OUTDIR/rogue_${TIMESTAMP}.txt"
KNOWN_FILE="$OUTDIR/known_aps.csv"
CSVOUT="/tmp/rogue_scan_$$"

mkdir -p "$OUTDIR"

echo "╔═══════════════════════════════════════╗"
echo "║  NullSec Rogue AP Detector — Mark VII  ║"
echo "╚═══════════════════════════════════════╝"
echo ""
echo "[*] Interface: $IFACE"
echo "[*] Scan Time: ${SCAN_TIME}s"
echo ""

# Initialize known AP whitelist if not exists
if [ ! -f "$KNOWN_FILE" ]; then
    cat > "$KNOWN_FILE" << 'KNOWN'
# NullSec Rogue Detector — Known AP Whitelist
# Add authorized BSSIDs below, one per line
# Format: BSSID,ESSID
# Example: AA:BB:CC:DD:EE:FF,CorporateWiFi
KNOWN
    echo "[*] Created new whitelist: $KNOWN_FILE"
    echo "[*] Add your authorized APs to reduce false positives"
fi

KNOWN_COUNT=$(grep -v "^#" "$KNOWN_FILE" | grep -v "^$" | wc -l)
echo "[*] Known AP whitelist: $KNOWN_COUNT entries"

# Ensure monitor mode
if ! iwconfig "$IFACE" 2>/dev/null | grep -q "Monitor"; then
    BASE_IFACE=$(echo "$IFACE" | sed 's/mon$//')
    echo "[*] Enabling monitor mode on $BASE_IFACE..."
    airmon-ng start "$BASE_IFACE" 2>/dev/null
fi

# Run scan
echo "[*] Scanning for ${SCAN_TIME}s..."
timeout "$SCAN_TIME" airodump-ng "$IFACE" -w "$CSVOUT" --output-format csv 2>/dev/null &
sleep $((SCAN_TIME + 2))
killall airodump-ng 2>/dev/null

CSV_FILE="${CSVOUT}-01.csv"
if [ ! -f "$CSV_FILE" ]; then
    echo "[!] No scan data. Check interface."
    exit 1
fi

echo "[*] Analyzing for rogue APs..."

# Extract all detected APs
grep -E "^([0-9A-Fa-f]{2}:){5}" "$CSV_FILE" | \
    awk -F',' '{gsub(/^ +| +$/,"",$1); gsub(/^ +| +$/,"",$14); print $1","$14}' > /tmp/rogue_detected.csv

TOTAL=$(wc -l < /tmp/rogue_detected.csv)

# Start report
cat > "$RESULTS" << EOF
╔══════════════════════════════════════════════════════════════╗
║           NullSec Rogue AP Detection Report                  ║
║           Scan: $(date)                ║
╚══════════════════════════════════════════════════════════════╝

  Total APs Detected:    $TOTAL
  Known AP Whitelist:    $KNOWN_COUNT entries
  Interface:             $IFACE
  Scan Duration:         ${SCAN_TIME}s

EOF

# === Evil Twin Detection ===
echo "── Evil Twin Check ─────────────────────────────────────" >> "$RESULTS"
echo "" >> "$RESULTS"

# Find duplicate ESSIDs (same name, different BSSID = possible evil twin)
DUPE_ESSIDS=$(awk -F',' '{gsub(/^ +| +$/,"",$2); if(length($2)>0) print $2}' /tmp/rogue_detected.csv | sort | uniq -d)
TWIN_COUNT=0

if [ -n "$DUPE_ESSIDS" ]; then
    echo "$DUPE_ESSIDS" | while read ESSID; do
        if [ -n "$ESSID" ]; then
            BSSID_COUNT=$(grep ",$ESSID$" /tmp/rogue_detected.csv | wc -l)
            echo "  ⛔ ALERT: \"$ESSID\" has $BSSID_COUNT BSSIDs (possible evil twin)" >> "$RESULTS"
            grep ",$ESSID$" /tmp/rogue_detected.csv | while read line; do
                echo "     └── $line" >> "$RESULTS"
            done
            echo "" >> "$RESULTS"
            TWIN_COUNT=$((TWIN_COUNT + 1))
        fi
    done
    TWIN_COUNT=$(echo "$DUPE_ESSIDS" | grep -c ".")
    echo "[!] Evil twin patterns: $TWIN_COUNT"
else
    echo "  ✅ No evil twin patterns detected" >> "$RESULTS"
    echo "" >> "$RESULTS"
    echo "[✓] No evil twin patterns"
fi

# === Unauthorized AP Check ===
echo "── Unauthorized AP Check ───────────────────────────────" >> "$RESULTS"
echo "" >> "$RESULTS"

if [ "$KNOWN_COUNT" -gt 0 ]; then
    KNOWN_BSSIDS=$(grep -v "^#" "$KNOWN_FILE" | grep -v "^$" | awk -F',' '{print $1}')
    UNKNOWN_APS=$(grep -v -F "$KNOWN_BSSIDS" /tmp/rogue_detected.csv 2>/dev/null | wc -l || echo "$TOTAL")
    echo "  Known/Authorized:    $KNOWN_COUNT" >> "$RESULTS"
    echo "  Unknown/Rogue:       $UNKNOWN_APS" >> "$RESULTS"
    echo "" >> "$RESULTS"
    
    if [ "$UNKNOWN_APS" -gt 0 ]; then
        echo "  Unauthorized APs:" >> "$RESULTS"
        grep -v -F "$KNOWN_BSSIDS" /tmp/rogue_detected.csv 2>/dev/null | head -20 | while read line; do
            echo "    ⚠️  $line" >> "$RESULTS"
        done
        echo "" >> "$RESULTS"
    fi
else
    echo "  ℹ️  No whitelist configured — all APs treated as unknown" >> "$RESULTS"
    echo "     Add authorized BSSIDs to: $KNOWN_FILE" >> "$RESULTS"
    echo "" >> "$RESULTS"
fi

# === Suspicious Open Networks ===
echo "── Suspicious Open Networks ──────────────────────────" >> "$RESULTS"
echo "" >> "$RESULTS"

OPEN_COUNT=$(grep -E "^([0-9A-Fa-f]{2}:){5}" "$CSV_FILE" | grep -ci "OPN" || echo 0)

if [ "$OPEN_COUNT" -gt 0 ]; then
    echo "  ⚠️  $OPEN_COUNT open network(s) — potential honeypots:" >> "$RESULTS"
    grep -E "^([0-9A-Fa-f]{2}:){5}" "$CSV_FILE" | grep -i "OPN" | \
        awk -F',' '{gsub(/^ +| +$/,"",$1); gsub(/^ +| +$/,"",$14); gsub(/^ +| +$/,"",$9);
            printf "     %s  ESSID: %-20s  PWR: %s dBm\n", $1, $14, $9}' >> "$RESULTS"
    echo "" >> "$RESULTS"
else
    echo "  ✅ No open networks detected" >> "$RESULTS"
    echo "" >> "$RESULTS"
fi

# === Full Inventory ===
echo "── All Detected APs ────────────────────────────────────" >> "$RESULTS"
echo "" >> "$RESULTS"
printf "  %-18s  %-4s  %-6s  %-12s  %s\n" "BSSID" "CH" "PWR" "SECURITY" "ESSID" >> "$RESULTS"
echo "  ──────────────────  ────  ──────  ────────────  ──────────────" >> "$RESULTS"

grep -E "^([0-9A-Fa-f]{2}:){5}" "$CSV_FILE" | \
    awk -F',' '{
        gsub(/^ +| +$/,"",$1); gsub(/^ +| +$/,"",$4);
        gsub(/^ +| +$/,"",$6); gsub(/^ +| +$/,"",$9);
        gsub(/^ +| +$/,"",$14);
        printf "  %-18s  %-4s  %-6s  %-12s  %s\n", $1, $4, $9" dBm", $6, $14
    }' >> "$RESULTS"

# Summary
echo ""
echo "═══════════════════════════════════════"
echo "  Rogue AP Detection Summary"
echo "═══════════════════════════════════════"
echo "  Total APs:       $TOTAL"
echo "  Evil Twins:      $TWIN_COUNT"
echo "  Open Networks:   $OPEN_COUNT"
echo "═══════════════════════════════════════"
echo ""
echo "[✓] Report: $RESULTS"

# Cleanup
rm -f "${CSVOUT}"* /tmp/rogue_detected.csv 2>/dev/null

exit 0
