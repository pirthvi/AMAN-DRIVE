import hashlib
import hmac
import json
import logging
import os
import secrets
from urllib.error import URLError
from urllib.request import Request, urlopen

import psycopg
from fastapi import APIRouter, HTTPException
from psycopg.rows import dict_row
from pydantic import BaseModel, Field

router = APIRouter(prefix="/auth", tags=["Authentication"])
logger = logging.getLogger("uvicorn.error")


def connect_db():
    return psycopg.connect(
        host=os.getenv("POSTGRES_HOST", "db"),
        port=os.getenv("POSTGRES_PORT", "5432"),
        dbname=os.environ["POSTGRES_DB"],
        user=os.environ["POSTGRES_USER"],
        password=os.environ["POSTGRES_PASSWORD"],
        connect_timeout=5,
    )


def require_auth_mode():
    mode = os.getenv("AUTH_MODE")
    if mode not in ("development", "spext") or not os.getenv("AUTH_SECRET"):
        raise HTTPException(503, "SMS sign-in is not configured")
    return mode


def code_digest(phone, code, mode, *, deletion=False):
    purpose = "otp" if mode == "development" else "otp:spext"
    if deletion:
        purpose += ":deletion"
    return hmac.new(
        os.environ["AUTH_SECRET"].encode(),
        f"{purpose}:{phone}:{code}".encode(),
        hashlib.sha256,
    ).hexdigest()


def send_spext_otp(phone, code, api_key, key_field):
    request = Request(
        "https://api.veevotech.com/v3/sendsms",
        data=json.dumps({
            key_field: api_key,
            "receivernum": phone,
            "textmessage": f"Your AMAN DRIVE verification code is {code}. It expires in 3 minutes.",
            "sendernum": "Default",
        }).encode(),
        headers={"Content-Type": "application/json", "Accept": "application/json", "User-Agent": "AMAN-DRIVE/1.0"},
        method="POST",
    )
    try:
        with urlopen(request, timeout=8) as response:
            result = json.loads(response.read(65536))
    except Exception as exc:
        detail = str(exc)
        if hasattr(exc, "read"):
            try:
                detail = exc.read(2000).decode("utf-8", "replace")
            except Exception:
                pass
        detail = detail.replace(api_key, "[REDACTED]")
        raise HTTPException(502, f"SMS transport error ({type(exc).__name__}): {detail[:300]}") from None

    if not isinstance(result, dict) or result.get("STATUS") != "SUCCESSFUL":
        safe = {k: result[k] for k in ("STATUS", "ERROR_FILTER", "ERROR_CODE", "ERROR_DESCRIPTION") if isinstance(result, dict) and k in result}
        raise HTTPException(502, f"SMS provider rejected request: {json.dumps(safe)}")


class PhoneRequest(BaseModel):
    phone: str = Field(pattern=r"^\+923[0-9]{9}$")


@router.post("/request-otp")
def request_otp(body: PhoneRequest):
    return _request_otp(body)


@router.post("/account-deletion/request-code")
def request_deletion_code(body: PhoneRequest):
    _request_otp(body, deletion=True)
    return {"status": "accepted"}


def _request_otp(body, *, deletion=False):
    mode = require_auth_mode()
    if mode == "development" and body.phone != os.getenv("DEV_TEST_PHONE"):
        raise HTTPException(
            403, "Development mode accepts only the configured test number"
        )

    if mode == "spext":
        api_key = os.getenv("SPEXT_API_KEY", "").strip()
        key_field = os.getenv("SPEXT_API_KEY_FIELD", "hash").strip()
        if not api_key or key_field not in ("hash", "apikey"):
            raise HTTPException(503, "SMS sign-in is not configured")

    code = f"{secrets.randbelow(1000000):06d}"
    with connect_db() as conn:
        if deletion and not conn.execute(
            "SELECT 1 FROM users WHERE phone = %s", (body.phone,),
        ).fetchone():
            return
        row = conn.execute(
            """
            INSERT INTO otp_challenges
              (phone, code_hash, expires_at, resend_after)
            VALUES (%s, %s, NOW() + INTERVAL '3 minutes',
                    NOW() + INTERVAL '60 seconds')
            ON CONFLICT (phone) DO UPDATE SET
              code_hash = EXCLUDED.code_hash,
              expires_at = EXCLUDED.expires_at,
              resend_after = EXCLUDED.resend_after,
              failed_attempts = CASE
                WHEN otp_challenges.expires_at <= NOW() THEN 0
                ELSE otp_challenges.failed_attempts END,
              consumed_at = NULL,
              created_at = NOW()
            WHERE otp_challenges.resend_after <= NOW()
              AND (otp_challenges.failed_attempts < 5
                   OR otp_challenges.expires_at <= NOW())
            RETURNING phone
            """,
            (body.phone, code_digest(body.phone, code, mode, deletion=deletion)),
        ).fetchone()

        if row is None:
            if deletion:
                return
            raise HTTPException(
                429,
                "Please wait before requesting another code",
                headers={"Retry-After": "60"},
            )
        if mode == "spext":
            send_spext_otp(body.phone, code, api_key, key_field)

    if mode == "development":
        logger.warning("DEVELOPMENT TEST OTP: %s", code)
    return {
        "status": "sms_sent" if mode == "spext" else "development_code_generated",
        "expires_in": 180,
        "resend_after": 60,
        "sms_sent": mode == "spext",
    }

from typing import Literal

from fastapi import Depends
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer


class VerifyCodeRequest(PhoneRequest):
    code: str = Field(pattern=r"^[0-9]{6}$")


class VerifyRequest(VerifyCodeRequest):
    role: Literal["customer", "driver"]


def token_digest(token):
    value = f"spext:{token}" if os.getenv("AUTH_MODE") == "spext" else token
    return hashlib.sha256(value.encode()).hexdigest()


@router.post("/verify-otp")
def verify_otp(body: VerifyRequest):
    return _verify_otp(body)


@router.post("/account-deletion/submit")
def submit_web_deletion(body: VerifyCodeRequest):
    return _verify_otp(body, deletion=True)


def _verify_otp(body, *, deletion=False):
    mode = require_auth_mode()
    if mode == "development" and body.phone != os.getenv("DEV_TEST_PHONE"):
        raise HTTPException(403, "Use the configured development test number")

    result = None
    with connect_db() as conn:
        challenge = conn.execute(
            """
            SELECT code_hash, expires_at <= NOW(),
                   failed_attempts, consumed_at
            FROM otp_challenges WHERE phone = %s FOR UPDATE
            """,
            (body.phone,),
        ).fetchone()

        if (
            challenge is not None
            and not challenge[1]
            and challenge[2] < 5
            and challenge[3] is None
        ):
            if not hmac.compare_digest(
                challenge[0], code_digest(body.phone, body.code, mode, deletion=deletion)
            ):
                conn.execute(
                    """
                    UPDATE otp_challenges
                    SET failed_attempts = failed_attempts + 1
                    WHERE phone = %s
                    """,
                    (body.phone,),
                )
            else:
                conn.execute(
                    """
                    UPDATE otp_challenges SET consumed_at = NOW()
                    WHERE phone = %s
                    """,
                    (body.phone,),
                )
                if deletion:
                    account = conn.execute(
                        "SELECT id FROM users WHERE phone = %s FOR KEY SHARE",
                        (body.phone,),
                    ).fetchone()
                    if account is not None:
                        result = _record_deletion_request(conn, account[0])
                else:
                    user_id = conn.execute(
                        """
                        INSERT INTO users (phone, phone_verified_at)
                        VALUES (%s, NOW())
                        ON CONFLICT (phone) DO UPDATE
                        SET phone_verified_at = NOW()
                        RETURNING id
                        """,
                        (body.phone,),
                    ).fetchone()[0]
                    conn.execute(
                        """
                        INSERT INTO user_roles (user_id, role)
                        VALUES (%s, %s) ON CONFLICT DO NOTHING
                        """,
                        (user_id, body.role),
                    )
                    if body.role == "driver":
                        conn.execute(
                            """
                            INSERT INTO driver_profiles (user_id)
                            VALUES (%s) ON CONFLICT DO NOTHING
                            """,
                            (user_id,),
                        )
                    token = secrets.token_urlsafe(32)
                    conn.execute(
                        """
                        INSERT INTO auth_sessions
                          (token_hash, user_id, expires_at)
                        VALUES (%s, %s, NOW() + INTERVAL '24 hours')
                        """,
                        (token_digest(token), user_id),
                    )
                    result = {
                        "mode": mode,
                        "access_token": token,
                        "token_type": "bearer",
                        "expires_in": 86400,
                        "user_id": user_id,
                        "selected_role": body.role,
                    }

    if result is None:
        raise HTTPException(400, "Invalid, expired, or already used code")
    return result


bearer = HTTPBearer(auto_error=False)


def admin_token_hash(token):
    return hashlib.sha256(b"admin-session:" + token.encode()).digest()


def current_admin(credentials=Depends(bearer)):
    if credentials is None or len(credentials.credentials) > 128:
        raise HTTPException(401, "Admin sign-in required")
    with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
        cur.execute(
            """
            SELECT admin.user_id, admin.can_review_drivers, admin.can_manage_pricing
            FROM admin_sessions AS session
            JOIN admin_credentials AS admin ON admin.user_id = session.user_id
            WHERE session.token_hash = %s AND session.expires_at > now()
              AND admin.totp_nonce IS NOT NULL
            """,
            (admin_token_hash(credentials.credentials),),
        )
        admin = cur.fetchone()
    if admin is None:
        raise HTTPException(401, "Admin sign-in required")
    return admin


@router.get("/me")
def current_user(
    credentials: HTTPAuthorizationCredentials | None = Depends(bearer),
):
    mode = require_auth_mode()
    if credentials is None:
        raise HTTPException(
            401, "Sign in required",
            headers={"WWW-Authenticate": "Bearer"},
        )

    with connect_db() as conn:
        user = conn.execute(
            """
            SELECT u.id, u.phone
            FROM auth_sessions s JOIN users u ON u.id = s.user_id
            WHERE s.token_hash = %s AND s.expires_at > NOW()
              AND s.revoked_at IS NULL
            """,
            (token_digest(credentials.credentials),),
        ).fetchone()
        if user is None:
            raise HTTPException(
                401, "Invalid or expired session",
                headers={"WWW-Authenticate": "Bearer"},
            )
        roles = conn.execute(
            "SELECT role FROM user_roles WHERE user_id = %s ORDER BY role",
            (user[0],),
        ).fetchall()
        driver = conn.execute(
            "SELECT approval_status FROM driver_profiles WHERE user_id = %s",
            (user[0],),
        ).fetchone()

    return {
        "mode": mode,
        "user_id": user[0],
        "phone": user[1],
        "roles": [row[0] for row in roles],
        "driver_approval": driver[0] if driver else None,
    }


@router.post("/account-deletion-request")
def request_account_deletion(user=Depends(current_user)):
    with connect_db() as conn:
        return _record_deletion_request(conn, user["user_id"])


@router.get("/admin/account-deletion-requests")
def list_account_deletion_requests(user=Depends(current_admin)):
    if not user["can_review_drivers"]:
        raise HTTPException(403, "Admin access required")
    with connect_db() as conn:
        with conn.cursor(row_factory=dict_row) as cur:
            cur.execute(
                """
                SELECT request.user_id, request.requested_at,
                    EXISTS (
                        SELECT 1 FROM rides
                        WHERE ((
                            customer_user_id = request.user_id
                            AND status IN ('requested', 'accepted', 'in_progress')
                        ) OR (
                            driver_user_id = request.user_id
                            AND status IN ('accepted', 'in_progress')
                        ))
                        AND NOT EXISTS (
                            SELECT 1 FROM ride_negotiations AS negotiation
                            WHERE negotiation.ride_id = rides.id
                              AND rides.status = 'requested'
                              AND negotiation.expires_at <= clock_timestamp()
                        )
                    ) AS has_active_ride
                FROM account_deletion_requests AS request
                ORDER BY request.requested_at, request.user_id
                """
            )
            return cur.fetchall()


def _record_deletion_request(conn, user_id):
    conn.execute(
        """
        INSERT INTO account_deletion_requests (user_id)
        VALUES (%s)
        ON CONFLICT (user_id) DO NOTHING
        """,
        (user_id,),
    )
    requested_at, = conn.execute(
        "SELECT requested_at FROM account_deletion_requests WHERE user_id = %s",
        (user_id,),
    ).fetchone()
    return {"status": "pending", "requested_at": requested_at}


@router.post("/admin/account-deletion-requests/{user_id}/complete")
def complete_account_deletion(user_id: int, user=Depends(current_admin)):
    if not user["can_review_drivers"]:
        raise HTTPException(403, "Admin access required")

    with connect_db() as conn:
        # Serialize the ride check and cleanup against ride creation and updates.
        conn.execute("LOCK TABLE rides IN SHARE ROW EXCLUSIVE MODE")
        account = conn.execute(
            """
            SELECT users.phone
            FROM account_deletion_requests AS request
            JOIN users ON users.id = request.user_id
            WHERE request.user_id = %s
            FOR UPDATE OF users, request
            """,
            (user_id,),
        ).fetchone()
        if account is None:
            raise HTTPException(404, "Pending deletion request not found")

        if conn.execute(
            """
            SELECT 1 FROM rides
            WHERE (customer_user_id = %s OR driver_user_id = %s)
              AND status IN ('requested', 'accepted', 'in_progress')
              AND NOT EXISTS (
                  SELECT 1 FROM ride_negotiations AS negotiation
                  WHERE negotiation.ride_id = rides.id
                    AND rides.status = 'requested'
                    AND negotiation.expires_at <= clock_timestamp()
              )
            LIMIT 1
            """,
            (user_id, user_id),
        ).fetchone():
            raise HTTPException(409, "Resolve active rides before deleting this account")

        conn.execute(
            """
            DELETE FROM rides
            WHERE (customer_user_id = %s OR driver_user_id = %s)
              AND (status <> 'completed'
                   OR customer_user_id IS NULL OR driver_user_id IS NULL)
            """,
            (user_id, user_id),
        )
        conn.execute(
            """
            UPDATE ride_negotiations AS negotiation
            SET destination_latitude = NULL, destination_longitude = NULL
            FROM rides
            WHERE rides.id = negotiation.ride_id
              AND (rides.customer_user_id = %s OR rides.driver_user_id = %s)
            """,
            (user_id, user_id),
        )
        conn.execute(
            """
            UPDATE ride_destination_changes AS change
            SET original_dropoff = NULL, proposed_dropoff = NULL,
                latitude = NULL, longitude = NULL
            FROM rides
            WHERE rides.id = change.ride_id
              AND (rides.customer_user_id = %s OR rides.driver_user_id = %s)
            """,
            (user_id, user_id),
        )
        conn.execute(
            """
            UPDATE rides
            SET customer_user_id = NULLIF(customer_user_id, %s),
                driver_user_id = NULLIF(driver_user_id, %s),
                pickup = 'Pickup removed',
                dropoff = 'Drop-off removed',
                pickup_latitude = NULL,
                pickup_longitude = NULL
            WHERE status = 'completed'
              AND (customer_user_id = %s OR driver_user_id = %s)
            """,
            (user_id, user_id, user_id, user_id),
        )
        conn.execute("DELETE FROM otp_challenges WHERE phone = %s", (account[0],))
        conn.execute(
            "UPDATE ride_negotiations SET expires_at = LEAST(expires_at, clock_timestamp()) "
            "WHERE driver_user_id = %s",
            (user_id,),
        )
        conn.execute("DELETE FROM auth_sessions WHERE user_id = %s", (user_id,))
        conn.execute("DELETE FROM driver_profiles WHERE user_id = %s", (user_id,))
        conn.execute("DELETE FROM user_roles WHERE user_id = %s", (user_id,))
        conn.execute(
            "DELETE FROM driver_review_audit WHERE driver_user_id = %s",
            (str(user_id),),
        )
        conn.execute(
            "UPDATE driver_review_audit SET reviewer_user_id = 'deleted' "
            "WHERE reviewer_user_id = %s",
            (str(user_id),),
        )
        conn.execute("DELETE FROM users WHERE id = %s", (user_id,))
    return {"status": "completed"}


from fastapi import Depends as _aman_depends
from fastapi import HTTPException as _aman_http_error

def require_approved_driver(
    user: dict = _aman_depends(current_user),
):
    if "driver" not in user.get("roles", []):
        raise _aman_http_error(403, "Driver account required")
    if user.get("driver_approval") != "approved":
        raise _aman_http_error(403, "Driver approval required")
    return user


from typing import Literal as _ReviewLiteral
from pydantic import BaseModel as _ReviewModel
from pydantic import Field as _ReviewField

class DriverReviewRequest(_ReviewModel):
    decision: _ReviewLiteral["approved", "rejected"]
    reason: str = _ReviewField(min_length=3, max_length=500)
    documents_reviewed: bool = False
    expected_revision: int | None = _ReviewField(default=None, ge=0)

@router.post("/admin/drivers/{driver_id}/review")
def review_driver(
    driver_id: str,
    body: DriverReviewRequest,
    reviewer: dict = _aman_depends(current_admin),
):
    reviewer_id = str(reviewer["user_id"])
    if not reviewer.get("can_review_drivers"):
        raise _aman_http_error(403, "Admin permission required")
    if driver_id == reviewer_id:
        raise _aman_http_error(403, "Self-review is not allowed")
    reason = body.reason.strip()
    if len(reason) < 3:
        raise _aman_http_error(422, "Review reason required")
    if body.decision == "approved" and not body.documents_reviewed:
        raise _aman_http_error(422, "Review documents before approval")

    with connect_db() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT approval_status FROM driver_profiles "
                "WHERE user_id::text = %s FOR UPDATE",
                (driver_id,),
            )
            row = cur.fetchone()
            if row is None:
                raise _aman_http_error(404, "Driver not found")
            if row[0] != "pending":
                raise _aman_http_error(409, "Driver already reviewed")
            from driver_documents import required_documents
            cur.execute(
                "SELECT status,revision,submitted_revision,details "
                "FROM driver_applications WHERE user_id::text=%s FOR UPDATE",
                (driver_id,)
            )
            application = cur.fetchone()
            if application is None:
                raise _aman_http_error(409, "Submit application first")
            app_status, revision, submitted_revision, details = application
            if app_status != "pending" or submitted_revision != revision:
                raise _aman_http_error(409, "Current application is not submitted")
            if body.expected_revision is not None and body.expected_revision != revision:
                raise _aman_http_error(409, "Application changed. Reopen it before reviewing.")
            cur.execute(
                "SELECT document_type FROM driver_documents WHERE user_id::text=%s",
                (driver_id,)
            )
            uploaded = {item[0] for item in cur.fetchall()}
            missing = required_documents(details) - uploaded
            if missing:
                raise _aman_http_error(
                    409, {"missing_documents": sorted(missing)}
                )
            cur.execute(
                "UPDATE driver_applications SET status=%s,updated_at=NOW() "
                "WHERE user_id::text=%s",
                (body.decision, driver_id)
            )
            cur.execute(
                "UPDATE driver_profiles "
                "SET approval_status = %s, reviewed_at = NOW() "
                "WHERE user_id::text = %s",
                (body.decision, driver_id),
            )
            cur.execute(
                "INSERT INTO driver_review_audit "
                "(driver_user_id, reviewer_user_id, decision, reason, application_revision) "
                "VALUES (%s, %s, %s, %s, %s)",
                (driver_id, reviewer_id, body.decision, reason, revision),
            )
        conn.commit()
    return {
        "driver_user_id": driver_id,
        "driver_approval": body.decision,
    }
