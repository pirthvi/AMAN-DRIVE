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
