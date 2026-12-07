import os
from pathlib import Path

from flask import Flask, jsonify, redirect, send_from_directory
from flask_cors import CORS
from werkzeug.middleware.proxy_fix import ProxyFix

from config import Config
from extensions import db, limiter


def create_app(config_overrides=None):
    app = Flask(__name__)
    app.config.from_object(Config)
    if config_overrides:
        app.config.update(config_overrides)
    os.makedirs(app.config["UPLOAD_FOLDER"], exist_ok=True)

    CORS(app)  # lets the dashboard call this API from any origin
    app.wsgi_app = ProxyFix(app.wsgi_app, x_for=1, x_proto=1, x_host=1)
    db.init_app(app)
    limiter.init_app(app)

    from routes import admin, auth, guardians, prealert, reports, sos

    app.register_blueprint(auth.bp, url_prefix="/api/auth")
    app.register_blueprint(guardians.bp, url_prefix="/api/guardians")
    app.register_blueprint(sos.bp, url_prefix="/api/sos")
    app.register_blueprint(reports.bp, url_prefix="/api/reports")
    app.register_blueprint(prealert.bp, url_prefix="/api/prealert")
    app.register_blueprint(admin.bp, url_prefix="/api/admin")

    with app.app_context():
        import models  # noqa: F401  (makes sure all tables are known)

        db.create_all()
        # Old databases: let an SOS be saved without a location (see migrations.py).
        from migrations import allow_missing_incident_location

        if allow_missing_incident_location(db.engine):
            print("[migration] incidents.latitude/longitude are now optional")

        admin_phone = os.environ.get("ADMIN_PHONE", "").strip()
        admin_password = os.environ.get("ADMIN_PASSWORD", "")
        if not app.config.get("TESTING") and admin_phone and admin_password:
            from sqlalchemy.exc import IntegrityError
            from werkzeug.security import generate_password_hash
            from models import User

            existing_admin = User.query.filter_by(phone=admin_phone).first()
            if existing_admin is None:
                try:
                    db.session.add(
                        User(
                            name="Campus Admin",
                            phone=admin_phone,
                            password_hash=generate_password_hash(admin_password),
                            role="admin",
                        )
                    )
                    db.session.commit()
                    print(f"[seed] Created admin user {admin_phone}")
                except IntegrityError:
                    db.session.rollback()
            elif existing_admin.role != "admin":
                existing_admin.role = "admin"
                db.session.commit()

    @app.get("/api/health")
    def health():
        return jsonify({"status": "ok"})

    @app.get("/api/discover")
    def discover():
        return jsonify(
            {
                "service": "kavach",
                "status": "ok",
                "hostname": app.config.get("MDNS_HOSTNAME", "kavach.local"),
                "port": app.config.get("SERVER_PORT", 5000),
            }
        )

    dashboard_dir = Path(__file__).resolve().parent.parent / "admin_dashboard"

    @app.get("/dashboard")
    def dashboard_redirect():
        return redirect("/dashboard/")

    @app.get("/dashboard/")
    @app.get("/dashboard/<path:filename>")
    def serve_dashboard(filename="index.html"):
        if not dashboard_dir.is_dir():
            return jsonify({"error": "Dashboard assets not found."}), 404
        return send_from_directory(dashboard_dir, filename)

    @app.errorhandler(404)
    def not_found(_):
        return jsonify({"error": "Route not found."}), 404

    @app.errorhandler(405)
    def wrong_method(_):
        return jsonify({"error": "Method not allowed."}), 405

    @app.errorhandler(413)
    def too_big(_):
        return jsonify({"error": "File too large (max 5 MB)."}), 413

    @app.errorhandler(429)
    def rate_limited(_):
        return jsonify({"error": "Too many requests. Please try again later."}), 429

    @app.errorhandler(500)
    def server_error(_):
        return jsonify({"error": "Something went wrong on the server."}), 500

    return app


if __name__ == "__main__":
    # Debug mode is OFF by default for safety on shared Wi-Fi; set FLASK_DEBUG=true only locally if needed.
    debug_mode = os.environ.get("FLASK_DEBUG", "false").lower() == "true"
    flask_app = create_app()
    port = flask_app.config.get("SERVER_PORT", 5000)
    discovery_port = flask_app.config.get("DISCOVERY_PORT", 5001)
    mdns_hostname = flask_app.config.get("MDNS_HOSTNAME", "kavach.local")

    # Avoid binding discovery twice under Flask's debug reloader parent process.
    if not debug_mode or os.environ.get("WERKZEUG_RUN_MAIN") == "true":
        from discovery import DiscoveryService, print_startup_banner

        discovery = DiscoveryService(
            http_port=port,
            discovery_port=discovery_port,
            mdns_hostname=mdns_hostname,
        )
        discovery.start()
        print_startup_banner(http_port=port, mdns_hostname=mdns_hostname)

    flask_app.run(host="0.0.0.0", port=port, debug=debug_mode)