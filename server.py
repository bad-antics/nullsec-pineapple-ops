#!/usr/bin/env python3
"""
NullSec Pineapple Ops Center — Backend Server
Manages WiFi Pineapple Pager & Mark VII devices via SSH.
Provides REST API for dashboard: device management, payload deployment,
loot retrieval, live recon, and audit reporting.
"""

import json
import os
import time
import threading
import subprocess
import glob
import re
from datetime import datetime
from pathlib import Path
from flask import Flask, render_template, jsonify, request, send_file
from flask_socketio import SocketIO, emit

# ─── Config ───────────────────────────────────────────────────────────
BASE_DIR = Path(__file__).parent
CONFIG_PATH = BASE_DIR / "config.json"
PAYLOADS_DIR = BASE_DIR / "payloads"
LOOT_DIR = BASE_DIR / "loot"
REPORTS_DIR = BASE_DIR / "reports"

LOOT_DIR.mkdir(exist_ok=True)
REPORTS_DIR.mkdir(exist_ok=True)

app = Flask(__name__)
app.config["SECRET_KEY"] = os.urandom(24).hex()
socketio = SocketIO(app, cors_allowed_origins="*", async_mode="threading")

# ─── State ────────────────────────────────────────────────────────────
devices = {}          # id -> device info dict
active_scans = {}     # device_id -> scan thread
scan_results = {}     # device_id -> list of AP dicts
operation_log = []    # list of log entries


def load_config():
    """Load device presets from config.json."""
    if CONFIG_PATH.exists():
        with open(CONFIG_PATH) as f:
            return json.load(f)
    return {"devices": [], "settings": {}}


def save_config(cfg):
    """Persist config to disk."""
    with open(CONFIG_PATH, "w") as f:
        json.dump(cfg, f, indent=2)


def log_op(msg, level="info", device_id=None):
    """Add entry to operation log and broadcast via WebSocket."""
    entry = {
        "time": datetime.now().strftime("%H:%M:%S"),
        "timestamp": time.time(),
        "msg": msg,
        "level": level,
        "device": device_id,
    }
    operation_log.append(entry)
    if len(operation_log) > 500:
        operation_log.pop(0)
    socketio.emit("log", entry)


def ssh_cmd(device, cmd, timeout=30):
    """Execute command on device via SSH. Returns (stdout, stderr, returncode)."""
    host = device["host"]
    port = device.get("port", 22)
    user = device.get("user", "root")
    key = device.get("key_file", "")

    ssh_args = [
        "ssh", "-o", "StrictHostKeyChecking=no",
        "-o", "ConnectTimeout=5",
        "-o", "UserKnownHostsFile=/dev/null",
        "-o", "LogLevel=ERROR",
        "-p", str(port),
    ]
    if key:
        ssh_args += ["-i", key]
    ssh_args += [f"{user}@{host}", cmd]

    try:
        proc = subprocess.run(
            ssh_args, capture_output=True, text=True, timeout=timeout
        )
        return proc.stdout.strip(), proc.stderr.strip(), proc.returncode
    except subprocess.TimeoutExpired:
        return "", "Timeout", 1
    except Exception as e:
        return "", str(e), 1


def scp_to(device, local_path, remote_path):
    """SCP file to device."""
    host = device["host"]
    port = device.get("port", 22)
    user = device.get("user", "root")
    key = device.get("key_file", "")

    scp_args = [
        "scp", "-o", "StrictHostKeyChecking=no",
        "-o", "UserKnownHostsFile=/dev/null",
        "-o", "LogLevel=ERROR",
        "-P", str(port),
    ]
    if key:
        scp_args += ["-i", key]
    scp_args += [local_path, f"{user}@{host}:{remote_path}"]

    try:
        proc = subprocess.run(scp_args, capture_output=True, text=True, timeout=30)
        return proc.returncode == 0
    except Exception:
        return False


def scp_from(device, remote_path, local_path):
    """SCP file from device."""
    host = device["host"]
    port = device.get("port", 22)
    user = device.get("user", "root")
    key = device.get("key_file", "")

    scp_args = [
        "scp", "-r",
        "-o", "StrictHostKeyChecking=no",
        "-o", "UserKnownHostsFile=/dev/null",
        "-o", "LogLevel=ERROR",
        "-P", str(port),
    ]
    if key:
        scp_args += ["-i", key]
    scp_args += [f"{user}@{host}:{remote_path}", local_path]

    try:
        proc = subprocess.run(scp_args, capture_output=True, text=True, timeout=60)
        return proc.returncode == 0
    except Exception:
        return False


# ─── Routes: Pages ────────────────────────────────────────────────────

@app.route("/")
def dashboard():
    return render_template("dashboard.html")


# ─── Routes: Devices ──────────────────────────────────────────────────

@app.route("/api/devices", methods=["GET"])
def list_devices():
    return jsonify(list(devices.values()))


@app.route("/api/devices", methods=["POST"])
def add_device():
    data = request.json
    dev_id = data.get("id", f"dev-{int(time.time())}")
    dev = {
        "id": dev_id,
        "name": data.get("name", "Pineapple"),
        "type": data.get("type", "pager"),       # pager | mark7
        "host": data.get("host", "172.16.52.1"),
        "port": data.get("port", 22),
        "user": data.get("user", "root"),
        "key_file": data.get("key_file", ""),
        "status": "disconnected",
        "info": {},
    }
    devices[dev_id] = dev

    # persist
    cfg = load_config()
    cfg["devices"] = list(devices.values())
    save_config(cfg)

    log_op(f"Device added: {dev['name']} ({dev['host']})", device_id=dev_id)
    return jsonify(dev), 201


@app.route("/api/devices/<dev_id>/connect", methods=["POST"])
def connect_device(dev_id):
    dev = devices.get(dev_id)
    if not dev:
        return jsonify({"error": "Device not found"}), 404

    log_op(f"Connecting to {dev['name']}...", device_id=dev_id)
    out, err, rc = ssh_cmd(dev, "cat /etc/device 2>/dev/null || uname -a")

    if rc == 0:
        dev["status"] = "connected"
        dev["info"]["system"] = out

        # get firmware / version
        ver, _, _ = ssh_cmd(dev, "cat /etc/pineapple/version 2>/dev/null || cat /proc/version 2>/dev/null | head -1")
        dev["info"]["version"] = ver or "unknown"

        # get uptime
        up, _, _ = ssh_cmd(dev, "uptime -p 2>/dev/null || uptime")
        dev["info"]["uptime"] = up or "unknown"

        # get storage
        stor, _, _ = ssh_cmd(dev, "df -h /mmc 2>/dev/null || df -h / | tail -1")
        dev["info"]["storage"] = stor or "unknown"

        # get interfaces
        ifaces, _, _ = ssh_cmd(dev, "iwconfig 2>/dev/null | grep -E '^[a-z]' | awk '{print $1}'")
        dev["info"]["interfaces"] = ifaces.split("\n") if ifaces else []

        log_op(f"Connected to {dev['name']} ✓", "success", dev_id)
        return jsonify(dev)
    else:
        dev["status"] = "error"
        log_op(f"Failed to connect to {dev['name']}: {err}", "error", dev_id)
        return jsonify({"error": err}), 500


@app.route("/api/devices/<dev_id>/disconnect", methods=["POST"])
def disconnect_device(dev_id):
    dev = devices.get(dev_id)
    if not dev:
        return jsonify({"error": "Device not found"}), 404
    dev["status"] = "disconnected"
    dev["info"] = {}
    if dev_id in active_scans:
        active_scans[dev_id]["stop"] = True
    log_op(f"Disconnected {dev['name']}", device_id=dev_id)
    return jsonify(dev)


@app.route("/api/devices/<dev_id>", methods=["DELETE"])
def remove_device(dev_id):
    if dev_id in devices:
        name = devices[dev_id]["name"]
        del devices[dev_id]
        cfg = load_config()
        cfg["devices"] = list(devices.values())
        save_config(cfg)
        log_op(f"Removed device: {name}")
    return jsonify({"ok": True})


@app.route("/api/devices/<dev_id>/exec", methods=["POST"])
def exec_on_device(dev_id):
    """Execute arbitrary command on device (terminal feature)."""
    dev = devices.get(dev_id)
    if not dev or dev["status"] != "connected":
        return jsonify({"error": "Device not connected"}), 400
    cmd = request.json.get("command", "")
    if not cmd:
        return jsonify({"error": "No command"}), 400
    out, err, rc = ssh_cmd(dev, cmd, timeout=60)
    log_op(f"[{dev['name']}] $ {cmd}", device_id=dev_id)
    return jsonify({"stdout": out, "stderr": err, "rc": rc})


# ─── Routes: Payloads ─────────────────────────────────────────────────

@app.route("/api/payloads", methods=["GET"])
def list_payloads():
    """List all available payloads organized by platform and category."""
    result = {"pager": {}, "mark7": {}}

    # Pager payloads (DuckyScript .txt)
    pager_dir = PAYLOADS_DIR / "pager"
    if pager_dir.exists():
        for payload_dir in sorted(pager_dir.iterdir()):
            if payload_dir.is_dir():
                payload_file = payload_dir / "payload.txt"
                if payload_file.exists():
                    content = payload_file.read_text()
                    # extract metadata from comments
                    meta = extract_payload_meta(content, "ducky")
                    meta["name"] = payload_dir.name
                    meta["path"] = str(payload_file)
                    meta["platform"] = "pager"
                    cat = meta.get("category", "uncategorized")
                    result["pager"].setdefault(cat, []).append(meta)

    # Mark VII payloads (bash .sh)
    mark7_dir = PAYLOADS_DIR / "mark7"
    if mark7_dir.exists():
        for sh_file in sorted(mark7_dir.glob("*.sh")):
            content = sh_file.read_text()
            meta = extract_payload_meta(content, "bash")
            meta["name"] = sh_file.stem
            meta["path"] = str(sh_file)
            meta["platform"] = "mark7"
            cat = meta.get("category", "uncategorized")
            result["mark7"].setdefault(cat, []).append(meta)

    return jsonify(result)


def extract_payload_meta(content, fmt):
    """Extract title, description, category, author from payload header comments."""
    meta = {}
    if fmt == "ducky":
        comment_char = "REM"
    else:
        comment_char = "#"

    for line in content.split("\n")[:30]:
        line = line.strip()
        if fmt == "ducky" and line.startswith("REM"):
            line = line[3:].strip()
        elif fmt == "bash" and line.startswith("#"):
            line = line[1:].strip()
        else:
            continue

        for key in ("Title:", "Description:", "Category:", "Author:", "Version:", "Target:"):
            if line.startswith(key):
                meta[key[:-1].lower()] = line[len(key):].strip()

    return meta


@app.route("/api/payloads/<path:payload_path>", methods=["GET"])
def get_payload(payload_path):
    """Read payload file contents."""
    full_path = PAYLOADS_DIR / payload_path
    if not full_path.exists():
        return jsonify({"error": "Not found"}), 404
    return jsonify({"content": full_path.read_text(), "path": str(full_path)})


@app.route("/api/deploy", methods=["POST"])
def deploy_payload():
    """Deploy a payload to a connected device."""
    data = request.json
    dev_id = data.get("device_id")
    payload_path = data.get("payload_path")

    dev = devices.get(dev_id)
    if not dev or dev["status"] != "connected":
        return jsonify({"error": "Device not connected"}), 400

    full_path = PAYLOADS_DIR / payload_path
    if not full_path.exists():
        return jsonify({"error": "Payload not found"}), 404

    payload_name = full_path.stem
    log_op(f"Deploying {payload_name} to {dev['name']}...", device_id=dev_id)

    if dev["type"] == "pager":
        # Pager: deploy to /mmc/payloads/
        remote_dir = f"/mmc/payloads/{payload_name}"
        ssh_cmd(dev, f"mkdir -p {remote_dir}")
        ok = scp_to(dev, str(full_path), f"{remote_dir}/payload.txt")
    else:
        # Mark VII: deploy to /root/payloads/
        remote_dir = "/root/payloads"
        ssh_cmd(dev, f"mkdir -p {remote_dir}")
        ok = scp_to(dev, str(full_path), f"{remote_dir}/{full_path.name}")
        if ok:
            ssh_cmd(dev, f"chmod +x {remote_dir}/{full_path.name}")

    if ok:
        log_op(f"Deployed {payload_name} ✓", "success", dev_id)
        return jsonify({"ok": True, "msg": f"Deployed to {remote_dir}"})
    else:
        log_op(f"Failed to deploy {payload_name}", "error", dev_id)
        return jsonify({"error": "SCP transfer failed"}), 500


@app.route("/api/deploy/run", methods=["POST"])
def run_payload():
    """Deploy and immediately execute a payload on device."""
    data = request.json
    dev_id = data.get("device_id")
    payload_path = data.get("payload_path")

    dev = devices.get(dev_id)
    if not dev or dev["status"] != "connected":
        return jsonify({"error": "Device not connected"}), 400

    full_path = PAYLOADS_DIR / payload_path
    if not full_path.exists():
        return jsonify({"error": "Payload not found"}), 404

    # Only Mark VII scripts can be run directly
    if dev["type"] != "mark7" and full_path.suffix != ".sh":
        return jsonify({"error": "Direct execution only supported for Mark VII .sh payloads"}), 400

    payload_name = full_path.stem
    remote_path = f"/tmp/{full_path.name}"

    ok = scp_to(dev, str(full_path), remote_path)
    if not ok:
        return jsonify({"error": "Transfer failed"}), 500

    ssh_cmd(dev, f"chmod +x {remote_path}")
    log_op(f"Executing {payload_name} on {dev['name']}...", "warn", dev_id)

    # Run in background thread for non-blocking
    def run_bg():
        out, err, rc = ssh_cmd(dev, f"nohup {remote_path} &", timeout=120)
        if rc == 0:
            log_op(f"Payload {payload_name} started ✓", "success", dev_id)
        else:
            log_op(f"Payload {payload_name} error: {err}", "error", dev_id)
        socketio.emit("payload_status", {
            "device": dev_id, "payload": payload_name,
            "status": "running" if rc == 0 else "error",
            "output": out, "error": err,
        })

    threading.Thread(target=run_bg, daemon=True).start()
    return jsonify({"ok": True, "msg": "Payload execution started"})


# ─── Routes: Recon / Scanning ─────────────────────────────────────────

@app.route("/api/scan/start", methods=["POST"])
def start_scan():
    """Start a WiFi recon scan on a connected device."""
    data = request.json
    dev_id = data.get("device_id")
    iface = data.get("interface", "wlan1mon")
    duration = data.get("duration", 30)

    dev = devices.get(dev_id)
    if not dev or dev["status"] != "connected":
        return jsonify({"error": "Device not connected"}), 400

    if dev_id in active_scans and not active_scans[dev_id].get("stop"):
        return jsonify({"error": "Scan already running"}), 400

    scan_results[dev_id] = []
    control = {"stop": False}
    active_scans[dev_id] = control

    def scan_thread():
        log_op(f"Scan started on {dev['name']} ({iface})", "info", dev_id)

        # put interface in monitor mode
        ssh_cmd(dev, f"airmon-ng start {iface.replace('mon', '')} 2>/dev/null")

        # run airodump-ng with CSV output
        csv_path = f"/tmp/nullsec-scan-{int(time.time())}"
        ssh_cmd(dev, f"timeout {duration} airodump-ng {iface} -w {csv_path} --output-format csv 2>/dev/null &")

        elapsed = 0
        while elapsed < duration and not control["stop"]:
            time.sleep(5)
            elapsed += 5

            # read CSV results
            out, _, _ = ssh_cmd(dev, f"cat {csv_path}-01.csv 2>/dev/null")
            if out:
                aps = parse_airodump_csv(out)
                scan_results[dev_id] = aps
                socketio.emit("scan_update", {
                    "device": dev_id,
                    "aps": aps,
                    "elapsed": elapsed,
                    "total": duration,
                })

        # cleanup
        ssh_cmd(dev, f"killall airodump-ng 2>/dev/null; rm -f {csv_path}* 2>/dev/null")
        log_op(f"Scan complete on {dev['name']}: {len(scan_results.get(dev_id, []))} APs found", "success", dev_id)
        socketio.emit("scan_complete", {"device": dev_id, "aps": scan_results.get(dev_id, [])})
        active_scans.pop(dev_id, None)

    t = threading.Thread(target=scan_thread, daemon=True)
    t.start()

    return jsonify({"ok": True, "msg": f"Scan started ({duration}s)"})


@app.route("/api/scan/stop", methods=["POST"])
def stop_scan():
    dev_id = request.json.get("device_id")
    if dev_id in active_scans:
        active_scans[dev_id]["stop"] = True
    return jsonify({"ok": True})


@app.route("/api/scan/results/<dev_id>", methods=["GET"])
def get_scan_results(dev_id):
    return jsonify(scan_results.get(dev_id, []))


def parse_airodump_csv(csv_text):
    """Parse airodump-ng CSV output into structured AP list."""
    aps = []
    lines = csv_text.strip().split("\n")
    in_ap_section = False

    for line in lines:
        line = line.strip()
        if line.startswith("BSSID"):
            in_ap_section = True
            continue
        if line.startswith("Station MAC"):
            break
        if not in_ap_section or not line:
            continue

        parts = [p.strip() for p in line.split(",")]
        if len(parts) >= 14:
            try:
                ap = {
                    "bssid": parts[0],
                    "first_seen": parts[1],
                    "last_seen": parts[2],
                    "channel": int(parts[3]) if parts[3].strip().isdigit() else 0,
                    "speed": parts[4],
                    "privacy": parts[5],
                    "cipher": parts[6],
                    "auth": parts[7],
                    "power": int(parts[8]) if parts[8].strip().lstrip("-").isdigit() else -100,
                    "beacons": int(parts[9]) if parts[9].strip().isdigit() else 0,
                    "iv": int(parts[10]) if parts[10].strip().isdigit() else 0,
                    "essid": parts[13].strip(),
                }
                aps.append(ap)
            except (ValueError, IndexError):
                continue

    return aps


# ─── Routes: Loot ─────────────────────────────────────────────────────

@app.route("/api/loot", methods=["GET"])
def list_loot():
    """List all local loot files."""
    loot = []
    for f in sorted(LOOT_DIR.rglob("*")):
        if f.is_file():
            loot.append({
                "path": str(f.relative_to(LOOT_DIR)),
                "size": f.stat().st_size,
                "modified": datetime.fromtimestamp(f.stat().st_mtime).isoformat(),
                "name": f.name,
            })
    return jsonify(loot)


@app.route("/api/loot/pull", methods=["POST"])
def pull_loot():
    """Pull loot from a connected device."""
    data = request.json
    dev_id = data.get("device_id")

    dev = devices.get(dev_id)
    if not dev or dev["status"] != "connected":
        return jsonify({"error": "Device not connected"}), 400

    log_op(f"Pulling loot from {dev['name']}...", device_id=dev_id)

    local_dir = LOOT_DIR / dev["name"].replace(" ", "_")
    local_dir.mkdir(parents=True, exist_ok=True)

    # Pull from standard loot locations
    loot_paths = ["/mmc/nullsec/", "/mmc/loot/", "/root/loot/", "/tmp/loot/"]
    pulled = 0

    for rpath in loot_paths:
        # check if path exists on device
        out, _, rc = ssh_cmd(dev, f"ls {rpath} 2>/dev/null")
        if rc == 0 and out:
            timestamp = datetime.now().strftime("%Y%m%d_%H%M%S")
            dest = str(local_dir / f"{rpath.strip('/').replace('/', '_')}_{timestamp}")
            os.makedirs(dest, exist_ok=True)
            if scp_from(dev, rpath, dest):
                pulled += 1
                log_op(f"Pulled {rpath} ✓", "success", dev_id)

    if pulled:
        log_op(f"Loot pull complete: {pulled} locations synced", "success", dev_id)
    else:
        log_op("No loot found on device", "warn", dev_id)

    return jsonify({"ok": True, "pulled": pulled})


@app.route("/api/loot/file/<path:filepath>")
def read_loot_file(filepath):
    full = LOOT_DIR / filepath
    if not full.exists():
        return jsonify({"error": "Not found"}), 404
    try:
        content = full.read_text(errors="replace")
        return jsonify({"content": content, "path": filepath})
    except Exception:
        return send_file(str(full))


# ─── Routes: Reports ──────────────────────────────────────────────────

@app.route("/api/reports/generate", methods=["POST"])
def generate_report():
    """Generate an HTML audit report from scan results and loot."""
    data = request.json
    dev_id = data.get("device_id", "")
    title = data.get("title", "WiFi Security Audit Report")
    aps = scan_results.get(dev_id, [])

    timestamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    filename = f"audit_{timestamp}.html"
    filepath = REPORTS_DIR / filename

    # Analyze security posture
    total = len(aps)
    wpa3 = sum(1 for a in aps if "WPA3" in a.get("privacy", ""))
    wpa2 = sum(1 for a in aps if "WPA2" in a.get("privacy", "") and "WPA3" not in a.get("privacy", ""))
    wep = sum(1 for a in aps if "WEP" in a.get("privacy", ""))
    open_nets = sum(1 for a in aps if a.get("privacy", "").strip() in ("", "OPN"))
    wps_enabled = sum(1 for a in aps if "WPS" in a.get("auth", ""))

    # Risk score
    if total > 0:
        risk_pct = ((wep * 3 + open_nets * 3 + wps_enabled * 2) / (total * 3)) * 100
    else:
        risk_pct = 0

    risk_level = "LOW" if risk_pct < 20 else "MEDIUM" if risk_pct < 50 else "HIGH" if risk_pct < 80 else "CRITICAL"

    report_html = f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<title>{title} — NullSec</title>
<style>
  * {{ margin: 0; padding: 0; box-sizing: border-box; }}
  body {{ font-family: 'Segoe UI', sans-serif; background: #0d1117; color: #e6edf3; padding: 40px; }}
  .header {{ text-align: center; margin-bottom: 40px; border-bottom: 2px solid #58a6ff; padding-bottom: 20px; }}
  .header h1 {{ color: #58a6ff; font-size: 2rem; }}
  .header p {{ color: #8b949e; margin-top: 8px; }}
  .meta {{ display: flex; justify-content: center; gap: 30px; margin-top: 16px; color: #8b949e; font-size: 0.9rem; }}
  .section {{ margin-bottom: 30px; }}
  .section h2 {{ color: #58a6ff; border-bottom: 1px solid #21262d; padding-bottom: 8px; margin-bottom: 16px; }}
  .stats {{ display: grid; grid-template-columns: repeat(auto-fit, minmax(160px, 1fr)); gap: 16px; margin-bottom: 30px; }}
  .stat {{ background: #161b22; border: 1px solid #30363d; border-radius: 10px; padding: 20px; text-align: center; }}
  .stat .value {{ font-size: 2rem; font-weight: 700; }}
  .stat .label {{ color: #8b949e; font-size: 0.85rem; margin-top: 4px; }}
  .stat.green .value {{ color: #3fb950; }}
  .stat.yellow .value {{ color: #d29922; }}
  .stat.red .value {{ color: #f85149; }}
  .stat.blue .value {{ color: #58a6ff; }}
  .risk {{ text-align: center; padding: 30px; background: #161b22; border-radius: 12px; border: 2px solid; margin-bottom: 30px; }}
  .risk.LOW {{ border-color: #3fb950; }}
  .risk.MEDIUM {{ border-color: #d29922; }}
  .risk.HIGH {{ border-color: #f85149; }}
  .risk.CRITICAL {{ border-color: #f85149; background: rgba(248,81,73,0.1); }}
  .risk h3 {{ font-size: 1.5rem; }}
  table {{ width: 100%; border-collapse: collapse; margin-top: 16px; }}
  th, td {{ padding: 10px 14px; text-align: left; border-bottom: 1px solid #21262d; }}
  th {{ background: #161b22; color: #58a6ff; font-weight: 600; }}
  tr:hover {{ background: rgba(88,166,255,0.05); }}
  .tag {{ display: inline-block; padding: 2px 8px; border-radius: 4px; font-size: 0.8rem; font-weight: 600; }}
  .tag.wpa3 {{ background: rgba(63,185,80,0.2); color: #3fb950; }}
  .tag.wpa2 {{ background: rgba(88,166,255,0.2); color: #58a6ff; }}
  .tag.wep {{ background: rgba(248,81,73,0.2); color: #f85149; }}
  .tag.open {{ background: rgba(248,81,73,0.3); color: #f85149; }}
  .footer {{ text-align: center; margin-top: 40px; padding-top: 20px; border-top: 1px solid #21262d; color: #8b949e; font-size: 0.85rem; }}
</style>
</head>
<body>
  <div class="header">
    <h1>🛡️ {title}</h1>
    <p>NullSec Pineapple Ops Center — Automated Security Assessment</p>
    <div class="meta">
      <span>📅 {datetime.now().strftime("%B %d, %Y %H:%M")}</span>
      <span>📡 {total} Networks Analyzed</span>
      <span>🍍 Device: {devices.get(dev_id, {}).get('name', 'N/A')}</span>
    </div>
  </div>

  <div class="risk {risk_level}">
    <h3>Overall Risk: {risk_level}</h3>
    <p style="color:#8b949e; margin-top:8px;">Risk Score: {risk_pct:.0f}% — {total} networks scanned</p>
  </div>

  <div class="stats">
    <div class="stat blue"><div class="value">{total}</div><div class="label">Total Networks</div></div>
    <div class="stat green"><div class="value">{wpa3}</div><div class="label">WPA3 (Secure)</div></div>
    <div class="stat blue"><div class="value">{wpa2}</div><div class="label">WPA2</div></div>
    <div class="stat red"><div class="value">{wep}</div><div class="label">WEP (Vulnerable)</div></div>
    <div class="stat red"><div class="value">{open_nets}</div><div class="label">Open Networks</div></div>
    <div class="stat yellow"><div class="value">{wps_enabled}</div><div class="label">WPS Enabled</div></div>
  </div>

  <div class="section">
    <h2>📋 Network Inventory</h2>
    <table>
      <thead><tr><th>ESSID</th><th>BSSID</th><th>CH</th><th>Signal</th><th>Security</th><th>Cipher</th></tr></thead>
      <tbody>
"""
    for ap in sorted(aps, key=lambda x: x.get("power", -100), reverse=True):
        priv = ap.get("privacy", "OPN")
        if "WPA3" in priv:
            tag_class = "wpa3"
        elif "WPA2" in priv:
            tag_class = "wpa2"
        elif "WEP" in priv:
            tag_class = "wep"
        else:
            tag_class = "open"

        sig = ap.get("power", -100)
        sig_bar = "█" * max(1, min(5, (sig + 100) // 15))

        report_html += f"""        <tr>
          <td>{ap.get('essid', '&lt;hidden&gt;') or '&lt;hidden&gt;'}</td>
          <td><code>{ap.get('bssid', '')}</code></td>
          <td>{ap.get('channel', '')}</td>
          <td>{sig} dBm <span style="color:#3fb950">{sig_bar}</span></td>
          <td><span class="tag {tag_class}">{priv}</span></td>
          <td>{ap.get('cipher', '')}</td>
        </tr>
"""

    report_html += f"""      </tbody>
    </table>
  </div>

  <div class="section">
    <h2>⚠️ Findings & Recommendations</h2>
    <table>
      <thead><tr><th>Finding</th><th>Severity</th><th>Count</th><th>Recommendation</th></tr></thead>
      <tbody>
"""
    if open_nets > 0:
        report_html += f'        <tr><td>Open networks detected</td><td><span class="tag open">CRITICAL</span></td><td>{open_nets}</td><td>Enable WPA3-SAE or WPA2-PSK encryption immediately</td></tr>\n'
    if wep > 0:
        report_html += f'        <tr><td>WEP encryption in use</td><td><span class="tag wep">HIGH</span></td><td>{wep}</td><td>Upgrade to WPA3 or WPA2 — WEP is trivially broken</td></tr>\n'
    if wps_enabled > 0:
        report_html += f'        <tr><td>WPS enabled</td><td><span class="tag" style="background:rgba(210,153,34,0.2);color:#d29922">MEDIUM</span></td><td>{wps_enabled}</td><td>Disable WPS — vulnerable to brute-force PIN attacks</td></tr>\n'
    if wpa3 == 0 and total > 0:
        report_html += '        <tr><td>No WPA3 adoption</td><td><span class="tag" style="background:rgba(210,153,34,0.2);color:#d29922">MEDIUM</span></td><td>—</td><td>Upgrade infrastructure to support WPA3-SAE</td></tr>\n'

    report_html += f"""      </tbody>
    </table>
  </div>

  <div class="footer">
    <p>Generated by NullSec Pineapple Ops Center • For authorized security testing only</p>
    <p>© 2024-2026 bad-antics • nullsec.dev</p>
  </div>
</body>
</html>"""

    filepath.write_text(report_html)
    log_op(f"Report generated: {filename}", "success")
    return jsonify({"ok": True, "filename": filename, "path": str(filepath)})


@app.route("/api/reports", methods=["GET"])
def list_reports():
    reports = []
    for f in sorted(REPORTS_DIR.glob("*.html"), reverse=True):
        reports.append({
            "name": f.name,
            "size": f.stat().st_size,
            "created": datetime.fromtimestamp(f.stat().st_ctime).isoformat(),
        })
    return jsonify(reports)


@app.route("/api/reports/<filename>")
def view_report(filename):
    filepath = REPORTS_DIR / filename
    if filepath.exists():
        return send_file(str(filepath))
    return jsonify({"error": "Not found"}), 404


# ─── Routes: Operation Log ────────────────────────────────────────────

@app.route("/api/log", methods=["GET"])
def get_log():
    return jsonify(operation_log[-100:])


# ─── WebSocket Events ─────────────────────────────────────────────────

@socketio.on("connect")
def on_connect():
    emit("connected", {"msg": "NullSec Ops Center online"})
    emit("devices", list(devices.values()))


@socketio.on("ping_device")
def ws_ping(data):
    dev_id = data.get("device_id")
    dev = devices.get(dev_id)
    if dev and dev["status"] == "connected":
        out, _, rc = ssh_cmd(dev, "echo pong", timeout=5)
        emit("pong", {"device": dev_id, "alive": rc == 0})


# ─── Demo Mode ────────────────────────────────────────────────────────

@app.route("/api/demo/scan", methods=["POST"])
def demo_scan():
    """Generate realistic demo scan data for testing without a device."""
    import random

    vendors = ["TP-Link", "Netgear", "Linksys", "Cisco", "Ubiquiti", "Aruba", "Ruckus", "Meraki"]
    suffixes = ["Guest", "5G", "IoT", "Corp", "Secure", "Lab", "Office", "Home", ""]
    privacies = ["WPA3 SAE", "WPA2 CCMP", "WPA2 CCMP", "WPA2 CCMP", "WPA2 TKIP", "WEP", "OPN", "WPA2 CCMP"]

    aps = []
    for i in range(random.randint(12, 30)):
        vendor = random.choice(vendors)
        suffix = random.choice(suffixes)
        essid = f"{vendor}_{suffix}".strip("_") if random.random() > 0.1 else ""
        priv = random.choice(privacies)
        bssid = ":".join(f"{random.randint(0,255):02X}" for _ in range(6))

        aps.append({
            "bssid": bssid,
            "channel": random.choice([1, 6, 11, 36, 40, 44, 48, 149, 153]),
            "power": random.randint(-85, -25),
            "privacy": priv,
            "cipher": "CCMP" if "CCMP" in priv else "TKIP" if "TKIP" in priv else "WEP" if "WEP" in priv else "",
            "auth": "PSK" if "WPA" in priv else "OPN",
            "essid": essid,
            "beacons": random.randint(50, 5000),
            "speed": f"{random.choice([54, 130, 270, 400, 600])}",
            "first_seen": datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
            "last_seen": datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
            "iv": random.randint(0, 10000) if "WEP" in priv else 0,
        })

    # Store for report generation
    scan_results["demo"] = aps
    log_op(f"Demo scan: {len(aps)} networks generated", "info")
    socketio.emit("scan_complete", {"device": "demo", "aps": aps})
    return jsonify({"ok": True, "aps": aps})


# ─── Startup ──────────────────────────────────────────────────────────

def init():
    """Load saved devices from config."""
    cfg = load_config()
    for dev in cfg.get("devices", []):
        dev["status"] = "disconnected"
        dev["info"] = {}
        devices[dev["id"]] = dev
    log_op("NullSec Pineapple Ops Center initialized")
    log_op(f"Loaded {len(devices)} saved device(s)")


if __name__ == "__main__":
    init()
    port = int(os.environ.get("OPS_PORT", 1337))
    print(f"""
    ╔══════════════════════════════════════════════════════════╗
    ║       🍍  NullSec Pineapple Ops Center  🍍              ║
    ║                                                          ║
    ║   Dashboard:  http://localhost:{port}                     ║
    ║   API:        http://localhost:{port}/api/                ║
    ║                                                          ║
    ║   For authorized security testing only.                  ║
    ╚══════════════════════════════════════════════════════════╝
    """)
    socketio.run(app, host="0.0.0.0", port=port, debug=False, allow_unsafe_werkzeug=True)
