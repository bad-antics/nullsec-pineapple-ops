#!/bin/bash
# Title: Signal Mapper
# Description: Multi-point WiFi signal strength mapper — collects RSSI data at multiple locations to identify coverage gaps and dead zones
# Category: Recon
# Author: bad-antics
# Version: 1.0
# Target: WiFi Pineapple Mark VII

# ═══════════════════════════════════════════════
#  Signal Mapper — WiFi Coverage Analyzer
#  NullSec Pineapple Ops Center — Mark VII
# ═══════════════════════════════════════════════

IFACE="${1:-wlan1mon}"
SAMPLES="${2:-5}"
SAMPLE_TIME="${3:-10}"
OUTDIR="/root/loot/signal-mapper"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
MAPFILE="$OUTDIR/signal_map_${TIMESTAMP}.csv"
REPORT="$OUTDIR/signal_report_${TIMESTAMP}.txt"

mkdir -p "$OUTDIR"

echo "╔═══════════════════════════════════════╗"
echo "║  NullSec Signal Mapper — Mark VII      ║"
echo "╚═══════════════════════════════════════╝"
echo ""
echo "[*] Interface:    $IFACE"
echo "[*] Samples:      $SAMPLES points"
echo "[*] Time/Sample:  ${SAMPLE_TIME}s"
echo "[*] Total Time:   ~$((SAMPLES * (SAMPLE_TIME + 5)))s"
echo ""

# Ensure monitor mode
if ! iwconfig "$IFACE" 2>/dev/null | grep -q "Monitor"; then
    BASE_IFACE=$(echo "$IFACE" | sed 's/mon$//')
    echo "[*] Enabling monitor mode on $BASE_IFACE..."
    airmon-ng start "$BASE_IFACE" 2>/dev/null
fi

# CSV header
echo "sample_point,timestamp,bssid,essid,channel,power_dbm,privacy" > "$MAPFILE"

# Collection loop
for POINT in $(seq 1 "$SAMPLES"); do
    echo ""
    echo "════════════════════════════════════════"
    echo "  📍 SAMPLE POINT $POINT of $SAMPLES"
    echo "  Move to the next location now."
    echo "  Scanning will begin in 3 seconds..."
    echo "════════════════════════════════════════"
    sleep 3

    echo "[*] Capturing signal data (${SAMPLE_TIME}s)..."
    CSVOUT="/tmp/sigmap_${POINT}_$$"
    timeout "$SAMPLE_TIME" airodump-ng "$IFACE" -w "$CSVOUT" --output-format csv 2>/dev/null &
    sleep $((SAMPLE_TIME + 2))
    killall airodump-ng 2>/dev/null

    # Parse and append to map file
    CSV_FILE="${CSVOUT}-01.csv"
    if [ -f "$CSV_FILE" ]; then
        AP_COUNT=$(grep -cE "^([0-9A-Fa-f]{2}:){5}" "$CSV_FILE" || echo 0)
        grep -E "^([0-9A-Fa-f]{2}:){5}" "$CSV_FILE" | \
            awk -F',' -v pt="$POINT" -v ts="$(date +%H:%M:%S)" '{
                gsub(/^ +| +$/,"",$1); gsub(/^ +| +$/,"",$14);
                gsub(/^ +| +$/,"",$4); gsub(/^ +| +$/,"",$9);
                gsub(/^ +| +$/,"",$6);
                printf "%s,%s,%s,%s,%s,%s,%s\n", pt, ts, $1, $14, $4, $9, $6
            }' >> "$MAPFILE"
        echo "[✓] Point $POINT: $AP_COUNT APs captured"
    else
        echo "[!] Point $POINT: No data captured"
    fi

    rm -f "${CSVOUT}"* 2>/dev/null
done

echo ""
echo "[*] All sample points collected. Generating report..."

# Generate report
UNIQUE_APS=$(tail -n +2 "$MAPFILE" | awk -F',' '{print $3}' | sort -u | wc -l)
FULL_COVERAGE=$(tail -n +2 "$MAPFILE" | awk -F',' '{print $1","$3}' | sort -u | \
    awk -F',' '{count[$2]++} END {for(k in count) if(count[k]>='"$SAMPLES"') c++; print c+0}')

cat > "$REPORT" << EOF
╔══════════════════════════════════════════════════════════════╗
║           NullSec WiFi Signal Map Report                     ║
║           Generated: $(date)           ║
╚══════════════════════════════════════════════════════════════╝

  Sample Points:       $SAMPLES
  Duration/Point:      ${SAMPLE_TIME}s
  Unique APs Found:    $UNIQUE_APS
  Full Coverage APs:   $FULL_COVERAGE  (visible at all points)
  Partial Coverage:    $((UNIQUE_APS - FULL_COVERAGE))

── Signal Strength by AP ──────────────────────────────────────

EOF

# Per-AP signal analysis
tail -n +2 "$MAPFILE" | awk -F',' '{
    key=$3;
    name[$3]=$4;
    sum[key]+=$6;
    count[key]++;
    if(!max[key] || $6>max[key]) max[key]=$6;
    if(!min[key] || $6<min[key]) min[key]=$6;
} END {
    for(k in sum) {
        avg=sum[k]/count[k];
        printf "  %-18s  %-20s  AVG: %6.0f dBm  MIN: %d  MAX: %d  (%d pts)\n",
            k, name[k], avg, min[k], max[k], count[k]
    }
}' | sort -t: -k1 >> "$REPORT"

# Per-point summary
echo "" >> "$REPORT"
echo "── Signal by Sample Point ─────────────────────────────" >> "$REPORT"
echo "" >> "$REPORT"

for POINT in $(seq 1 "$SAMPLES"); do
    PT_APS=$(grep "^${POINT}," "$MAPFILE" | wc -l)
    AVG_SIG=$(grep "^${POINT}," "$MAPFILE" | awk -F',' '{sum+=$6; n++} END{if(n>0) printf "%.0f", sum/n; else print "N/A"}')
    echo "  Point $POINT:  $PT_APS APs visible  |  Avg Signal: $AVG_SIG dBm" >> "$REPORT"
done

echo "" >> "$REPORT"
echo "── Coverage Analysis ────────────────────────────────────" >> "$REPORT"
echo "" >> "$REPORT"

if [ "$FULL_COVERAGE" -lt "$UNIQUE_APS" ]; then
    PARTIAL=$((UNIQUE_APS - FULL_COVERAGE))
    echo "  ⚠️  $PARTIAL AP(s) have partial coverage (not visible at all points)" >> "$REPORT"
    echo "     This indicates potential dead zones in the environment" >> "$REPORT"
else
    echo "  ✅ All APs visible at every sample point — good coverage" >> "$REPORT"
fi

echo "" >> "$REPORT"
echo "  Raw CSV data: $MAPFILE" >> "$REPORT"

# Print summary
echo ""
echo "═══════════════════════════════════════"
echo "  Signal Mapping Summary"
echo "═══════════════════════════════════════"
echo "  Sample Points:    $SAMPLES"
echo "  Unique APs:       $UNIQUE_APS"
echo "  Full Coverage:    $FULL_COVERAGE"
echo "  Partial Coverage: $((UNIQUE_APS - FULL_COVERAGE))"
echo "═══════════════════════════════════════"
echo ""
echo "[✓] Report: $REPORT"
echo "[✓] CSV:    $MAPFILE"

exit 0
