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

    from driver_documents import required_documents
    payload = json.loads('{"full_name":"Test Driver","date_of_birth":"1995-01-01","cnic_number":"1234512345671","cnic_lifetime":true,"cnic_expiry":null,"license_number":"TEST-12345","license_category":"Motorcycle","license_expiry":"2030-12-31","license_back_has_details":false,"registration_has_extra_pages":false,"vehicle_owned_by_driver":true,"vehicle_type":"bike","vehicle_registration_number":"TEST-1234","vehicle_make_model":"Test Motorcycle","vehicle_colour":"Black","city":"Test City"}')
    uid = created[0]
    driver = tokens[0]
    submit_path = "/driver/application/submit"
    with urlopen(base + "/openapi.json", timeout=10) as r:
        paths = json.load(r)["paths"]
    matches = [p for p in paths
               if p.endswith("/admin/drivers/{driver_id}/review")]
    if len(matches) != 1:
        raise AssertionError("Review route unclear")
    review_path = matches[0].replace("{driver_id}", str(uid))

    def submit():
        return call("POST", submit_path, driver,
                    json.dumps(payload).encode(), "application/json")

    def review(decision):
        data = {"decision": decision, "reason": "Test document review",
                "documents_reviewed": True}
        return call("POST", review_path, admin,
                    json.dumps(data).encode(), "application/json")

    status, body = submit()
    check("Missing documents blocked", status == 422)

    needed = required_documents(payload)
    for kind in sorted(needed):
        status, body = call(
            "PUT", "/driver/documents/" + kind, driver, png, "image/png"
        )
        if status not in (200, 201):
            raise AssertionError("Upload failed: " + kind)
    check("Required uploads", True)

    status, body = submit()
    check("Application submitted",
          status == 200 and json.loads(body)["status"] == "pending")

    status, body = review("rejected")
    check("Admin rejection", status == 200)

    status, body = call("GET", "/driver/application", driver)
    view = json.loads(body)
    check("Rejection reason visible",
          status == 200 and view["status"] == "rejected"
          and view["rejection_reason"] == "Test document review")

    status, body = call(
        "PUT", "/driver/documents/cnic_front", driver, png, "image/png"
    )
    check("Correction upload", status in (200, 201))

    status, body = review("approved")
    check("Unsubmitted correction blocked", status == 409)

    status, body = submit()
    check("Resubmission", status == 200)

    status, body = review("approved")
    check("Admin approval", status == 200)

    status, body = call("GET", "/driver/application", driver)
    view = json.loads(body)
    check("Approved application status",
          status == 200 and view["status"] == "approved")

    status, body = call(
        "PUT", "/driver/documents/cnic_front", driver, png, "image/png"
    )
    check("Approved documents locked", status in (403, 409))

    with connect_db() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT decision,application_revision "
                "FROM driver_review_audit WHERE driver_user_id::text=%s "
                "ORDER BY id", (str(uid),)
            )
            audit = cur.fetchall()
    check("Review revisions audited",
          len(audit) == 2 and audit[0][0] == "rejected"
          and audit[1] == ("approved", view["submitted_revision"])
          and audit[0][1] < audit[1][1])

except Exception as e:
    print("TEST STOPPED:", type(e).__name__, str(e))
    raise
finally:
    if created:
        with connect_db() as conn:
            with conn.cursor() as cur:
                for uid in created:
                    cur.execute(
                        "DELETE FROM driver_review_audit "
                        "WHERE driver_user_id::text=%s", (str(uid),)
                    )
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
