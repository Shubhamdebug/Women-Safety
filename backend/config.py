import os
import secrets
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent


def _database_url():
    raw = os.environ.get("DATABASE_URL", "").strip()
    if raw.startswith("postgres://"):
        return raw.replace("postgres://", "postgresql+psycopg://", 1)
    if raw.startswith("postgresql://"):
        return raw.replace("postgresql://", "postgresql+psycopg://", 1)
    return raw or f"sqlite:///{BASE_DIR / 'safeher.db'}"


class Config:
    # Uses SECRET_KEY from environment if set; otherwise generates a fresh secure random key at startup.
    SECRET_KEY = os.environ.get("SECRET_KEY") or secrets.token_hex(32)
    SQLALCHEMY_DATABASE_URI = _database_url()
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    JWT_EXPIRY_HOURS = 12
    UPLOAD_FOLDER = str(BASE_DIR / "uploads")
    MAX_CONTENT_LENGTH = 5 * 1024 * 1024  # 5 MB max upload
    MAX_GUARDIANS = 5

    # Optional Twilio (real SMS). If empty, alerts run in simulated mode unless
    # handled directly by the user's phone (`sms_handled_by_client: true`).
    TWILIO_ACCOUNT_SID = os.environ.get("TWILIO_ACCOUNT_SID", "")
    TWILIO_AUTH_TOKEN = os.environ.get("TWILIO_AUTH_TOKEN", "")
    TWILIO_FROM_NUMBER = os.environ.get("TWILIO_FROM_NUMBER", "")

    # Zero-config local discovery settings (mDNS + UDP broadcast).
    SERVER_PORT = int(os.environ.get("PORT", "5000"))
    DISCOVERY_PORT = int(os.environ.get("KAVACH_DISCOVERY_PORT", "5001"))
    MDNS_HOSTNAME = os.environ.get("KAVACH_MDNS_HOSTNAME", "kavach.local")