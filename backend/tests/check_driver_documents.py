import base64
import json
import secrets
from pathlib import Path
from urllib.request import Request, urlopen
from urllib.error import HTTPError
from auth import connect_db, token_digest

base = "http://127.0.0.1:8000"
created, tokens = [], []
png = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwC"
    "AAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII="
)
session = json.loads(Path("/tmp/aman-admin-session.json").read_text())
admin = session.get("access_token") or session.get("token")

def call(method, path, token, data=None, mime=None):
    headers = {"Authorization": "Bearer " + token}
    if mime:
        headers["Content-Type"] = mime
    req = Request(base + path, data=data, headers=headers, method=method)
    try:
        with urlopen(req, timeout=15) as r:
            return r.status, r.read()
    except HTTPError as e:
        return e.code, e.read()

def check(label, condition):
    if not condition:
        raise AssertionError(label)
    print(label + ": PASS")

try:
    with connect_db() as conn:
        with conn.cursor() as cur:
            for _ in range(2):
                phone = "+923" + str(secrets.randbelow(10**9)).zfill(9)
                token = secrets.token_urlsafe(32)
                cur.execute(
                    "INSERT INTO users (phone) VALUES (%s) RETURNING id",
                    (phone,)
                )
                uid = cur.fetchone()[0]
                created.append(uid)
                tokens.append(token)
                cur.execute(
                    "INSERT INTO user_roles (user_id,role) VALUES (%s,'driver')",
                    (uid,)
                )
                cur.execute(
                    "INSERT INTO driver_profiles "
                    "(user_id,role,approval_status) "
                    "VALUES (%s,'driver','pending')", (uid,)
                )
                cur.execute(
                    "INSERT INTO auth_sessions "
                    "(token_hash,user_id,expires_at) "
                    "VALUES (%s,%s,NOW()+INTERVAL '10 minutes')",
                    (token_digest(token), uid)
                )
        conn.commit()

    status, body = call("GET", "/driver/application", tokens[0])
    check("Driver application", status == 200)
    path = "/driver/documents/cnic_front"
    status, body = call("PUT", path, tokens[0], png, "image/png")
    check("PNG upload", status in (200, 201))
    status, body = call("GET", path, tokens[0])
    check("Owner download", status == 200 and body == png)
    status, body = call("GET", path, tokens[1])
    check("Other driver blocked", status in (403, 404))
    status, body = call(
        "GET", f"/admin/drivers/{created[0]}/documents/cnic_front", admin
    )
    check("Admin download", status == 200 and body == png)
    status, body = call("PUT", path, tokens[0], b"invalid", "image/png")
    check("Invalid image rejected", status in (400, 415, 422))
    status, body = call("GET", path, tokens[0])
    check("Original document preserved", status == 200 and body == png)
except Exception as e:
    print("TEST STOPPED:", type(e).__name__, str(e))
    raise
finally:
    if created:
        with connect_db() as conn:
            with conn.cursor() as cur:
                for uid in created:
                    for table in (
                        "auth_sessions", "driver_documents",
                        "driver_applications", "driver_profiles", "user_roles"
                    ):
                        cur.execute(
                            "DELETE FROM " + table + " WHERE user_id=%s", (
                            uid,
                        )
                        )
                    cur.execute("DELETE FROM users WHERE id=%s", (uid,))
            conn.commit()
        print("Temporary test records cleaned.")
