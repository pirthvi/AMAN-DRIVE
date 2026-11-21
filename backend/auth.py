import hashlib
import hmac
import logging
import os
import secrets

import psycopg
from fastapi import APIRouter, HTTPException
from pydantic import BaseModel, Field

router = APIRouter(prefix="/auth", tags=["Authentication"])
logger = logging.getLogger("uvicorn.error")


def can_review_drivers(user_id):
    allowed = {
        value.strip()
        for value in os.getenv("AMAN_DRIVER_ADMIN_IDS", "").split(",")
        if value.strip()
    }
    return str(user_id) in allowed


def connect_db():
    return psycopg.connect(
        host="db",
        dbname=os.environ["POSTGRES_DB"],
        user=os.environ["POSTGRES_USER"],
        password=os.environ["POSTGRES_PASSWORD"],
        connect_timeout=5,
    )


def require_development():
    if (
        os.getenv("AUTH_MODE") != "development"
        or not os.getenv("AUTH_SECRET")
    ):
        raise HTTPException(503, "SMS sign-in is not configured")


def code_digest(phone, code):
    return hmac.new(
        os.environ["AUTH_SECRET"].encode(),
        f"otp:{phone}:{code}".encode(),
        hashlib.sha256,
    ).hexdigest()


class PhoneRequest(BaseModel):
    phone: str = Field(pattern=r"^\+923[0-9]{9}$")


@router.post("/request-otp")
def request_otp(body: PhoneRequest):
    require_development()
    if body.phone != os.getenv("DEV_TEST_PHONE"):
        raise HTTPException(
            403, "Development mode accepts only the configured test number"
        )

    code = f"{secrets.randbelow(1000000):06d}"
    with connect_db() as conn:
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
            (body.phone, code_digest(body.phone, code)),
        ).fetchone()

    if row is None:
        raise HTTPException(
            429,
            "Please wait before requesting another code",
            headers={"Retry-After": "60"},
        )

    logger.warning("DEVELOPMENT TEST OTP: %s", code)
    return {
        "status": "development_code_generated",
        "expires_in": 180,
        "resend_after": 60,
        "sms_sent": False,
    }

from typing import Literal

from fastapi import Depends
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer


class VerifyRequest(PhoneRequest):
    code: str = Field(pattern=r"^[0-9]{6}$")
    role: Literal["customer", "driver"]


def token_digest(token):
    return hashlib.sha256(token.encode()).hexdigest()


@router.post("/verify-otp")
def verify_otp(body: VerifyRequest):
    require_development()
    if body.phone != os.getenv("DEV_TEST_PHONE"):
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
                challenge[0], code_digest(body.phone, body.code)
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
                    "mode": "development",
                    "access_token": token,
                    "token_type": "bearer",
                    "expires_in": 86400,
                    "user_id": user_id,
                    "selected_role": body.role,
                    "can_review_drivers": can_review_drivers(user_id),
                }

    if result is None:
        raise HTTPException(400, "Invalid, expired, or already used code")
    return result


bearer = HTTPBearer(auto_error=False)


@router.get("/me")
def current_user(
    credentials: HTTPAuthorizationCredentials | None = Depends(bearer),
):
    require_development()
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
        "mode": "development",
        "user_id": user[0],
        "phone": user[1],
        "roles": [row[0] for row in roles],
        "driver_approval": driver[0] if driver else None,
    }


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
    reviewer: dict = _aman_depends(current_user),
):
    reviewer_id = str(reviewer["user_id"])
    if not can_review_drivers(reviewer_id):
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
