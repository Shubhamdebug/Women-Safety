import uuid
from datetime import timedelta

from flask import Blueprint, g, jsonify, request

from alerts import dispatch_battery_prealert
from auth_utils import token_required
from extensions import db
from models import Incident
from utils import error, is_uuid, optional_coords, parse_ts, utcnow

bp = Blueprint("prealert", __name__)

# One battery notice per user per window. The phone already sends only one per
# low-battery episode; this stops a buggy or repeated client from texting guardians.
THROTTLE_MINUTES = 15


@bp.post("/battery")
@token_required()
def battery_prealert():
    """
    The phone calls this once when its battery drops below the threshold.
    It is saved as kind="battery" (never "sos"): it does not appear as an active
    emergency, tracking and resolve do not apply, and guardians get a NOTICE text.
    """
    user = g.current_user
    data = request.get_json(silent=True) or {}

    battery = data.get("battery_level")
    if isinstance(battery, bool) or not isinstance(battery, int) or not 0 <= battery <= 100:
        return error("battery_level is required: a whole number from 0 to 100.")

    ok, coords = optional_coords(data.get("latitude"), data.get("longitude"))
    if not ok:
        return error("Send both a valid latitude and longitude, or neither.")

    incident_id = data.get("id") or str(uuid.uuid4())
    if not is_uuid(incident_id):
        return error("'id' must be a UUID.")

    existing = db.session.get(Incident, incident_id)
    if existing is not None:
        if existing.user_id != user.id:
            return error("This id is already used.", 409)
        return jsonify({"incident": existing.to_dict(), "duplicate": True}), 200

    recent = (
        Incident.query.filter(
            Incident.user_id == user.id,
            Incident.kind == "battery",
            Incident.received_at >= utcnow() - timedelta(minutes=THROTTLE_MINUTES),
        )
        .order_by(Incident.received_at.desc())
        .first()
    )
    if recent is not None:
        return jsonify({"incident": recent.to_dict(), "throttled": True, "duplicate": False}), 200

    incident = Incident(
        id=incident_id,
        user_id=user.id,
        kind="battery",
        trigger="low_battery",
        latitude=coords[0] if coords else None,
        longitude=coords[1] if coords else None,
        battery_level=battery,
        status="notice",
        created_at=parse_ts(data.get("timestamp")) or utcnow(),
        received_at=utcnow(),
    )
    db.session.add(incident)
    db.session.commit()  # save first, then deliver (same rule as SOS)

    alerts = dispatch_battery_prealert(
        incident,
        user,
        sms_handled_by_client=bool(data.get("sms_handled_by_client", False)),
        client_alerts=data.get("client_alerts"),
    )
    return jsonify({"incident": incident.to_dict(), "alerts": alerts, "duplicate": False, "throttled": False}), 201
