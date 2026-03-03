#!/bin/bash
# NullSec Pineapple Ops Center — Installer
# Sets up the ops center environment

set -e

echo ""
echo "  ╔═══════════════════════════════════════════╗"
echo "  ║  🍍 NullSec Pineapple Ops Center Install  ║"
echo "  ╚═══════════════════════════════════════════╝"
echo ""

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

# Check Python 3
if ! command -v python3 &>/dev/null; then
    echo "[!] Python 3 is required but not found."
    echo "    Install: sudo apt install python3 python3-pip"
    exit 1
fi

echo "[*] Installing Python dependencies..."
pip3 install -r requirements.txt --quiet 2>/dev/null || \
    pip install -r requirements.txt --quiet 2>/dev/null || \
    python3 -m pip install -r requirements.txt --quiet

echo "[*] Setting payload permissions..."
chmod +x payloads/mark7/*.sh 2>/dev/null || true

echo "[*] Creating data directories..."
mkdir -p loot reports

echo ""
echo "[✓] Installation complete!"
echo ""
echo "    Start the Ops Center:"
echo "    $ cd $SCRIPT_DIR"
echo "    $ python3 server.py"
echo ""
echo "    Then open: http://localhost:1337"
echo ""
