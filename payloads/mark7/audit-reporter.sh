#!/bin/bash
# Title: Audit Reporter
# Description: Comprehensive WiFi security audit — scans environment, analyzes security posture, and generates a professional assessment report
# Category: Reporting
# Author: bad-antics
# Version: 1.0
# Target: WiFi Pineapple Mark VII

# ═══════════════════════════════════════════════
#  Audit Reporter — Security Assessment Report
#  NullSec Pineapple Ops Center — Mark VII
# ═══════════════════════════════════════════════

IFACE="${1:-wlan1mon}"
SCAN_TIME="${2:-30}"
ORG="${3:-Target_Organization}"
OUTDIR="/root/loot/audit-reporter"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
REPORT="$OUTDIR/audit_${ORG}_${TIMESTAMP}.txt"
CSVOUT="/tmp/audit_scan_$$"

mkdir -p "$OUTDIR"

echo "╔═══════════════════════════════════════╗"
echo "║  NullSec Audit Reporter — Mark VII     ║"
echo "╚═══════════════════════════════════════╝"
echo ""
echo "[*] Organization: $ORG"
echo "[*] Interface:    $IFACE"
echo "[*] Scan Time:    ${SCAN_TIME}s"
echo ""

# Ensure monitor mode
if ! iwconfig "$IFACE" 2>/dev/null | grep -q "Monitor"; then
    BASE_IFACE=$(echo "$IFACE" | sed 's/mon$//')
    echo "[*] Enabling monitor mode on $BASE_IFACE..."
    airmon-ng start "$BASE_IFACE" 2>/dev/null
fi

# Run comprehensive scan
echo "[*] Running security assessment scan..."
timeout "$SCAN_TIME" airodump-ng "$IFACE" -w "$CSVOUT" --output-format csv 2>/dev/null &
sleep $((SCAN_TIME + 2))
killall airodump-ng 2>/dev/null

CSV_FILE="${CSVOUT}-01.csv"
if [ ! -f "$CSV_FILE" ]; then
    echo "[!] No scan data captured."
    exit 1
fi

echo "[*] Analyzing security posture..."

# Parse results
TOTAL=$(grep -cE "^([0-9A-Fa-f]{2}:){5}" "$CSV_FILE" || echo 0)
WPA3=$(grep -ci "WPA3" "$CSV_FILE" || echo 0)
WPA2=$(grep -i "WPA2" "$CSV_FILE" 2>/dev/null | grep -cvi "WPA3" || echo 0)
WEP=$(grep -ci "WEP" "$CSV_FILE" || echo 0)
OPEN=$(grep -E "^([0-9A-Fa-f]{2}:){5}" "$CSV_FILE" | grep -ci "OPN" || echo 0)
CLIENTS=$(awk '/^Station/{found=1} found && /^([0-9A-Fa-f]{2}:){5}/{c++} END{print c+0}' "$CSV_FILE")

# Risk calculation
CRITICAL=$((WEP + OPEN))
if [ "$TOTAL" -gt 0 ]; then
    RISK_PCT=$(( (CRITICAL * 100) / TOTAL ))
else
    RISK_PCT=0
fi

if [ "$RISK_PCT" -lt 10 ]; then RISK_LEVEL="LOW ✅"
elif [ "$RISK_PCT" -lt 30 ]; then RISK_LEVEL="MEDIUM ⚠️"
elif [ "$RISK_PCT" -lt 60 ]; then RISK_LEVEL="HIGH 🔶"
else RISK_LEVEL="CRITICAL ⛔"
fi

# Generate full report
cat > "$REPORT" << EOF
╔══════════════════════════════════════════════════════════════╗
║                                                              ║
║          N U L L S E C   S E C U R I T Y                    ║
║          WiFi Security Assessment Report                     ║
║                                                              ║
╚══════════════════════════════════════════════════════════════╝

  Organization:    $ORG
  Assessment Date: $(date '+%B %d, %Y %H:%M %Z')
  Assessor:        NullSec Automated Scanner
  Tool:            NullSec Pineapple Ops Center
  Device:          WiFi Pineapple Mark VII
  Scan Duration:   ${SCAN_TIME}s
  Interface:       $IFACE


══════════════════════════════════════════════════════════════
  1. EXECUTIVE SUMMARY
══════════════════════════════════════════════════════════════

  A wireless security assessment was conducted to evaluate
  the security posture of the target WiFi environment.

  During the assessment, $TOTAL wireless networks and
  $CLIENTS client devices were discovered.

  ┌─────────────────────────────────────────┐
  │  Overall Risk Level:  $RISK_LEVEL
  │  Risk Score:          ${RISK_PCT}%
  │  Critical Findings:   $CRITICAL
  └─────────────────────────────────────────┘


══════════════════════════════════════════════════════════════
  2. SECURITY PROTOCOL DISTRIBUTION
══════════════════════════════════════════════════════════════

  Total Networks:     $TOTAL
  ├── WPA3 (SAE):     $WPA3   — Strongest available
  ├── WPA2 (PSK):     $WPA2   — Industry standard
  ├── WEP:            $WEP   — Broken / exploitable
  └── Open:           $OPEN   — No encryption

  Client Devices:     $CLIENTS

EOF

# Security distribution bar chart
if [ "$TOTAL" -gt 0 ]; then
    echo "  Protocol Distribution:" >> "$REPORT"
    for PROTO in "WPA3:$WPA3:#" "WPA2:$WPA2:=" "WEP:$WEP:!" "OPEN:$OPEN:X"; do
        NAME=$(echo "$PROTO" | cut -d: -f1)
        COUNT=$(echo "$PROTO" | cut -d: -f2)
        CHAR=$(echo "$PROTO" | cut -d: -f3)
        PCT=$(( (COUNT * 100) / TOTAL ))
        BARS=$(( PCT / 2 ))
        BAR=$(printf "%${BARS}s" | tr ' ' "$CHAR")
        printf "  %-6s [%-50s] %3d%% (%d)\n" "$NAME" "$BAR" "$PCT" "$COUNT" >> "$REPORT"
    done
fi

cat >> "$REPORT" << EOF


══════════════════════════════════════════════════════════════
  3. DETAILED FINDINGS
══════════════════════════════════════════════════════════════

EOF

FINDING_NUM=0

if [ "$OPEN" -gt 0 ]; then
    FINDING_NUM=$((FINDING_NUM + 1))
    cat >> "$REPORT" << EOF
  Finding $FINDING_NUM: Open Networks Detected
  ──────────────────────────────────────────
  Severity:       CRITICAL
  Count:          $OPEN network(s)
  
  Description:
  Networks operating without any form of encryption were
  detected. All traffic on these networks can be intercepted
  and read by any nearby attacker using freely available tools.
  
  Impact:
  Complete loss of confidentiality for all data transmitted
  over these networks, including credentials, emails, and
  sensitive documents.
  
  Recommendation:
  Immediately enable WPA3-SAE or WPA2-PSK encryption on all
  wireless networks. Open guest networks should use a captive
  portal with WPA2/WPA3 encryption.

EOF
fi

if [ "$WEP" -gt 0 ]; then
    FINDING_NUM=$((FINDING_NUM + 1))
    cat >> "$REPORT" << EOF
  Finding $FINDING_NUM: WEP Encryption In Use
  ──────────────────────────────────────────
  Severity:       HIGH
  Count:          $WEP network(s)
  
  Description:
  Networks using WEP (Wired Equivalent Privacy) encryption
  were detected. WEP has been broken since 2001 and can be
  cracked in minutes using tools like aircrack-ng.
  
  Impact:
  Attackers can decrypt all WEP-protected traffic and gain
  unauthorized network access with minimal effort.
  
  Recommendation:
  Upgrade all WEP networks to WPA3-SAE or WPA2-PSK
  immediately. WEP should never be used.

EOF
fi

if [ "$WPA3" -eq 0 ] && [ "$TOTAL" -gt 0 ]; then
    FINDING_NUM=$((FINDING_NUM + 1))
    cat >> "$REPORT" << EOF
  Finding $FINDING_NUM: No WPA3 Adoption
  ──────────────────────────────────────────
  Severity:       MEDIUM
  
  Description:
  No networks using WPA3 (Simultaneous Authentication of
  Equals) were detected. WPA3 provides significant security
  improvements over WPA2 including protection against offline
  dictionary attacks and forward secrecy.
  
  Recommendation:
  Develop a migration plan to upgrade infrastructure to
  support WPA3-SAE. Begin with new deployments and high-
  security environments.

EOF
fi

if [ "$FINDING_NUM" -eq 0 ]; then
    echo "  No critical findings. WiFi security posture is acceptable." >> "$REPORT"
    echo "" >> "$REPORT"
fi

# Network inventory
cat >> "$REPORT" << EOF

══════════════════════════════════════════════════════════════
  4. NETWORK INVENTORY
══════════════════════════════════════════════════════════════

EOF

printf "  %-18s  %-4s  %-7s  %-14s  %s\n" "BSSID" "CH" "PWR" "SECURITY" "ESSID" >> "$REPORT"
echo "  ──────────────────  ────  ───────  ──────────────  ──────────────" >> "$REPORT"

grep -E "^([0-9A-Fa-f]{2}:){5}" "$CSV_FILE" | \
    sort -t',' -k9 -n -r | \
    awk -F',' '{
        gsub(/^ +| +$/,"",$1); gsub(/^ +| +$/,"",$4);
        gsub(/^ +| +$/,"",$6); gsub(/^ +| +$/,"",$9);
        gsub(/^ +| +$/,"",$14);
        printf "  %-18s  %-4s  %-7s  %-14s  %s\n", $1, $4, $9" dBm", $6, ($14=="" ? "<hidden>" : $14)
    }' >> "$REPORT"

# Footer
cat >> "$REPORT" << EOF


══════════════════════════════════════════════════════════════
  DISCLAIMER
══════════════════════════════════════════════════════════════

  This assessment was conducted for authorized security testing
  purposes only. All activities were performed within the scope
  of an approved engagement. Findings and recommendations
  should be addressed according to organizational security
  policies, risk appetite, and regulatory requirements.

  Tool:       NullSec Pineapple Ops Center v1.0
  Platform:   WiFi Pineapple Mark VII
  Framework:  NIST SP 800-153, PCI DSS 4.0 Section 11.2

  Generated by NullSec Pineapple Ops Center
  © 2024-2026 bad-antics • NullSec Security
EOF

# Print summary
echo ""
echo "═══════════════════════════════════════"
echo "  Audit Report Generated"
echo "═══════════════════════════════════════"
echo "  Organization:  $ORG"
echo "  Networks:      $TOTAL"
echo "  Clients:       $CLIENTS"
echo "  Risk Level:    $RISK_LEVEL"
echo "  Risk Score:    ${RISK_PCT}%"
echo "  Findings:      $FINDING_NUM"
echo "═══════════════════════════════════════"
echo ""
echo "[✓] Report: $REPORT"

# Cleanup
rm -f "${CSVOUT}"* 2>/dev/null

exit 0
