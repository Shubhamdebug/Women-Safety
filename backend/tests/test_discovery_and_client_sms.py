import socket
import struct
import tempfile

import pytest
from werkzeug.security import generate_password_hash

from app import create_app
from discovery import (
    QCLASS_IN,
    QTYPE_A,
    QTYPE_PTR,
    build_mdns_response,
    encode_dns_name,
    parse_dns_questions,
    pick_best_ip_for_peer,
)
from extensions import db
from models import AlertLog, User


@pytest.fixture()
def client():
    app = create_app(
        {
            "TESTING": True,
            "SQLALCHEMY_DATABASE_URI": "sqlite:///:memory:",
            "UPLOAD_FOLDER": tempfile.mkdtemp(),
            # Even if Twilio were configured, sms_handled_by_client=True must skip it.
            "TWILIO_ACCOUNT_SID": "AC_FAKE",
            "TWILIO_AUTH_TOKEN": "AUTH_FAKE",
            "TWILIO_FROM_NUMBER": "+15550000000",
        }
    )
    with app.app_context():
        db.session.add(
            User(
                name="Admin",
                phone="9000000000",
                password_hash=generate_password_hash("admin123"),
                role="admin",
            )
        )
        db.session.commit()
    with app.test_client() as c:
        c.app = app
        yield c


def _register(client, phone="9876543210", name="Asha"):
    r = client.post(
        "/api/auth/register",
        json={"name": name, "phone": phone, "password": "secret123"},
    )
    assert r.status_code == 201
    return {"Authorization": f"Bearer {r.get_json()['token']}"}


def test_discover_endpoint_returns_service_metadata(client):
    r = client.get("/api/discover")
    assert r.status_code == 200
    data = r.get_json()
    assert data["service"] == "kavach"
    assert data["status"] == "ok"
    assert data["hostname"] == "kavach.local"
    assert isinstance(data["port"], int)


def test_sos_with_client_sms_skips_server_sms_and_records_logs(client, capsys):
    h = _register(client)
    g1 = client.post(
        "/api/guardians",
        json={"name": "Mom", "phone": "+919822222222"},
        headers=h,
    ).get_json()["guardian"]
    g2 = client.post(
        "/api/guardians",
        json={"name": "Sister", "phone": "9833333333"},
        headers=h,
    ).get_json()["guardian"]

    r = client.post(
        "/api/sos",
        json={
            "latitude": 16.70,
            "longitude": 74.24,
            "trigger": "button",
            "sms_handled_by_client": True,
            "client_alerts": [
                {
                    "guardian_id": g1["id"],
                    "phone": "+919822222222",
                    "status": "sent",
                    "detail": "delivered via SIM",
                },
                {
                    "phone": "9833333333",
                    "status": "failed",
                    "detail": "no cellular signal",
                },
            ],
        },
        headers=h,
    )
    assert r.status_code == 201
    out = capsys.readouterr().out
    assert "[SIMULATED SMS]" not in out

    alerts = r.get_json()["alerts"]
    sms_alerts = [a for a in alerts if a["channel"] == "sms"]
    assert len(sms_alerts) == 2
    assert sms_alerts[0]["status"] == "sent"
    assert "host phone: delivered via SIM" in sms_alerts[0]["detail"]
    assert sms_alerts[1]["status"] == "failed"
    assert "host phone: no cellular signal" in sms_alerts[1]["detail"]

    with client.app.app_context():
        logs = AlertLog.query.filter_by(channel="sms").order_by(AlertLog.id).all()
        assert [l.status for l in logs] == ["sent", "failed"]
        assert [l.to_dict()["recipient"] for l in logs] == ["Mom", "Sister"]


def test_dashboard_static_routes_serve_admin_ui(client):
    r = client.get("/dashboard/")
    assert r.status_code == 200
    assert b"SafeHer" in r.data
    js = client.get("/dashboard/app.js")
    assert js.status_code == 200
    assert b"openIncidentDetail" in js.data


def test_battery_prealert_with_client_sms_skips_server_sms(client, capsys):
    h = _register(client)
    g = client.post(
        "/api/guardians",
        json={"name": "Mom", "phone": "9822222222"},
        headers=h,
    ).get_json()["guardian"]

    r = client.post(
        "/api/prealert/battery",
        json={
            "battery_level": 12,
            "latitude": 16.70,
            "longitude": 74.24,
            "sms_handled_by_client": True,
            "client_alerts": [
                {
                    "guardian_id": g["id"],
                    "phone": "9822222222",
                    "status": "sent",
                    "detail": "sent from Android",
                }
            ],
        },
        headers=h,
    )
    assert r.status_code == 201
    assert "[SIMULATED SMS]" not in capsys.readouterr().out
    sms_alerts = [a for a in r.get_json()["alerts"] if a["channel"] == "sms"]
    assert len(sms_alerts) == 1
    assert sms_alerts[0]["status"] == "sent"


def test_mdns_query_parsing_and_a_record_response():
    qname = encode_dns_name("kavach.local")
    query = struct.pack("!HHHHHH", 0x1234, 0x0000, 1, 0, 0, 0) + qname + struct.pack("!HH", QTYPE_A, QCLASS_IN)
    tx_id, _flags, questions = parse_dns_questions(query)
    assert tx_id == 0x1234
    assert questions == [("kavach.local.", QTYPE_A, QCLASS_IN)]

    resp = build_mdns_response(
        tx_id=tx_id,
        questions=questions,
        ip="192.168.43.15",
        http_port=5000,
        hostname="kavach.local",
    )
    assert resp is not None
    r_tx, r_flags, r_qd, r_an, _r_ns, _r_ar = struct.unpack("!HHHHHH", resp[:12])
    assert r_tx == 0x1234
    assert r_flags == 0x8400
    assert r_qd == 0 and r_an == 1
    assert socket.inet_aton("192.168.43.15") in resp


def test_mdns_ptr_response_includes_srv_txt_and_a():
    qname = encode_dns_name("_kavach._tcp.local")
    query = struct.pack("!HHHHHH", 0, 0x0000, 1, 0, 0, 0) + qname + struct.pack("!HH", QTYPE_PTR, QCLASS_IN)
    _, _, questions = parse_dns_questions(query)
    resp = build_mdns_response(
        tx_id=0,
        questions=questions,
        ip="192.168.1.42",
        http_port=5000,
    )
    assert resp is not None
    _, _, _, r_an, _, r_ar = struct.unpack("!HHHHHH", resp[:12])
    assert r_an == 1
    assert r_ar == 3
    assert socket.inet_aton("192.168.1.42") in resp


def test_pick_best_ip_matches_peer_subnet():
    interfaces = [
        ("192.168.56.1", "255.255.255.0"),  # VirtualBox
        ("192.168.43.25", "255.255.255.0"),  # Android mobile hotspot
        ("192.168.1.10", "255.255.255.0"),  # Home Wi-Fi
    ]
    assert pick_best_ip_for_peer("192.168.43.1", interfaces) == "192.168.43.25"
    assert pick_best_ip_for_peer("192.168.1.88", interfaces) == "192.168.1.10"
