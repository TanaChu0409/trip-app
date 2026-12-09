"""Run the real Flutter Web app against a disposable loopback stack."""
from contextlib import contextmanager
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
import os
import secrets
import signal
import subprocess
import sys
from threading import Thread
from urllib.request import ProxyHandler, Request, build_opener

from .db_isolation import ROOT, command, isolated_db


@contextmanager
def local_web(directory):
    handler = partial(SimpleHTTPRequestHandler, directory=directory)
    with ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            yield f"http://localhost:{server.server_port}"
        finally:
            server.shutdown()
            thread.join()


def seed_account(api, admin_key):
    email = "trip-web-" + secrets.token_hex(5) + "@example.test"
    password = secrets.token_urlsafe(24)
    request = Request(
        api + "/auth/v1/admin/users",
        data=json.dumps({"email": email, "password": password, "email_confirm": True}).encode(),
        headers={
            "Authorization": f"Bearer {admin_key}",
            "apikey": admin_key,
            "Content-Type": "application/json",
        },
        method="POST",
    )
    direct = build_opener(ProxyHandler({}))
    with direct.open(request, timeout=20):
        return email, password


def main():
    with isolated_db(ROOT, web=True) as db:
        status = json.loads(db.supabase("status", "--output", "json", capture=True))
        api = f"http://127.0.0.1:{db.api_port}"
        if status["API_URL"] != api:
            raise RuntimeError("Supabase status did not match the disposable loopback address")

        owner_email, owner_password = seed_account(api, status["SERVICE_ROLE_KEY"])
        invitee_email, invitee_password = seed_account(api, status["SERVICE_ROLE_KEY"])
        # Supply only the anon key to Flutter; the local admin credential never
        # reaches the browser, build arguments or test artifacts.
        app = ROOT / "app"
        output = db.workdir / "web-build"
        command("flutter", "pub", "get", "--enforce-lockfile", env=db.env, cwd=app)
        with local_web(output) as web:
            command(
                "flutter", "build", "web", "--release", "--no-pub", "--no-web-resources-cdn",
                "--pwa-strategy=none", "--target=tool/web_e2e_main.dart", f"--output={output}",
                f"--dart-define=SUPABASE_URL={api}",
                f"--dart-define=SUPABASE_ANON_KEY={status['ANON_KEY']}",
                f"--dart-define=INVITE_BASE_URL={web}/",
                f"--dart-define=TRIP_E2E_OWNER_EMAIL={owner_email}",
                f"--dart-define=TRIP_E2E_OWNER_PASSWORD={owner_password}",
                f"--dart-define=TRIP_E2E_INVITEE_EMAIL={invitee_email}",
                f"--dart-define=TRIP_E2E_INVITEE_PASSWORD={invitee_password}",
                env=db.env, cwd=app,
            )
            command(
                "bash", str(ROOT / "harness" / "prepare_offline_web.sh"),
                str(output), env=db.env, cwd=ROOT,
            )
            env = dict(
                db.env, TRIP_E2E_WEB_URL=web, TRIP_E2E_API_URL=api,
                TRIP_E2E_ANON_KEY=status["ANON_KEY"],
            )
            command("npm", "test", env=env, cwd=ROOT / "harness" / "web")


if __name__ == "__main__":
    def terminate(_signum, _frame):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, terminate)
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(130)
    except (OSError, RuntimeError, subprocess.CalledProcessError, KeyError) as error:
        # Avoid showing build command arguments that contain fixture credentials.
        message = f"command exited {error.returncode}" if isinstance(error, subprocess.CalledProcessError) else str(error)
        sys.exit(f"Web E2E failed: {message}")
