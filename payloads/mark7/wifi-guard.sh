#!/bin/bash
# Title: WiFi Guard
# Description: Blue-team WiFi security monitor for Mark VII — continuously scans for rogue APs, evil twins, deauth floods, and unauthorized devices
# Category: Blue Team
# Author: bad-antics
# Version: 1.0
# Target: WiFi Pineapple Mark VII

# ═══════════════════════════════════════════════
#  WiFi Guard — Continuous Security Monitor
#  NullSec Pineapple Ops Center — Mark VII
# ═══════════════════════════════════════════════

IFACE="${1:-wlan1mon}"
DURATION="${2:-120}"
OUTDIR="/root/loot/wifi-guard"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
LOGFILE="$OUTDIR/guard_${TIMESTAMP}.log"
ALERTLOG="$OUTDIR/alerts_${TIMESTAMP}.log"
BASELINE="$OUTDIR/baseline.csv"

mkdir -p "$OUTDIR"

echo "╔═══════════════════════════════════════╗"
echo "║  NullSec WiFi Guard — Mark VII        ║"
echo "╚═══════════════════════════════════════╝"
echo ""
echo "[*] Interface: $IFACE"
echo "[*] Duration:  ${DURATION}s"
echo "[*] Output:    $OUTDIR"
echo ""

# Ensure monitor mode
if ! iwconfig "$IFACE" 2>/dev/null | grep -q "Monitor"; then
    BASE_IFACE=$(echo "$IFACE" | sed 's/mon$//')
    echo "[*] Enabling monitor mode on $BASE_IFACE..."
    airmon-ng start "$BASE_IFACE" 2>/dev/null
fi

echo "[$(date)] WiFi Guard initialized" > "$LOGFILE"
echo "[$(date)] Interface: $IFACE | Duration: ${DURATION}s" >> "$LOGFILE"
touch "$ALERTLOG"

# Capture baseline (10 second snapshot)
echo "[*] Capturing baseline AP snapshot (10s)..."
timeout 10 airodump-ng "$IFACE" -w /tmp/wg_baseline --output-format csv 2>/dev/null &
sleep 11
killall airodump-ng 2>/dev/null

# Parse baseline
cat /tmp/wg_baseline-01.csv 2>/dev/null | \
    grep -E "^([0-9A-Fa-f]{2}:){5}" | \
    awk -F',' '{gsub(/^ +| +$/,"",$1); gsub(/^ +| +$/,"",$14); print $1","$14}' > "$BASELINE"

BASELINE_COUNT=$(wc -l < "$BASELINE" 2>/dev/null || echo 0)
echo "[*] Baseline: $BASELINE_COUNT known APs"
echo "[*] Starting continuous monitoring for ${DURATION}s..."
echo ""

# Main monitoring loop
ALERT_COUNT=0
END_TIME=$(($(date +%s) + DURATION))
SCAN_NUM=0

while [ $(date +%s) -lt $END_TIME ]; do
    SCAN_NUM=$((SCAN_NUM + 1))
    REMAINING=$((END_TIME - $(date +%s)))
    echo -ne "\r[*] Scan #${SCAN_NUM} | ${REMAINING}s remaining | Alerts: ${ALERT_COUNT}   "

    # Quick scan
    CSVOUT="/tmp/wg_scan_${SCAN_NUM}"
    timeout 8 airodump-ng "$IFACE" -w "$CSVOUT" --output-format csv 2>/dev/null &
    sleep 9
    killall airodump-ng 2>/dev/null

    # Parse current APs
    CURRENT=$(cat "${CSVOUT}-01.csv" 2>/dev/null | \
        grep -E "^([0-9A-Fa-f]{2}:){5}" | \
        awk -F',' '{gsub(/^ +| +$/,"",$1); gsub(/^ +| +$/,"",$14); print $1","$14}')

    # Check for new APs not in baseline
    if [ -n "$CURRENT" ]; then
        NEW_APS=$(echo "$CURRENT" | grep -v -F -f "$BASELINE" 2>/dev/null)
        if [ -n "$NEW_APS" ]; then
            echo ""
            echo "[!] ALERT: New AP(s) detected!"
            echo "[$(date)] ALERT: New AP(s) detected" >> "$ALERTLOG"
            echo "$NEW_APS" | while read line; do
                echo "    $line"
                echo "  $line" >> "$ALERTLOG"
            done
            ALERT_COUNT=$((ALERT_COUNT + $(echo "$NEW_APS" | wc -l)))
        fi
    fi

    # Check for high deauth frame count (basic detection)
    DEAUTH_COUNT=$(cat "${CSVOUT}-01.csv" 2>/dev/null | grep -ci "deauth" || echo 0)
    if [ "$DEAUTH_COUNT" -gt 0 ]; then
        echo ""
        echo "[!] ALERT: Deauth activity detected ($DEAUTH_COUNT indicators)"
        echo "[$(date)] ALERT: Deauth activity ($DEAUTH_COUNT)" >> "$ALERTLOG"
        ALERT_COUNT=$((ALERT_COUNT + 1))
    fi

    # Cleanup temp files
    rm -f "${CSVOUT}"* 2>/dev/null
    sleep 2
done

echo ""
echo ""

# Generate summary
echo "═══════════════════════════════════════" | tee -a "$LOGFILE"
echo "  WiFi Guard — Summary" | tee -a "$LOGFILE"
echo "═══════════════════════════════════════" | tee -a "$LOGFILE"
echo "  Duration:      ${DURATION}s" | tee -a "$LOGFILE"
echo "  Scans Run:     $SCAN_NUM" | tee -a "$LOGFILE"
echo "  Baseline APs:  $BASELINE_COUNT" | tee -a "$LOGFILE"
echo "  Total Alerts:  $ALERT_COUNT" | tee -a "$LOGFILE"
echo "═══════════════════════════════════════" | tee -a "$LOGFILE"
echo ""

if [ "$ALERT_COUNT" -gt 0 ]; then
    echo "[!] $ALERT_COUNT alert(s) — review $ALERTLOG"
    cat "$ALERTLOG" >> "$LOGFILE"
else
    echo "[✓] No threats detected during monitoring period"
fi

echo "[*] Full log: $LOGFILE"

# Cleanup
rm -f /tmp/wg_baseline* /tmp/wg_scan_* 2>/dev/null

exit 0
