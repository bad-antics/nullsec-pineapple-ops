/* ═══════════════════════════════════════════════════════════
   NullSec Pineapple Ops Center — Frontend Logic
   Boot sequence, Socket.IO, device management, recon viz,
   payload deploy, loot browsing, reports, terminal, themes
   ═══════════════════════════════════════════════════════════ */

// ─── State ───────────────────────────────────────────────────
let socket = null;
let devices = [];
let payloads = { pager: {}, mark7: {} };
let currentPlatform = 'pager';
let currentPayload = null;
let scanData = [];
let lootFiles = [];
let reports = [];
let radarAnim = null;
let particlesAnim = null;
let opCount = 0;

const API = '';

// ─── Boot Sequence ───────────────────────────────────────────
document.addEventListener('DOMContentLoaded', () => {
    startBootSequence();
});

function startBootSequence() {
    const canvas = document.getElementById('boot-matrix');
    if (!canvas) { finishBoot(); return; }
    const ctx = canvas.getContext('2d');
    canvas.width = window.innerWidth;
    canvas.height = window.innerHeight;

    // Matrix rain
    const chars = '01アイウエオカキクケコサシスセソタチツテトナニヌネノハヒフヘホマミムメモヤユヨラリルレロワヲン';
    const fontSize = 14;
    const cols = Math.floor(canvas.width / fontSize);
    const drops = new Array(cols).fill(1);

    function drawMatrix() {
        ctx.fillStyle = 'rgba(0, 0, 0, 0.05)';
        ctx.fillRect(0, 0, canvas.width, canvas.height);
        ctx.fillStyle = '#3fb950';
        ctx.font = `${fontSize}px monospace`;
        for (let i = 0; i < drops.length; i++) {
            const char = chars[Math.floor(Math.random() * chars.length)];
            ctx.fillText(char, i * fontSize, drops[i] * fontSize);
            if (drops[i] * fontSize > canvas.height && Math.random() > 0.975) {
                drops[i] = 0;
            }
            drops[i]++;
        }
    }
    const matrixInterval = setInterval(drawMatrix, 40);

    // Boot log lines
    const bootLines = [
        '[BIOS] NullSec Pineapple Ops Center v1.0.0',
        '[INIT] Loading kernel modules...',
        '[NET]  Initializing WiFi subsystem...',
        '[SSH]  OpenSSH client ready',
        '[SCP]  File transfer module loaded',
        '[DB]   Device registry online',
        '[API]  REST endpoints configured',
        '[WS]   WebSocket server ready',
        '[SCAN] Recon engine initialized',
        '[LOOT] Vault access granted',
        '[RPT]  Report generator loaded',
        '[SEC]  Encryption modules verified',
        '[UI]   Dashboard rendering...',
        '[CORE] All systems operational ✓',
        '',
        '       🍍 NULLSEC OPS CENTER ONLINE 🍍',
    ];

    const bootLog = document.getElementById('boot-log');
    const bootBar = document.getElementById('boot-bar');
    let lineIdx = 0;

    function addBootLine() {
        if (lineIdx >= bootLines.length) {
            setTimeout(finishBoot, 600);
            return;
        }
        const line = document.createElement('div');
        line.className = 'boot-line';
        line.textContent = bootLines[lineIdx];
        line.style.animationDelay = '0s';
        bootLog.appendChild(line);
        bootLog.scrollTop = bootLog.scrollHeight;
        const pct = ((lineIdx + 1) / bootLines.length) * 100;
        bootBar.style.width = pct + '%';
        lineIdx++;
        setTimeout(addBootLine, 120 + Math.random() * 80);
    }

    setTimeout(addBootLine, 500);

    function finishBoot() {
        clearInterval(matrixInterval);
        const overlay = document.getElementById('boot-overlay');
        overlay.classList.add('hidden');
        setTimeout(() => { overlay.remove(); }, 800);
        initApp();
    }
}

// ─── App Init ────────────────────────────────────────────────
function initApp() {
    initSocket();
    initNavigation();
    initParticles();
    initRadar();
    initTerminal();
    startClock();
    loadDevices();
    loadPayloads();
    loadReports();
}

// ─── Socket.IO ───────────────────────────────────────────────
function initSocket() {
    socket = io();

    socket.on('connected', (data) => {
        console.log('🍍 ' + data.msg);
    });

    socket.on('devices', (devList) => {
        devices = devList;
        renderDevices();
        updateStatusBar();
    });

    socket.on('log', (entry) => {
        addLogEntry(entry);
        opCount++;
        document.getElementById('op-count').textContent = opCount + ' ops';
    });

    socket.on('scan_update', (data) => {
        scanData = data.aps;
        const pct = (data.elapsed / data.total) * 100;
        const fill = document.getElementById('scan-bar-fill');
        const status = document.getElementById('scan-status');
        if (fill) fill.style.width = pct + '%';
        if (status) status.textContent = `${data.elapsed}s / ${data.total}s — ${data.aps.length} APs`;
        renderReconResults(data.aps);
    });

    socket.on('scan_complete', (data) => {
        scanData = data.aps;
        renderReconResults(data.aps);
        document.getElementById('scan-progress').style.display = 'none';
        document.getElementById('btn-scan').style.display = '';
        document.getElementById('btn-stop-scan').style.display = 'none';
        document.getElementById('stat-aps').textContent = data.aps.length;
    });

    socket.on('payload_status', (data) => {
        console.log('Payload status:', data);
    });
}

// ─── Navigation ──────────────────────────────────────────────
function initNavigation() {
    document.querySelectorAll('.nav-btn').forEach(btn => {
        btn.addEventListener('click', () => {
            const screen = btn.dataset.screen;
            if (screen) switchScreen(screen);
        });
    });
}

function switchScreen(name) {
    // Update nav buttons
    document.querySelectorAll('.nav-btn').forEach(b => b.classList.remove('active'));
    const btn = document.querySelector(`.nav-btn[data-screen="${name}"]`);
    if (btn) btn.classList.add('active');

    // Show screen
    document.querySelectorAll('.screen').forEach(s => s.classList.remove('active'));
    const screen = document.getElementById('screen-' + name);
    if (screen) screen.classList.add('active');

    // Trigger screen-specific loads
    if (name === 'payloads') loadPayloads();
    if (name === 'loot') refreshLoot();
    if (name === 'reports') loadReports();
}

// ─── Clock ───────────────────────────────────────────────────
function startClock() {
    function update() {
        const now = new Date();
        const h = String(now.getHours()).padStart(2, '0');
        const m = String(now.getMinutes()).padStart(2, '0');
        const s = String(now.getSeconds()).padStart(2, '0');
        const el = document.getElementById('clock');
        if (el) el.textContent = `${h}:${m}:${s}`;
    }
    update();
    setInterval(update, 1000);
}

// ─── Status Bar ──────────────────────────────────────────────
function updateStatusBar() {
    const connected = devices.filter(d => d.status === 'connected').length;
    document.getElementById('device-count').textContent = `${devices.length} device${devices.length !== 1 ? 's' : ''}`;

    const indicator = document.getElementById('connection-status');
    if (connected > 0) {
        indicator.className = 'status-indicator online';
        indicator.textContent = `● ${connected} ONLINE`;
    } else {
        indicator.className = 'status-indicator offline';
        indicator.textContent = '● OFFLINE';
    }
    document.getElementById('stat-devices').textContent = devices.length;
}

// ─── Devices ─────────────────────────────────────────────────
async function loadDevices() {
    try {
        const res = await fetch(API + '/api/devices');
        devices = await res.json();
        renderDevices();
        updateStatusBar();
        updateDeviceSelectors();
    } catch (e) {
        console.error('Failed to load devices:', e);
    }
}

function renderDevices() {
    const list = document.getElementById('device-list');
    const dashDevices = document.getElementById('dash-devices');

    if (!list) return;

    if (devices.length === 0) {
        list.innerHTML = '<div class="empty-state">No devices added yet. Use the form above to add your first Pineapple.</div>';
        dashDevices.innerHTML = '<div class="empty-state">No devices connected. Add one in the Devices panel.</div>';
        return;
    }

    list.innerHTML = devices.map(d => `
        <div class="device-card ${d.status}">
            <div class="device-card-header">
                <div class="device-name">
                    🍍 ${esc(d.name)}
                    <span class="device-type-badge">${d.type === 'pager' ? 'PAGER' : 'MARK VII'}</span>
                </div>
                <span class="device-status ${d.status}">${statusLabel(d.status)}</span>
            </div>
            <div class="device-info">
                <p>Host: ${esc(d.host)}:${d.port}</p>
                <p>User: ${esc(d.user)}</p>
                ${d.info && d.info.version ? `<p>Version: ${esc(d.info.version)}</p>` : ''}
                ${d.info && d.info.uptime ? `<p>Uptime: ${esc(d.info.uptime)}</p>` : ''}
                ${d.info && d.info.storage ? `<p>Storage: ${esc(d.info.storage)}</p>` : ''}
            </div>
            <div class="device-actions">
                ${d.status === 'connected'
                    ? `<button class="btn btn-secondary btn-sm" onclick="disconnectDevice('${d.id}')">⏏ Disconnect</button>`
                    : `<button class="btn btn-success btn-sm" onclick="connectDevice('${d.id}')">🔗 Connect</button>`
                }
                <button class="btn btn-danger btn-sm" onclick="removeDevice('${d.id}')">🗑 Remove</button>
            </div>
        </div>
    `).join('');

    // Dashboard device list
    const connectedDevs = devices.filter(d => d.status === 'connected');
    if (connectedDevs.length > 0) {
        dashDevices.innerHTML = connectedDevs.map(d => `
            <div class="device-card connected" style="padding: 12px; margin-bottom: 8px;">
                <div class="device-name" style="font-size: 0.9rem;">
                    🍍 ${esc(d.name)}
                    <span class="device-type-badge">${d.type === 'pager' ? 'PAGER' : 'MARK VII'}</span>
                    <span class="device-status connected" style="margin-left: auto;">● Online</span>
                </div>
            </div>
        `).join('');
    } else {
        dashDevices.innerHTML = '<div class="empty-state">No devices connected</div>';
    }

    updateDeviceSelectors();
}

async function addDevice() {
    const name = document.getElementById('dev-name').value.trim();
    const type = document.getElementById('dev-type').value;
    const host = document.getElementById('dev-host').value.trim();
    const port = parseInt(document.getElementById('dev-port').value) || 22;
    const user = document.getElementById('dev-user').value.trim();
    const key = document.getElementById('dev-key').value.trim();

    if (!name || !host) return alert('Name and host are required');

    const res = await fetch(API + '/api/devices', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
            name, type, host, port, user,
            key_file: key || '',
            id: 'dev-' + Date.now()
        })
    });
    const dev = await res.json();
    devices.push(dev);
    renderDevices();
    updateStatusBar();
}

async function connectDevice(id) {
    const card = document.querySelector(`.device-card:has([onclick*="${id}"])`);
    if (card) card.style.opacity = '0.6';

    try {
        const res = await fetch(API + `/api/devices/${id}/connect`, { method: 'POST' });
        const dev = await res.json();
        if (res.ok) {
            const idx = devices.findIndex(d => d.id === id);
            if (idx >= 0) devices[idx] = dev;
        }
    } catch (e) {
        console.error('Connect failed:', e);
    }

    if (card) card.style.opacity = '1';
    loadDevices();
}

async function disconnectDevice(id) {
    await fetch(API + `/api/devices/${id}/disconnect`, { method: 'POST' });
    loadDevices();
}

async function removeDevice(id) {
    if (!confirm('Remove this device?')) return;
    await fetch(API + `/api/devices/${id}`, { method: 'DELETE' });
    devices = devices.filter(d => d.id !== id);
    renderDevices();
    updateStatusBar();
}

function updateDeviceSelectors() {
    const selectors = ['scan-device', 'loot-device', 'term-device', 'report-device'];
    selectors.forEach(sid => {
        const sel = document.getElementById(sid);
        if (!sel) return;
        const prev = sel.value;
        const extra = sid === 'report-device' ? '<option value="demo">Demo Data</option>' : '';
        sel.innerHTML = extra + devices.map(d =>
            `<option value="${d.id}" ${d.status !== 'connected' ? 'disabled' : ''}>${esc(d.name)} (${d.status})</option>`
        ).join('');
        if (prev) sel.value = prev;
    });
}

// ─── Payloads ────────────────────────────────────────────────
async function loadPayloads() {
    try {
        const res = await fetch(API + '/api/payloads');
        payloads = await res.json();
        renderPayloadTree();

        // count total
        let count = 0;
        Object.values(payloads).forEach(platform => {
            Object.values(platform).forEach(cat => { count += cat.length; });
        });
        document.getElementById('stat-payloads').textContent = count;
    } catch (e) {
        console.error('Failed to load payloads:', e);
    }
}

function renderPayloadTree() {
    const tree = document.getElementById('payload-tree');
    if (!tree) return;

    const data = payloads[currentPlatform] || {};
    const categories = Object.keys(data);

    if (categories.length === 0) {
        tree.innerHTML = '<div class="empty-state">No payloads found for this platform</div>';
        return;
    }

    tree.innerHTML = categories.map(cat => `
        <div class="payload-category">
            <div class="payload-cat-header" onclick="this.nextElementSibling.classList.toggle('collapsed')">
                📁 ${esc(cat)}
                <span class="cat-count">${data[cat].length}</span>
            </div>
            <div class="payload-cat-items">
                ${data[cat].map(p => `
                    <div class="payload-item ${currentPayload && currentPayload.name === p.name ? 'active' : ''}"
                         onclick="selectPayload('${esc(p.path)}', '${currentPlatform}')">
                        ${currentPlatform === 'pager' ? '📄' : '📜'} ${esc(p.title || p.name)}
                    </div>
                `).join('')}
            </div>
        </div>
    `).join('');

    // Platform tab events
    document.querySelectorAll('.platform-tab').forEach(tab => {
        tab.classList.toggle('active', tab.dataset.platform === currentPlatform);
        tab.onclick = () => {
            currentPlatform = tab.dataset.platform;
            currentPayload = null;
            renderPayloadTree();
            document.getElementById('payload-detail').innerHTML = '<div class="empty-state">Select a payload from the arsenal</div>';
        };
    });
}

async function selectPayload(path, platform) {
    const relPath = path.replace(/.*\/payloads\//, '');
    try {
        const res = await fetch(API + `/api/payloads/${relPath}`);
        const data = await res.json();

        // Find meta from payloads state
        let meta = {};
        const platformData = payloads[platform] || {};
        Object.values(platformData).forEach(cat => {
            cat.forEach(p => {
                if (p.path === path) meta = p;
            });
        });

        currentPayload = { ...meta, content: data.content, path: relPath };
        renderPayloadDetail();
        renderPayloadTree();
    } catch (e) {
        console.error('Failed to load payload:', e);
    }
}

function renderPayloadDetail() {
    const detail = document.getElementById('payload-detail');
    if (!currentPayload) {
        detail.innerHTML = '<div class="empty-state">Select a payload from the arsenal</div>';
        return;
    }

    const p = currentPayload;
    detail.innerHTML = `
        <h3>${p.title || p.name}</h3>
        <p style="color: var(--text2); margin-bottom: 8px;">${esc(p.description || '')}</p>
        <div class="payload-meta">
            ${p.category ? `<span class="payload-meta-tag">📁 ${esc(p.category)}</span>` : ''}
            ${p.author ? `<span class="payload-meta-tag">👤 ${esc(p.author)}</span>` : ''}
            ${p.version ? `<span class="payload-meta-tag">v${esc(p.version)}</span>` : ''}
            ${p.target ? `<span class="payload-meta-tag">🎯 ${esc(p.target)}</span>` : ''}
            <span class="payload-meta-tag">${p.platform === 'pager' ? '🍍 Pager' : '🍍 Mark VII'}</span>
        </div>
        <div class="payload-code">${highlightPayload(p.content)}</div>
        <div class="payload-deploy-bar">
            <select id="deploy-device">${devices.filter(d => d.status === 'connected').map(d =>
                `<option value="${d.id}">${esc(d.name)}</option>`
            ).join('')}</select>
            <button class="btn btn-primary btn-sm" onclick="deployPayload()">🚀 Deploy</button>
            ${p.platform === 'mark7' ? `<button class="btn btn-danger btn-sm" onclick="deployAndRun()">⚡ Deploy & Run</button>` : ''}
        </div>
    `;
}

function highlightPayload(code) {
    return esc(code)
        .replace(/^(REM .*)$/gm, '<span style="color: var(--text3)">$1</span>')
        .replace(/^(#.*)$/gm, '<span style="color: var(--text3)">$1</span>')
        .replace(/\b(DELAY|STRING|ENTER|GUI|ALT|CTRL|SHIFT|TAB|ESCAPE|COMMAND|PROMPT|SPINNER_START|SPINNER_STOP|ERROR_DIALOG|CONFIRMATION_DIALOG|NUMBER_PICKER|TEXT_PICKER|LOG)\b/g,
            '<span style="color: var(--accent)">$1</span>')
        .replace(/\b(if|then|else|fi|for|do|done|while|case|esac|function|echo|cat|grep|awk|sed|mkdir|chmod|cd|ls|rm|cp|mv|sleep|exit|return|export)\b/g,
            '<span style="color: var(--purple)">$1</span>');
}

async function deployPayload() {
    if (!currentPayload) return;
    const devId = document.getElementById('deploy-device')?.value;
    if (!devId) return alert('Select a connected device');

    const res = await fetch(API + '/api/deploy', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ device_id: devId, payload_path: currentPayload.path })
    });
    const data = await res.json();
    if (data.ok) {
        alert('Payload deployed successfully!');
    } else {
        alert('Deploy failed: ' + (data.error || 'unknown'));
    }
}

async function deployAndRun() {
    if (!currentPayload) return;
    const devId = document.getElementById('deploy-device')?.value;
    if (!devId) return alert('Select a connected device');

    if (!confirm('Deploy and execute this payload on the device?')) return;

    const res = await fetch(API + '/api/deploy/run', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ device_id: devId, payload_path: currentPayload.path })
    });
    const data = await res.json();
    if (data.ok) {
        alert('Payload deployed and execution started!');
    } else {
        alert('Failed: ' + (data.error || 'unknown'));
    }
}

// ─── Recon / Scanning ────────────────────────────────────────
async function startScan() {
    const devId = document.getElementById('scan-device')?.value;
    if (!devId) return alert('Select a connected device');

    const iface = document.getElementById('scan-iface').value || 'wlan1mon';
    const duration = parseInt(document.getElementById('scan-duration').value) || 30;

    document.getElementById('scan-progress').style.display = 'flex';
    document.getElementById('btn-scan').style.display = 'none';
    document.getElementById('btn-stop-scan').style.display = '';
    document.getElementById('scan-bar-fill').style.width = '0%';
    document.getElementById('scan-status').textContent = 'Starting scan...';

    try {
        await fetch(API + '/api/scan/start', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ device_id: devId, interface: iface, duration })
        });
    } catch (e) {
        console.error('Scan start failed:', e);
        document.getElementById('scan-progress').style.display = 'none';
        document.getElementById('btn-scan').style.display = '';
        document.getElementById('btn-stop-scan').style.display = 'none';
    }
}

async function stopScan() {
    const devId = document.getElementById('scan-device')?.value;
    if (devId) {
        await fetch(API + '/api/scan/stop', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ device_id: devId })
        });
    }
    document.getElementById('scan-progress').style.display = 'none';
    document.getElementById('btn-scan').style.display = '';
    document.getElementById('btn-stop-scan').style.display = 'none';
}

async function runDemoScan() {
    document.getElementById('scan-progress').style.display = 'flex';
    document.getElementById('scan-bar-fill').style.width = '50%';
    document.getElementById('scan-status').textContent = 'Generating demo data...';

    try {
        const res = await fetch(API + '/api/demo/scan', { method: 'POST' });
        const data = await res.json();
        scanData = data.aps;
        renderReconResults(scanData);
        document.getElementById('stat-aps').textContent = scanData.length;
    } catch (e) {
        console.error('Demo scan failed:', e);
    }

    document.getElementById('scan-progress').style.display = 'none';

    // Auto-switch to recon screen if on dashboard
    const dashScreen = document.getElementById('screen-dashboard');
    if (dashScreen && dashScreen.classList.contains('active')) {
        switchScreen('recon');
    }
}

function renderReconResults(aps) {
    renderAPTable(aps);
    renderSignalChart(aps);
    renderSecurityBreakdown(aps);
    document.getElementById('ap-count').textContent = aps.length;
}

function renderAPTable(aps) {
    const tbody = document.getElementById('ap-tbody');
    if (!tbody) return;

    tbody.innerHTML = aps.sort((a, b) => (b.power || -100) - (a.power || -100)).map(ap => {
        const sig = ap.power || -100;
        const bars = Math.max(1, Math.min(5, Math.floor((sig + 100) / 15)));
        const barHTML = Array.from({ length: 5 }, (_, i) =>
            `<span style="height:${(i + 1) * 3}px;${i >= bars ? 'opacity:0.2' : ''}"></span>`
        ).join('');

        let secClass = 'open';
        const priv = ap.privacy || '';
        if (priv.includes('WPA3')) secClass = 'wpa3';
        else if (priv.includes('WPA2')) secClass = 'wpa2';
        else if (priv.includes('WEP')) secClass = 'wep';

        return `<tr>
            <td>${esc(ap.essid || '<hidden>')}</td>
            <td style="font-size:0.75rem">${esc(ap.bssid)}</td>
            <td>${ap.channel}</td>
            <td><div class="signal-bar">${barHTML}</div> ${sig} dBm</td>
            <td><span class="sec-tag ${secClass}">${esc(priv || 'OPEN')}</span></td>
            <td>${esc(ap.cipher || '-')}</td>
            <td>${ap.beacons || 0}</td>
        </tr>`;
    }).join('');
}

function renderSignalChart(aps) {
    const canvas = document.getElementById('signal-chart');
    if (!canvas || aps.length === 0) return;
    const ctx = canvas.getContext('2d');
    const W = canvas.width;
    const H = canvas.height;

    ctx.clearRect(0, 0, W, H);

    // Background grid
    ctx.strokeStyle = 'rgba(88,166,255,0.08)';
    ctx.lineWidth = 0.5;
    for (let y = 0; y <= H; y += 40) {
        ctx.beginPath(); ctx.moveTo(0, y); ctx.lineTo(W, y); ctx.stroke();
    }
    for (let x = 0; x <= W; x += 60) {
        ctx.beginPath(); ctx.moveTo(x, 0); ctx.lineTo(x, H); ctx.stroke();
    }

    // Y-axis labels
    ctx.fillStyle = '#8b949e';
    ctx.font = '10px JetBrains Mono, monospace';
    ctx.textAlign = 'right';
    for (let dbm = -20; dbm >= -100; dbm -= 20) {
        const y = ((dbm + 100) / 80) * (H - 40);
        ctx.fillText(`${dbm} dBm`, 55, H - 20 - y + 4);
    }

    // Sort by power for visual clarity
    const sorted = [...aps].sort((a, b) => (a.power || -100) - (b.power || -100));
    const barW = Math.max(4, Math.min(30, (W - 80) / sorted.length - 2));
    const startX = 65;

    sorted.forEach((ap, i) => {
        const sig = Math.max(-100, Math.min(-10, ap.power || -100));
        const barH = ((sig + 100) / 80) * (H - 40);
        const x = startX + i * (barW + 2);

        // Color by security
        const priv = ap.privacy || '';
        let color = '#f85149'; // open
        if (priv.includes('WPA3')) color = '#3fb950';
        else if (priv.includes('WPA2')) color = '#58a6ff';
        else if (priv.includes('WEP')) color = '#d29922';

        // Bar
        const gradient = ctx.createLinearGradient(x, H - 20, x, H - 20 - barH);
        gradient.addColorStop(0, color);
        gradient.addColorStop(1, color + '40');
        ctx.fillStyle = gradient;
        ctx.fillRect(x, H - 20 - barH, barW, barH);

        // Glow on top
        ctx.fillStyle = color;
        ctx.fillRect(x, H - 20 - barH, barW, 2);

        // ESSID label (rotated, only if bars are wide enough)
        if (barW >= 12) {
            ctx.save();
            ctx.translate(x + barW / 2, H - 8);
            ctx.rotate(-Math.PI / 4);
            ctx.fillStyle = '#8b949e';
            ctx.font = '8px Inter, sans-serif';
            ctx.textAlign = 'right';
            ctx.fillText((ap.essid || '?').substring(0, 10), 0, 0);
            ctx.restore();
        }
    });
}

function renderSecurityBreakdown(aps) {
    const container = document.getElementById('sec-breakdown');
    if (!container) return;

    const total = aps.length || 1;
    const counts = { WPA3: 0, WPA2: 0, WEP: 0, OPEN: 0 };

    aps.forEach(ap => {
        const p = ap.privacy || '';
        if (p.includes('WPA3')) counts.WPA3++;
        else if (p.includes('WPA2')) counts.WPA2++;
        else if (p.includes('WEP')) counts.WEP++;
        else counts.OPEN++;
    });

    const colors = { WPA3: '#3fb950', WPA2: '#58a6ff', WEP: '#d29922', OPEN: '#f85149' };

    container.innerHTML = Object.entries(counts).map(([label, count]) => {
        const pct = (count / total) * 100;
        return `
            <div class="sec-bar-row">
                <span class="sec-bar-label" style="color:${colors[label]}">${label}</span>
                <div class="sec-bar-track">
                    <div class="sec-bar-fill" style="width:${pct}%; background:${colors[label]}"></div>
                </div>
                <span class="sec-bar-count">${count}</span>
            </div>
        `;
    }).join('');
}

// ─── Loot ────────────────────────────────────────────────────
async function refreshLoot() {
    try {
        const res = await fetch(API + '/api/loot');
        lootFiles = await res.json();
        renderLootFiles();
        document.getElementById('stat-loot').textContent = lootFiles.length;
    } catch (e) {
        console.error('Failed to load loot:', e);
    }
}

async function pullLoot() {
    const devId = document.getElementById('loot-device')?.value;
    if (!devId) return alert('Select a connected device');

    try {
        const res = await fetch(API + '/api/loot/pull', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ device_id: devId })
        });
        await res.json();
        refreshLoot();
    } catch (e) {
        console.error('Loot pull failed:', e);
    }
}

function renderLootFiles() {
    const list = document.getElementById('loot-file-list');
    if (!list) return;

    if (lootFiles.length === 0) {
        list.innerHTML = '<div class="empty-state">No loot files yet. Pull data from a connected device.</div>';
        return;
    }

    list.innerHTML = lootFiles.map(f => {
        const icon = getFileIcon(f.name);
        const size = formatSize(f.size);
        return `
            <div class="loot-file-item" onclick="viewLootFile('${esc(f.path)}')">
                <span class="loot-file-icon">${icon}</span>
                <div>
                    <div class="loot-file-name">${esc(f.name)}</div>
                    <div class="loot-file-meta">${esc(f.path)}</div>
                </div>
                <span class="loot-file-size">${size}</span>
            </div>
        `;
    }).join('');
}

async function viewLootFile(path) {
    const viewer = document.getElementById('loot-viewer');
    if (!viewer) return;

    try {
        const res = await fetch(API + `/api/loot/file/${path}`);
        const data = await res.json();
        viewer.innerHTML = `
            <h3 style="margin-bottom: 12px; font-size: 0.9rem; color: var(--text2);">${esc(path)}</h3>
            <div class="loot-content">${esc(data.content)}</div>
        `;
    } catch (e) {
        viewer.innerHTML = '<div class="empty-state">Failed to read file</div>';
    }

    // Highlight active
    document.querySelectorAll('.loot-file-item').forEach(item => {
        item.classList.toggle('active', item.querySelector('.loot-file-meta')?.textContent === path);
    });
}

// ─── Reports ─────────────────────────────────────────────────
async function loadReports() {
    try {
        const res = await fetch(API + '/api/reports');
        reports = await res.json();
        renderReportList();
    } catch (e) {
        console.error('Failed to load reports:', e);
    }
}

function renderReportList() {
    const list = document.getElementById('report-list');
    if (!list) return;

    if (reports.length === 0) {
        list.innerHTML = '<div class="empty-state">No reports generated yet. Run a scan first, then generate a report.</div>';
        return;
    }

    list.innerHTML = reports.map(r => `
        <div class="report-item">
            <span class="report-icon">📄</span>
            <div class="report-info">
                <div class="report-name">${esc(r.name)}</div>
                <div class="report-meta">${formatSize(r.size)} • ${new Date(r.created).toLocaleString()}</div>
            </div>
            <a href="/api/reports/${r.name}" target="_blank" class="btn btn-secondary btn-sm">🔗 Open</a>
        </div>
    `).join('');
}

async function generateReport(source) {
    const title = document.getElementById('report-title')?.value || 'WiFi Security Audit Report';
    const devId = source || document.getElementById('report-device')?.value || 'demo';

    try {
        const res = await fetch(API + '/api/reports/generate', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ device_id: devId, title })
        });
        const data = await res.json();
        if (data.ok) {
            loadReports();
            // Open the report
            window.open(`/api/reports/${data.filename}`, '_blank');
        }
    } catch (e) {
        console.error('Report gen failed:', e);
    }
}

// ─── Terminal ────────────────────────────────────────────────
function initTerminal() {
    const input = document.getElementById('term-input');
    if (!input) return;

    const history = [];
    let historyIdx = -1;

    input.addEventListener('keydown', async (e) => {
        if (e.key === 'Enter') {
            const cmd = input.value.trim();
            if (!cmd) return;
            input.value = '';

            history.unshift(cmd);
            historyIdx = -1;

            addTermLine(cmd, 'command');

            const devId = document.getElementById('term-device')?.value;
            if (!devId) {
                addTermLine('Error: No device selected', 'error');
                return;
            }

            try {
                const res = await fetch(API + `/api/devices/${devId}/exec`, {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({ command: cmd })
                });
                const data = await res.json();

                if (data.error) {
                    addTermLine(data.error, 'error');
                } else {
                    if (data.stdout) {
                        data.stdout.split('\n').forEach(line => addTermLine(line, 'output'));
                    }
                    if (data.stderr) {
                        data.stderr.split('\n').forEach(line => addTermLine(line, 'error'));
                    }
                }
            } catch (err) {
                addTermLine('Connection error: ' + err.message, 'error');
            }
        } else if (e.key === 'ArrowUp') {
            e.preventDefault();
            if (historyIdx < history.length - 1) {
                historyIdx++;
                input.value = history[historyIdx];
            }
        } else if (e.key === 'ArrowDown') {
            e.preventDefault();
            if (historyIdx > 0) {
                historyIdx--;
                input.value = history[historyIdx];
            } else {
                historyIdx = -1;
                input.value = '';
            }
        }
    });
}

function addTermLine(text, type) {
    const output = document.getElementById('term-output');
    if (!output) return;
    const line = document.createElement('div');
    line.className = 'term-line ' + type;
    line.textContent = (type === 'command' ? '$ ' : '') + text;
    output.appendChild(line);
    output.scrollTop = output.scrollHeight;
}

// ─── Theme ───────────────────────────────────────────────────
function setTheme(name) {
    if (name === 'nullsec') {
        document.documentElement.removeAttribute('data-theme');
    } else {
        document.documentElement.setAttribute('data-theme', name);
    }

    document.querySelectorAll('.theme-btn').forEach(btn => {
        btn.classList.toggle('active', btn.dataset.theme === name);
    });

    localStorage.setItem('ops-theme', name);
}

// Load saved theme
(function() {
    const saved = localStorage.getItem('ops-theme');
    if (saved && saved !== 'nullsec') {
        document.documentElement.setAttribute('data-theme', saved);
    }
})();

// ─── Log Feed ────────────────────────────────────────────────
function addLogEntry(entry) {
    const feed = document.getElementById('dash-log');
    if (!feed) return;

    const div = document.createElement('div');
    div.className = 'log-entry ' + (entry.level || '');
    div.innerHTML = `
        <span class="log-time">${esc(entry.time)}</span>
        <span class="log-msg">${esc(entry.msg)}</span>
    `;
    feed.appendChild(div);
    feed.scrollTop = feed.scrollHeight;

    // Trim old entries
    while (feed.children.length > 200) {
        feed.removeChild(feed.firstChild);
    }
}

// ─── Radar Canvas ────────────────────────────────────────────
function initRadar() {
    const canvas = document.getElementById('radar-canvas');
    if (!canvas) return;
    const ctx = canvas.getContext('2d');
    const W = canvas.width;
    const H = canvas.height;
    const cx = W / 2;
    const cy = H / 2;
    const maxR = Math.min(cx, cy) - 10;
    let angle = 0;

    function drawRadar() {
        ctx.clearRect(0, 0, W, H);

        // Get computed accent color
        const style = getComputedStyle(document.documentElement);
        const accent = style.getPropertyValue('--accent').trim() || '#58a6ff';

        // Rings
        ctx.strokeStyle = accent + '20';
        ctx.lineWidth = 1;
        for (let r = 1; r <= 4; r++) {
            ctx.beginPath();
            ctx.arc(cx, cy, (maxR / 4) * r, 0, Math.PI * 2);
            ctx.stroke();
        }

        // Cross hairs
        ctx.beginPath();
        ctx.moveTo(cx - maxR, cy); ctx.lineTo(cx + maxR, cy);
        ctx.moveTo(cx, cy - maxR); ctx.lineTo(cx, cy + maxR);
        ctx.stroke();

        // Sweep
        const gradient = ctx.createConicalGradient(angle, cx, cy);
        if (gradient) {
            // Fallback: draw sweep as a triangle
        }

        // Sweep triangle
        ctx.save();
        ctx.translate(cx, cy);
        ctx.rotate(angle);
        const sweepGrad = ctx.createLinearGradient(0, 0, maxR, 0);
        sweepGrad.addColorStop(0, accent + '40');
        sweepGrad.addColorStop(1, accent + '00');
        ctx.fillStyle = sweepGrad;
        ctx.beginPath();
        ctx.moveTo(0, 0);
        ctx.arc(0, 0, maxR, -0.4, 0);
        ctx.closePath();
        ctx.fill();

        // Sweep line
        ctx.strokeStyle = accent + '90';
        ctx.lineWidth = 2;
        ctx.beginPath();
        ctx.moveTo(0, 0);
        ctx.lineTo(maxR, 0);
        ctx.stroke();
        ctx.restore();

        // Plot scan results as dots
        if (scanData.length > 0) {
            scanData.forEach((ap, i) => {
                const sig = Math.max(-100, ap.power || -100);
                const dist = ((100 + sig) / 100) * maxR * 0.9;
                const a = (i / scanData.length) * Math.PI * 2;
                const x = cx + Math.cos(a) * dist;
                const y = cy + Math.sin(a) * dist;

                // Glow
                ctx.beginPath();
                ctx.arc(x, y, 5, 0, Math.PI * 2);
                ctx.fillStyle = accent + '30';
                ctx.fill();

                // Dot
                const priv = ap.privacy || '';
                if (priv.includes('WPA3')) ctx.fillStyle = '#3fb950';
                else if (priv.includes('WPA2')) ctx.fillStyle = '#58a6ff';
                else if (priv.includes('WEP')) ctx.fillStyle = '#d29922';
                else ctx.fillStyle = '#f85149';

                ctx.beginPath();
                ctx.arc(x, y, 3, 0, Math.PI * 2);
                ctx.fill();
            });
        }

        // Center dot
        ctx.fillStyle = accent;
        ctx.beginPath();
        ctx.arc(cx, cy, 3, 0, Math.PI * 2);
        ctx.fill();

        angle += 0.02;
        radarAnim = requestAnimationFrame(drawRadar);
    }

    drawRadar();
}

// ─── Background Particles ───────────────────────────────────
function initParticles() {
    const canvas = document.getElementById('bg-particles');
    if (!canvas) return;
    const ctx = canvas.getContext('2d');

    function resize() {
        canvas.width = window.innerWidth;
        canvas.height = window.innerHeight;
    }
    resize();
    window.addEventListener('resize', resize);

    const particles = [];
    const count = 50;

    for (let i = 0; i < count; i++) {
        particles.push({
            x: Math.random() * canvas.width,
            y: Math.random() * canvas.height,
            vx: (Math.random() - 0.5) * 0.3,
            vy: (Math.random() - 0.5) * 0.3,
            size: Math.random() * 2 + 0.5,
        });
    }

    function draw() {
        ctx.clearRect(0, 0, canvas.width, canvas.height);

        const style = getComputedStyle(document.documentElement);
        const accent = style.getPropertyValue('--accent').trim() || '#58a6ff';

        particles.forEach(p => {
            p.x += p.vx;
            p.y += p.vy;

            if (p.x < 0) p.x = canvas.width;
            if (p.x > canvas.width) p.x = 0;
            if (p.y < 0) p.y = canvas.height;
            if (p.y > canvas.height) p.y = 0;

            ctx.fillStyle = accent + '60';
            ctx.beginPath();
            ctx.arc(p.x, p.y, p.size, 0, Math.PI * 2);
            ctx.fill();
        });

        // Lines between close particles
        ctx.strokeStyle = accent + '15';
        ctx.lineWidth = 0.5;
        for (let i = 0; i < particles.length; i++) {
            for (let j = i + 1; j < particles.length; j++) {
                const dx = particles[i].x - particles[j].x;
                const dy = particles[i].y - particles[j].y;
                const dist = Math.sqrt(dx * dx + dy * dy);
                if (dist < 120) {
                    ctx.beginPath();
                    ctx.moveTo(particles[i].x, particles[i].y);
                    ctx.lineTo(particles[j].x, particles[j].y);
                    ctx.stroke();
                }
            }
        }

        particlesAnim = requestAnimationFrame(draw);
    }

    draw();
}

// ─── Utilities ───────────────────────────────────────────────
function esc(str) {
    if (!str) return '';
    const div = document.createElement('div');
    div.textContent = String(str);
    return div.innerHTML;
}

function statusLabel(s) {
    switch (s) {
        case 'connected': return '● Connected';
        case 'error': return '● Error';
        default: return '○ Disconnected';
    }
}

function getFileIcon(name) {
    const ext = name.split('.').pop().toLowerCase();
    const icons = {
        cap: '📡', pcap: '📡', pcapng: '📡',
        txt: '📄', log: '📋', csv: '📊',
        json: '📦', xml: '📦',
        sh: '📜', py: '📜',
        hccapx: '🔐', hash: '🔐', pmkid: '🔐',
        html: '🌐', htm: '🌐',
    };
    return icons[ext] || '📁';
}

function formatSize(bytes) {
    if (!bytes) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB'];
    let i = 0;
    while (bytes >= 1024 && i < units.length - 1) { bytes /= 1024; i++; }
    return bytes.toFixed(i > 0 ? 1 : 0) + ' ' + units[i];
}
