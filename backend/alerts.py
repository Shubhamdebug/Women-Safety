"""
Alert routing: when an SOS arrives, tell every guardian and log it for the dashboard.

Two modes:
  * SIMULATED (default): message is printed in the terminal and saved in alert_logs.
    Good for demos and testing, costs nothing.
  * TWILIO: real SMS. Turns on automatically if the TWILIO_* settings are filled in
    and the 'twilio' package is installed (pip install twilio).
"""
from flask import current_app

from extensions import db
from models import AlertLog


def build_message(user, incident):
    if incident.latitude is None or incident.longitude is None:
        link = "not available (the phone could not get a GPS fix)"
    else:
        link = f"https://maps.google.com/?q={incident.latitude},{incident.longitude}"
    battery = f" Battery: {incident.battery_level}%." if incident.battery_level is not None else ""
    return f"SafeHer ALERT: {user.name} may need help. Location: {link}.{battery}"


def _send_sms(phone, text):
    """Returns (status, detail)."""
    cfg = current_app.config
    if cfg["TWILIO_ACCOUNT_SID"] and cfg["TWILIO_AUTH_TOKEN"] and cfg["TWILIO_FROM_NUMBER"]:
        from twilio.rest import Client  # imported only when really needed

        client = Client(cfg["TWILIO_ACCOUNT_SID"], cfg["TWILIO_AUTH_TOKEN"])
        msg = client.messages.create(body=text, from_=cfg["TWILIO_FROM_NUMBER"], to=phone)
        return "sent", f"twilio sid {msg.sid}"

    print(f"[SIMULATED SMS] to {phone}: {text}")
    return "simulated", "twilio not configured"


def build_battery_message(user, incident):
    """A heads-up, not an emergency: the wording must never read like an SOS."""
    if incident.latitude is None or incident.longitude is None:
        link = "not available"
    else:
        link = f"https://maps.google.com/?q={incident.latitude},{incident.longitude}"
    return (
        f"SafeHer NOTICE: {user.name}'s phone battery is low ({incident.battery_level}%). "
        f"Last known location: {link}. This is not an emergency alert."
    )


def dispatch_sos(incident, user, *, sms_handled_by_client=False, client_alerts=None):
    """Alert all guardians about an SOS."""
    return _dispatch(
        incident,
        user,
        build_message(user, incident),
        sms_handled_by_client=sms_handled_by_client,
        client_alerts=client_alerts,
    )


def dispatch_battery_prealert(incident, user, *, sms_handled_by_client=False, client_alerts=None):
    """Tell all guardians the phone battery is low (not an SOS)."""
    return _dispatch(
        incident,
        user,
        build_battery_message(user, incident),
        sms_handled_by_client=sms_handled_by_client,
        client_alerts=client_alerts,
    )


def _match_client_alert(guardian, client_alerts):
    """Find the phone-reported SMS delivery record for [guardian], if provided."""
    if not isinstance(client_alerts, list):
        return None
    g_id = str(guardian.id)
    g_phone = "".join(ch for ch in (guardian.phone or "") if ch.isdigit())
    for item in client_alerts:
        if not isinstance(item, dict):
            continue
        if item.get("guardian_id") is not None and str(item.get("guardian_id")) == g_id:
            return item
        item_phone = "".join(ch for ch in str(item.get("phone") or "") if ch.isdigit())
        if g_phone and item_phone and g_phone == item_phone:
            return item
    return None


def _dispatch(incident, user, text, *, sms_handled_by_client=False, client_alerts=None):
    """
    Send or record one message per guardian. One failed SMS never stops the others,
    and a failure never undoes the saved incident (storage and delivery are separate).
    When [sms_handled_by_client] is True, the host phone sends the SMS directly and
    the server only records the audit logs without sending via Twilio/simulated mode.
    """
    results = []
    allowed_statuses = {"sent", "failed", "skipped"}

    for guardian in user.guardians:
        if sms_handled_by_client:
            reported = _match_client_alert(guardian, client_alerts)
            if reported is not None:
                raw_status = str(reported.get("status", "failed")).lower()
                status = raw_status if raw_status in allowed_statuses else "failed"
                detail_msg = str(reported.get("detail") or "sent from host phone")
                detail = f"host phone: {detail_msg}"[:250]
            else:
                status = "skipped"
                detail = "host phone handled SMS (no delivery report for guardian)"
        else:
            try:
                status, detail = _send_sms(guardian.phone, text)
            except Exception as exc:  # network down, bad number, etc.
                status, detail = "failed", str(exc)[:250]
        log = AlertLog(
            incident_id=incident.id,
            guardian_id=guardian.id,
            channel="sms",
            status=status,
            detail=detail,
        )
        db.session.add(log)
        results.append(
            {
                "guardian": guardian.name,
                "guardian_id": guardian.id,
                "channel": "sms",
                "status": status,
                "detail": detail,
            }
        )

    # The admin dashboard reads incidents directly, so this is just an audit entry.
    db.session.add(
        AlertLog(incident_id=incident.id, channel="dashboard", status="sent", detail="visible on dashboard")
    )
    results.append({"guardian": None, "channel": "dashboard", "status": "sent"})

    db.session.commit()
    return results
