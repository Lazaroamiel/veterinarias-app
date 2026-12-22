"""Integration tests of the ASP.NET API with a local, deterministic Auth provider.
No Supabase credentials required. Not a substitute for end-to-end testing with Supabase.
"""
import contextlib
import json
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

KEY = "sb_publishable_test_only"
USER_ID = "12345678-1234-1234-1234-123456789012"
ROOT = Path(__file__).resolve().parents[1]
DLL = ROOT / "backend/Veterinarias.Api/bin/Release/net10.0/Veterinarias.Api.dll"

class FakeSupabase(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass
    def do_GET(self):
        token = self.headers.get("Authorization", "").removeprefix("Bearer ")
        users = {
            "client": {"app_metadata": {}, "user_metadata": {"role": "superadmin"}},
            "admin": {"app_metadata": {"role": "admin"}},
            "superadmin": {"app_metadata": {"role": "superadmin"}},
            "unknown": {"app_metadata": {"role": "owner"}},
            "bad-id": {"app_metadata": {"role": "superadmin"}, "id": "not-a-uuid"},
        }
        if self.path != "/auth/v1/user" or self.headers.get("apikey") != KEY or token not in users:
            self.send_response(401)
            self.end_headers()
            return
        data = json.dumps({"id": USER_ID, "email": "test@example.invalid", **users[token]}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

def request(base, path, token=None):
    headers = {"X-Role": "superadmin"} # forged role header must have no effect
    if token:
        headers["Authorization"] = "Bearer " + token
    req = urllib.request.Request(base + path, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=5) as r:
            return r.status, json.loads(r.read()), r.headers
    except urllib.error.HTTPError as e:
        return e.code, None, e.headers

@contextlib.contextmanager
def api(auth_url, key):
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    base = f"http://127.0.0.1:{port}"
    env = {**os.environ, "ASPNETCORE_ENVIRONMENT": "Development", "ASPNETCORE_URLS": base,
           "Supabase__Url": auth_url, "Supabase__PublishableKey": key}
    with tempfile.TemporaryFile() as log:
        proc = subprocess.Popen(["dotnet", str(DLL)], cwd=DLL.parent, env=env, stdout=log, stderr=subprocess.STDOUT)
        try:
            for _ in range(100):
                if proc.poll() is not None:
                    log.seek(0)
                    raise RuntimeError(log.read().decode())
                try:
                    if request(base, "/health")[0] == 200:
                        break
                except OSError:
                    time.sleep(.1)
            else:
                log.seek(0)
                raise RuntimeError("API failed to start: " + log.read().decode())
            yield base
        finally:
            proc.terminate()
            proc.wait(timeout=10)

def main():
    server = ThreadingHTTPServer(("127.0.0.1", 0), FakeSupabase)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    auth_url = f"http://127.0.0.1:{server.server_address[1]}"
    try:
        with api(auth_url, KEY) as base:
            status, config, headers = request(base, "/api/config")
            assert status == 200 and config == {"url": auth_url, "publishableKey": KEY}
            assert headers["Cache-Control"] == "no-store"
            paths = ["/api/me", "/api/admin/access", "/api/client/access", "/api/superadmin/access"]
            for token in [None, "invalid", "bad-id"]:
                for path in paths:
                    assert request(base, path, token)[0] == 401, (token, path)
            for token, role in [("client", "client"), ("admin", "admin"), ("superadmin", "superadmin"), ("unknown", "client")]:
                status, profile, headers = request(base, "/api/me", token)
                assert status == 200 and profile == {"id": USER_ID, "email": "test@example.invalid", "role": role}
                assert headers["Cache-Control"] == "no-store"
                for target in ("client", "admin", "superadmin"):
                    actual = request(base, f"/api/{target}/access", token)[0]
                    assert actual == (200 if target == role else 403), (token, target, actual)
        with api(auth_url, "sb_secret_must_not_be_exposed") as base:
            assert request(base, "/api/config")[0] == 503
            assert request(base, "/api/me", "admin")[0] == 401
        print("PASS: 3 roles, 401/403, forged user metadata, unknown role, bad identity, no private key exposure.")
    finally:
        server.shutdown()
        server.server_close()

if __name__ == "__main__":
    main()
