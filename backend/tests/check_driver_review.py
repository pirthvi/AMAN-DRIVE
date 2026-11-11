import json, secrets
from pathlib import Path
from urllib.request import Request, urlopen
from urllib.error import HTTPError
from fastapi import HTTPException
from auth import connect_db, require_development
from auth import review_driver, DriverReviewRequest

require_development()
token = json.loads(Path("/tmp/aman-admin-session.json").read_text())["access_token"]
ids = []

def review(uid, decision):
    req = Request(
        f"http://127.0.0.1:8000/auth/admin/drivers/{uid}/review",
        data=json.dumps({
            "decision": decision,
            "reason": "Automated development test",
            "documents_reviewed": True
        }).encode(),
        headers={"Content-Type": "application/json",
                 "Authorization": "Bearer " + token},
        method="POST"
    )
    with urlopen(req, timeout=15) as r:
        return json.load(r)

try:
    with connect_db() as c:
        with c.cursor() as q:
            for _ in range(2):
                phone = f"+923000{secrets.randbelow(1000000):06d}"
                q.execute("INSERT INTO users (phone) VALUES (%s) RETURNING id", (phone,))
                uid = q.fetchone()[0]
                ids.append(uid)
                q.execute("INSERT INTO user_roles (user_id, role) VALUES (%s, 'driver')", (uid,))
                q.execute("INSERT INTO driver_profiles (user_id, role, approval_status) VALUES (%s, 'driver', 'pending')", (uid,))
        c.commit()

    for uid, decision in zip(ids, ("approved", "rejected")):
        assert review(uid, decision)["driver_approval"] == decision
        with connect_db() as c:
            with c.cursor() as q:
                q.execute("SELECT approval_status, reviewed_at FROM driver_profiles WHERE user_id=%s", (uid,))
                row = q.fetchone()
                assert row[0] == decision and row[1] is not None
                q.execute("SELECT reviewer_user_id, decision FROM driver_review_audit WHERE driver_user_id=%s", (str(uid),))
                assert q.fetchall() == [("3", decision)]

    try:
        review(ids[0], "rejected")
    except HTTPError as e:
        assert e.code == 409
    else:
        raise AssertionError("Duplicate review allowed")

    try:
        review_driver(str(ids[0]),
                      DriverReviewRequest(decision="rejected", reason="Permission test"),
                      reviewer={"user_id": 0})
    except HTTPException as e:
        assert e.status_code == 403
    else:
        raise AssertionError("Non-admin review allowed")

    with connect_db() as c:
        with c.cursor() as q:
            q.execute("SELECT count(*) FROM driver_review_audit WHERE driver_user_id=%s", (str(ids[0]),))
            assert q.fetchone()[0] == 1
except HTTPError as e:
    raise SystemExit(f"FAIL: Review HTTP {e.code}")
finally:
    with connect_db() as c:
        with c.cursor() as q:
            for uid in ids:
                q.execute("DELETE FROM driver_review_audit WHERE driver_user_id=%s", (str(uid),))
                q.execute("DELETE FROM driver_profiles WHERE user_id=%s", (uid,))
                q.execute("DELETE FROM user_roles WHERE user_id=%s", (uid,))
                q.execute("DELETE FROM users WHERE id=%s", (uid,))
        c.commit()

print("PASS: Approve, reject, audit, duplicate and non-admin checks.")
print("Temporary test records removed.")
