# KAVACH (SafeHer) — Women Safety Platform

A full-stack women safety system built with **Flutter (Android)**, **Python / Flask**, **PostgreSQL / SQLite**, and a **web Admin Control Dashboard**.

- **Live Backend:** `https://kavach-backend-p284.onrender.com`
- **Admin Control Dashboard:** `https://kavach-backend-p284.onrender.com/dashboard/`
- **Android APK Releases:** [GitHub Releases](https://github.com/Shubhamdebug/Women-Safety/releases)

---

## Architecture & Repository Layout

```text
Women-Safety/
├── mobile_app/        # Flutter Android app (KAVACH)
├── backend/           # Flask REST API, PostgreSQL/SQLite models, mDNS/UDP discovery
├── admin_dashboard/   # Web control room (Leaflet hotspot map, Chart.js, live feed)
├── docs/              # Device testing checklist
└── render.yaml        # Render Blueprint (Web Service + Free Postgres)
```

---

## Key Features

### Mobile App (`mobile_app/`)
- **One-Tap & Shake-Triggered SOS:** Large SOS trigger on Home plus accelerometer shake detection with a 60-second cancellable countdown.
- **Host-Phone SMS Alerts:** Sends real SMS alerts directly from the phone's SIM via Android `SmsManager` (`MainActivity.kt`)—even when the phone has no internet—and syncs per-guardian delivery status (`client_alerts`) to the backend without duplicating SMS from the server.
- **Offline-Resilient SOS Queue:** Every SOS gets a client-side UUID v4 and is persisted in encrypted storage (`flutter_secure_storage`) until acknowledged by the server.
- **Live Location Sharing:** Foreground GPS tracking pings every ~30 seconds while an SOS is active.
- **Low-Battery Pre-Alert:** Sends an informational low-battery notice (not an SOS) once per low-battery episode via host-phone SMS and `/api/prealert/battery`.
- **Fake Call Deterrent:** Schedules a realistic incoming call using the phone's native ringtone and caller customization.
- **Safety Map & Anonymous Reporting:** OpenStreetMap view and unauthenticated anonymous hazard reporting (`POST /api/reports`, no `user_id` stored).
- **Cloud + Zero-Config Local Discovery:** Configured for the Render cloud URL out of the box, with automatic fallback/switching to local servers via mDNS (`kavach.local`), Android `NsdManager`, UDP broadcast (`:5001`), or custom URL in **Server connection** settings.

### Backend (`backend/`)
- **REST API (`/api/*`):** Auth (`/api/auth/*`), Guardians (`/api/guardians`), SOS & live pings (`/api/sos/*`), Battery Pre-Alerts (`/api/prealert/battery`), Anonymous Reports (`/api/reports`), Admin analytics (`/api/admin/*`), Health & Discovery (`/api/health`, `/api/discover`), and Dashboard static hosting (`/dashboard/`).
- **Production & Local Support:** Runs with Gunicorn + PostgreSQL (`psycopg` v3) on Render, or Flask + SQLite locally with zero-config mDNS (`224.0.0.251:5353`) and UDP (`5001`) discovery.

### Admin Control Dashboard (`admin_dashboard/`)
- **Live Monitoring:** Polls every 5 seconds with KPI cards, status filters (`All`, `Active SOS`, `All SOS`, `Reports`, `Low Battery`), and connection status indicator.
- **Crime & Safety Hotspot Map:** Leaflet map clustering 30-day incidents by risk level (`High`, `Medium`, `Low`) alongside active SOS markers.
- **Analytics & Audit Trail:** Category doughnut chart, IST hourly risk bar chart, live SOS ping history, guardian SMS delivery logs, and one-click **Mark SOS as Resolved**.

---

## Installing the Android App (Release APK)

1. Download `kavach-v1.0.0.apk` (or the latest release APK) from [GitHub Releases](https://github.com/Shubhamdebug/Women-Safety/releases).
2. Install it on your Android device (enable *Install unknown apps* if prompted).
3. Open **KAVACH**, register/log in, and grant **Location**, **Notifications**, and **SMS** permissions in **Permissions & setup** so SOS alerts can capture GPS and send SMS directly from your phone SIM.
4. Add up to 5 emergency guardians under **Contacts**.

> **Note on Render Free Tier:** The hosted backend on Render spins down after 15 minutes of inactivity. The first request after idle may take 30–50 seconds to wake up (the app uses a 55-second HTTPS timeout to accommodate this).

---

## Local Development & Self-Hosting

### 1. Backend (`backend/`)
```powershell
cd backend
pip install -r requirements.txt

# Seed an admin account for the dashboard (first time only)
python seed_admin.py 9999999999 admin123

# Run the backend locally (starts Flask on :5000 + mDNS/UDP discovery)
python app.py
```

Run backend tests:
```powershell
python -m pytest backend\tests
```

Open the local dashboard at `http://127.0.0.1:5000/dashboard/` (or `http://kavach.local:5000/dashboard/` from another device on the same LAN).

> **Windows Firewall (Local Wi-Fi / Mobile Hotspot):** Allow `python.exe` on both **Private** and **Public** networks for inbound **TCP 5000** and **UDP 5001, 5353** so phones on the same router or mobile hotspot can auto-discover the laptop server.

### 2. Mobile App (`mobile_app/`)
Run analyzer and unit tests:
```powershell
cd mobile_app
flutter analyze
flutter test
```

Build the release APK (uses `AppConfig.defaultProductionUrl` by default, or override with `--dart-define`):
```powershell
flutter build apk --release

# Optional: point a build at a specific local/custom server URL
flutter build apk --release --dart-define=API_BASE_URL=http://kavach.local:5000
```

Output APK: `mobile_app/build/app/outputs/flutter-apk/app-release.apk`

---

## Cloud Deployment (Render)

Deployment is defined in [render.yaml](render.yaml) (Python web service `kavach-backend` + PostgreSQL database `kavach-db`).

Using the [Render CLI](https://render.com/docs/cli):
```powershell
render login
render blueprints validate ./render.yaml
render ea blueprints create --repo https://github.com/Shubhamdebug/Women-Safety --branch main --name kavach
render ea blueprints approve <blueprint-id>
```

Important environment variables (managed in `render.yaml` / Render Dashboard):
- `DATABASE_URL` — PostgreSQL connection string (auto-normalized for `postgresql+psycopg://`)
- `SECRET_KEY` — JWT signing secret (`generateValue: true`)
- `ADMIN_PHONE` / `ADMIN_PASSWORD` — optional startup admin seed credentials

---

## Further Documentation
- Backend API reference & local walkthrough: [backend/README.md](backend/README.md)
- Device acceptance test checklist: [docs/MANUAL_DEVICE_TEST_CHECKLIST.md](docs/MANUAL_DEVICE_TEST_CHECKLIST.md)
