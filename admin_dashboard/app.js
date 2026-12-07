const defaultApiBase =
  window.location.protocol.startsWith("http") && window.location.pathname.startsWith("/dashboard")
    ? window.location.origin
    : "https://kavach-backend-p284.onrender.com";

let API_BASE = localStorage.getItem("safeher_api") || defaultApiBase;
let TOKEN = localStorage.getItem("safeher_admin_token") || "";
let ADMIN_USER = JSON.parse(localStorage.getItem("safeher_admin_user") || "null");

let currentFilter = "all";
let allIncidents = [];
let pollTimer = null;
let map = null;
let mapLayerGroup = null;
let mapFittedOnce = false;
let lastBounds = [];
let categoryChart = null;
let hourlyChart = null;

// DOM Elements
const loginView = document.getElementById("loginView");
const dashboardView = document.getElementById("dashboardView");
const loginForm = document.getElementById("loginForm");
const loginError = document.getElementById("loginError");
const apiBaseInput = document.getElementById("apiBaseInput");
const liveIndicator = document.getElementById("liveIndicator");

apiBaseInput.value = API_BASE;

function esc(value) {
  return String(value ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");
}

// Helper for authenticated API calls
async function apiFetch(path, options = {}) {
  const headers = { "Content-Type": "application/json", ...(options.headers || {}) };
  if (TOKEN) headers["Authorization"] = `Bearer ${TOKEN}`;

  const res = await fetch(`${API_BASE}${path}`, { ...options, headers });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) {
    if (TOKEN && (res.status === 401 || res.status === 403)) logout();
    throw new Error(data.error || `Request failed (${res.status})`);
  }
  return data;
}

// Login Handler
loginForm.addEventListener("submit", async (e) => {
  e.preventDefault();
  loginError.classList.add("hidden");

  API_BASE = apiBaseInput.value.trim().replace(/\/$/, "");
  const phone = document.getElementById("phoneInput").value.trim();
  const password = document.getElementById("passwordInput").value;

  try {
    const data = await apiFetch("/api/auth/login", {
      method: "POST",
      body: JSON.stringify({ phone, password }),
    });

    if (!data.user || data.user.role !== "admin") {
      throw new Error("Access denied: This account does not have admin privileges.");
    }

    TOKEN = data.token;
    ADMIN_USER = data.user;
    localStorage.setItem("safeher_api", API_BASE);
    localStorage.setItem("safeher_admin_token", TOKEN);
    localStorage.setItem("safeher_admin_user", JSON.stringify(ADMIN_USER));

    startDashboard();
  } catch (err) {
    loginError.textContent = err.message;
    loginError.classList.remove("hidden");
  }
});

function logout() {
  TOKEN = "";
  ADMIN_USER = null;
  mapFittedOnce = false;
  localStorage.removeItem("safeher_admin_token");
  localStorage.removeItem("safeher_admin_user");
  if (pollTimer) clearInterval(pollTimer);
  dashboardView.classList.add("hidden");
  loginView.classList.remove("hidden");
}

document.getElementById("logoutBtn").addEventListener("click", logout);
document.getElementById("refreshBtn").addEventListener("click", refreshAll);
document.getElementById("fitMapBtn").addEventListener("click", () => {
  if (map && lastBounds.length > 0) {
    map.fitBounds(lastBounds, { padding: [35, 35], maxZoom: 15 });
  }
});

// Filter Buttons
document.querySelectorAll(".filter-btn[data-filter]").forEach((btn) => {
  btn.addEventListener("click", () => {
    document.querySelectorAll(".filter-btn[data-filter]").forEach((b) => b.classList.remove("active"));
    btn.classList.add("active");
    currentFilter = btn.dataset.filter;
    renderIncidentList();
  });
});

function startDashboard() {
  loginView.classList.add("hidden");
  dashboardView.classList.remove("hidden");
  document.getElementById("adminInfo").textContent = `Logged in as ${ADMIN_USER.name} (${ADMIN_USER.phone})`;

  initMap();
  setTimeout(() => map && map.invalidateSize(), 50);
  refreshAll();
  if (pollTimer) clearInterval(pollTimer);
  pollTimer = setInterval(refreshAll, 5000); // Live polling every 5 seconds
}

function initMap() {
  if (map) return;
  // Default center: India (auto-fits when hotspots/SOS load)
  map = L.map("hotspotMap").setView([20.5937, 78.9629], 5);
  L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", {
    attribution: "&copy; OpenStreetMap contributors",
  }).addTo(map);
  mapLayerGroup = L.layerGroup().addTo(map);
}

async function refreshAll() {
  try {
    const [statsData, incidentsData, hotspotsData] = await Promise.all([
      apiFetch("/api/admin/stats"),
      apiFetch("/api/admin/incidents?limit=150"),
      apiFetch("/api/admin/hotspots?days=30"),
    ]);

    allIncidents = incidentsData.incidents || [];
    renderKPIs(statsData);
    renderIncidentList();
    renderMap(hotspotsData.hotspots || [], allIncidents);
    renderCharts(statsData);

    liveIndicator.classList.remove("offline");
    liveIndicator.textContent = `LIVE POLLING (5s) · ${new Date().toLocaleTimeString()}`;
  } catch (err) {
    console.error("Dashboard sync error:", err.message);
    liveIndicator.classList.add("offline");
    liveIndicator.textContent = "DISCONNECTED — RETRYING";
  }
}

function renderKPIs(stats) {
  const activeSos = allIncidents.filter((i) => i.kind === "sos" && i.status === "active").length;
  document.getElementById("kpiActiveSos").textContent = activeSos;
  document.getElementById("kpiTotal").textContent = stats.total || 0;
  document.getElementById("kpiLast24").textContent = stats.last_24h || 0;

  const sosCount = (stats.by_kind && stats.by_kind.sos) || 0;
  const repCount = (stats.by_kind && stats.by_kind.report) || 0;
  document.getElementById("kpiSplit").textContent = `${sosCount} / ${repCount}`;
}

function renderIncidentList() {
  const container = document.getElementById("incidentList");
  let filtered = allIncidents;

  if (currentFilter === "active_sos") {
    filtered = allIncidents.filter((i) => i.kind === "sos" && i.status === "active");
  } else if (currentFilter === "sos") {
    filtered = allIncidents.filter((i) => i.kind === "sos");
  } else if (currentFilter === "report") {
    filtered = allIncidents.filter((i) => i.kind === "report");
  } else if (currentFilter === "battery") {
    filtered = allIncidents.filter((i) => i.kind === "battery");
  }

  if (!filtered.length) {
    container.innerHTML = `<p class="muted center-text">No incidents match this filter.</p>`;
    return;
  }

  container.innerHTML = filtered
    .map((inc) => {
      const isSos = inc.kind === "sos";
      const isBattery = inc.kind === "battery";
      const isActive = inc.status === "active";

      const badgeClass = isSos ? "badge-sos" : isBattery ? "badge-battery" : "badge-report";
      const badgeLabel = isSos ? "SOS ALERT" : isBattery ? "LOW BATTERY" : "ANONYMOUS REPORT";

      const userName = inc.user ? esc(inc.user.name) : "User";
      const userPhone = inc.user ? esc(inc.user.phone) : "N/A";
      const title = isSos
        ? `${userName} (${userPhone})`
        : isBattery
          ? `${userName} (${userPhone}) — Low battery (${inc.battery_level ?? "?"}%)`
          : `Anonymous Report — ${esc((inc.category || "other").replace("_", " ").toUpperCase())}`;

      const timeStr = new Date(inc.created_at).toLocaleString();
      const locStr = inc.latitude != null ? `${inc.latitude.toFixed(4)}, ${inc.longitude.toFixed(4)}` : "No GPS";

      return `
        <div class="incident-card ${isSos && isActive ? "sos-active" : ""}" onclick="openIncidentDetail('${esc(inc.id)}', '${esc(inc.kind)}')">
          <div class="card-top">
            <span class="badge ${badgeClass}">${badgeLabel}</span>
            <span class="badge ${isActive ? "badge-active" : "badge-closed"}">${esc(inc.status)}</span>
          </div>
          <div class="card-title">${title}</div>
          ${inc.description ? `<p class="muted">${esc(inc.description)}</p>` : ""}
          <div class="card-meta">
            <span>📍 ${esc(locStr)}</span>
            ${(isSos || isBattery) && inc.battery_level != null ? `<span>🔋 ${inc.battery_level}%</span>` : ""}
            ${isSos && inc.trigger ? `<span>⚡ ${esc(inc.trigger)}</span>` : ""}
            <span>🕒 ${esc(timeStr)}</span>
          </div>
        </div>
      `;
    })
    .join("");
}

function renderMap(hotspots, incidents) {
  if (!mapLayerGroup) return;
  mapLayerGroup.clearLayers();
  const bounds = [];

  // 1. Plot Hotspot Clusters
  hotspots.forEach((h) => {
    const color = h.risk_level === "high" ? "#ef4444" : h.risk_level === "medium" ? "#f59e0b" : "#38bdf8";
    const radius = h.risk_level === "high" ? 260 : h.risk_level === "medium" ? 180 : 120;

    L.circle([h.latitude, h.longitude], {
      color,
      fillColor: color,
      fillOpacity: 0.35,
      radius,
    })
      .bindPopup(
        `<b>Hotspot (${esc(h.risk_level.toUpperCase())} RISK)</b><br/>
         Incidents: ${h.incident_count}<br/>
         Peak Hour: ${h.peak_hour}:00`
      )
      .addTo(mapLayerGroup);

    bounds.push([h.latitude, h.longitude]);
  });

  // 2. Plot Active SOS Pins
  incidents
    .filter((i) => i.kind === "sos" && i.status === "active" && i.latitude != null)
    .forEach((sos) => {
      L.circleMarker([sos.latitude, sos.longitude], {
        radius: 9,
        color: "#ffffff",
        weight: 2,
        fillColor: "#e11d48",
        fillOpacity: 1,
      })
        .bindPopup(
          `<b>🚨 ACTIVE SOS</b><br/>
           User: ${esc(sos.user ? sos.user.name : "Unknown")}<br/>
           Phone: ${esc(sos.user ? sos.user.phone : "N/A")}`
        )
        .addTo(mapLayerGroup);

      bounds.push([sos.latitude, sos.longitude]);
    });

  lastBounds = bounds;
  if (!mapFittedOnce && bounds.length > 0) {
    mapFittedOnce = true;
    map.fitBounds(bounds, { padding: [35, 35], maxZoom: 15 });
  }
}

function renderCharts(stats) {
  // Category Chart
  const catObj = stats.by_category || {};
  const catLabels = Object.keys(catObj);
  const catValues = Object.values(catObj);

  const catCtx = document.getElementById("categoryChart").getContext("2d");
  if (categoryChart) categoryChart.destroy();
  categoryChart = new Chart(catCtx, {
    type: "doughnut",
    data: {
      labels: catLabels.length ? catLabels : ["No Reports Yet"],
      datasets: [{
        data: catValues.length ? catValues : [1],
        backgroundColor: ["#e11d48", "#f59e0b", "#38bdf8", "#10b981", "#a855f7", "#64748b"],
        borderWidth: 0,
      }],
    },
    options: { plugins: { legend: { labels: { color: "#cbd5e1", font: { size: 11 } } } } },
  });

  // Hourly Chart
  const hourObj = stats.by_hour || {};
  const hours = Array.from({ length: 24 }, (_, h) => `${h}:00`);
  const hourCounts = Array.from({ length: 24 }, (_, h) => hourObj[String(h)] || 0);

  const hourCtx = document.getElementById("hourlyChart").getContext("2d");
  if (hourlyChart) hourlyChart.destroy();
  hourlyChart = new Chart(hourCtx, {
    type: "bar",
    data: {
      labels: hours,
      datasets: [{
        label: "Incidents",
        data: hourCounts,
        backgroundColor: "#e11d48",
        borderRadius: 4,
      }],
    },
    options: {
      scales: {
        x: { ticks: { color: "#94a3b8", maxRotation: 0, autoSkip: true, maxTicksLimit: 8 } },
        y: { ticks: { color: "#94a3b8", stepSize: 1 }, beginAtZero: true },
      },
      plugins: { legend: { display: false } },
    },
  });
}

// Modal for Full SOS Trail & Resolve Action
async function openIncidentDetail(id, kind) {
  const modal = document.getElementById("detailModal");
  const body = document.getElementById("modalBody");
  const actions = document.getElementById("modalActions");
  modal.classList.remove("hidden");
  actions.innerHTML = "";

  if (kind === "report") {
    const rep = allIncidents.find((i) => i.id === id);
    if (!rep) {
      body.innerHTML = `<div class="error-box">Report details unavailable.</div>`;
      return;
    }
    document.getElementById("modalTitle").textContent = "Anonymous Report Details";
    body.innerHTML = `
      <div class="detail-box">
        <p><b>Category:</b> ${esc(rep.category)}</p>
        <p><b>Description:</b> ${esc(rep.description || "None provided")}</p>
        <p><b>Location:</b> ${rep.latitude}, ${rep.longitude}</p>
        <p><b>Submitted At:</b> ${esc(new Date(rep.created_at).toLocaleString())}</p>
        <p class="muted" style="margin-top:6px;">🔒 Identity is strictly anonymous (no user_id stored).</p>
      </div>
    `;
    return;
  }

  if (kind === "battery") {
    const notice = allIncidents.find((i) => i.id === id);
    if (!notice) {
      body.innerHTML = `<div class="error-box">Low-battery notice unavailable.</div>`;
      return;
    }
    const locText = notice.latitude != null
      ? `${notice.latitude}, ${notice.longitude} — <a href="https://www.google.com/maps?q=${notice.latitude},${notice.longitude}" target="_blank" style="color:#38bdf8;">Open in Google Maps</a>`
      : "Not available";
    document.getElementById("modalTitle").textContent = "Low Battery Pre-Alert Notice";
    body.innerHTML = `
      <div class="detail-box">
        <p><b>User:</b> ${esc(notice.user ? notice.user.name : "Unknown")} (${esc(notice.user ? notice.user.phone : "N/A")})</p>
        <p><b>Battery Level:</b> ${notice.battery_level ?? "N/A"}%</p>
        <p><b>Last Known GPS:</b> ${locText}</p>
        <p><b>Recorded At:</b> ${esc(new Date(notice.created_at).toLocaleString())}</p>
        <p class="muted" style="margin-top:6px;">Informational low-battery notice (not an emergency SOS).</p>
      </div>
    `;
    return;
  }

  document.getElementById("modalTitle").textContent = "SOS Live Tracking & Alert Logs";
  body.innerHTML = `<p class="muted">Fetching live pings and guardian alert logs...</p>`;

  try {
    const data = await apiFetch(`/api/sos/${id}`);
    const sos = data.incident;
    const hasCoords = sos.latitude != null && sos.longitude != null;
    const mapLink = hasCoords
      ? `https://www.google.com/maps?q=${sos.latitude},${sos.longitude}`
      : null;

    body.innerHTML = `
      <div class="detail-box">
        <p><b>Victim Name:</b> ${esc(sos.user ? sos.user.name : "Unknown")} (${esc(sos.user ? sos.user.phone : "")})</p>
        <p><b>Status:</b> ${esc(sos.status.toUpperCase())} | <b>Trigger:</b> ${esc(sos.trigger || "button")} | <b>Battery:</b> ${sos.battery_level ?? "N/A"}%</p>
        <p><b>Latest GPS:</b> ${hasCoords ? `${sos.latitude}, ${sos.longitude}` : "Not available"} ${mapLink ? `— <a href="${mapLink}" target="_blank" style="color:#38bdf8;">Open in Google Maps</a>` : ""}</p>
      </div>

      <div class="detail-box">
        <b>Live Location Pings (${(sos.pings || []).length}):</b>
        ${(sos.pings || []).length
          ? sos.pings.map((p) => `<div class="muted">• ${p.latitude.toFixed(5)}, ${p.longitude.toFixed(5)} at ${esc(new Date(p.recorded_at).toLocaleTimeString())}</div>`).join("")
          : `<p class="muted">No additional tracking pings recorded yet.</p>`}
      </div>

      <div class="detail-box">
        <b>Guardian Alert Logs (${(sos.alerts || []).length}):</b>
        ${(sos.alerts || []).length
          ? sos.alerts.map((a) => {
              const target = a.recipient || (a.channel === "dashboard" ? "Dashboard" : "Guardian");
              const detail = a.detail ? ` (${esc(a.detail)})` : "";
              return `<div class="muted">• ${esc(a.channel.toUpperCase())} to ${esc(target)} — <b>${esc(a.status)}</b>${detail}</div>`;
            }).join("")
          : `<p class="muted">No alert logs found.</p>`}
      </div>
    `;

    if (sos.status === "active") {
      const resolveBtn = document.createElement("button");
      resolveBtn.className = "btn-success";
      resolveBtn.textContent = "Mark SOS as Resolved";
      resolveBtn.onclick = async () => {
        resolveBtn.disabled = true;
        resolveBtn.textContent = "Resolving...";
        try {
          await apiFetch(`/api/sos/${id}/resolve`, {
            method: "POST",
            body: JSON.stringify({ status: "resolved" }),
          });
          modal.classList.add("hidden");
          refreshAll();
        } catch (err) {
          resolveBtn.disabled = false;
          resolveBtn.textContent = "Mark SOS as Resolved";
          body.insertAdjacentHTML("beforeend", `<div class="error-box">${esc(err.message)}</div>`);
        }
      };
      actions.appendChild(resolveBtn);
    }
  } catch (err) {
    body.innerHTML = `<div class="error-box">${esc(err.message)}</div>`;
  }
}

document.getElementById("closeModalBtn").addEventListener("click", () => {
  document.getElementById("detailModal").classList.add("hidden");
});

// Auto-resume session if already logged in
if (TOKEN && ADMIN_USER && ADMIN_USER.role === "admin") {
  startDashboard();
}
