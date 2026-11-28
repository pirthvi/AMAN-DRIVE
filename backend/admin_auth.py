import base64
import getpass
import hashlib
import hmac
import os
import re
import secrets
import sys
import time
from typing import Any

from fastapi import APIRouter, Body, Depends, HTTPException, Response
from psycopg.rows import dict_row
from pydantic import BaseModel, ConfigDict, Field

from auth import admin_token_hash, bearer, connect_db, current_admin

router = APIRouter(prefix="/admin/auth", tags=["Admin authentication"])
EMAIL = re.compile(r"[^\s@]+@[^\s@]+\.[^\s@]+")


class AdminLogin(BaseModel):
    model_config = ConfigDict(extra="forbid", hide_input_in_errors=True)

    email: str = Field(min_length=3, max_length=254)
    password: str = Field(min_length=1, max_length=256)
    code: str = Field(pattern=r"^[0-9]{6}$")


def _password_hash(password, salt):
    return hashlib.scrypt(password.encode(), salt=salt, n=32768, r=8, p=3,
                          maxmem=64 * 1024 * 1024, dklen=32)


def _totp_master_key():
    value = os.getenv("AMAN_ADMIN_TOTP_KEY", "")
    if not re.fullmatch(r"[0-9a-fA-F]{64}", value):
        raise ValueError("AMAN_ADMIN_TOTP_KEY must contain 32 random bytes in hex format")
    return bytes.fromhex(value)


def _totp_secret(master_key, nonce):
    return hmac.digest(master_key, b"aman-drive/admin-totp/v1:" + nonce, "sha256")[:20]


def _matching_totp_step(secret, code, last_step, *, now=None):
    step = int(time.time() if now is None else now) // 30
    for candidate in (step, step - 1, step + 1):
        if candidate < 0 or (last_step is not None and candidate <= last_step):
            continue
        digest = hmac.digest(secret, candidate.to_bytes(8, "big"), "sha1")
        offset = digest[-1] & 0x0F
        digits = (int.from_bytes(digest[offset:offset + 4], "big") & 0x7FFFFFFF) % 1000000
        if hmac.compare_digest(f"{digits:06d}", code):
            return candidate
    return None


def _invalid_login():
    return HTTPException(401, "Invalid admin credentials or sign-in temporarily unavailable")


@router.post("/login")
def login(response: Response, body: Any = Body()):
    # Validate explicitly so framework errors never echo password input.
    try:
        data = AdminLogin.model_validate(body)
    except ValueError:
        raise _invalid_login() from None
    try:
        master_key = _totp_master_key()
    except ValueError:
        raise HTTPException(503, "Admin sign-in is not configured") from None
    response.headers["Cache-Control"] = "no-store"
    email = data.email.strip().lower()
    token = None
    with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
        cur.execute(
            """
            SELECT user_id, salt, password_hash, can_review_drivers, can_manage_pricing,
                   totp_nonce, last_totp_step,
                   COALESCE(blocked_until > clock_timestamp(), FALSE) AS blocked
            FROM admin_credentials WHERE email = %s FOR UPDATE
            """,
            (email,),
        )
        row = cur.fetchone()
        if row and row["blocked"]:
            raise _invalid_login()
        digest = _password_hash(data.password, row["salt"] if row else bytes(16))
        accepted_step = None
        if row and hmac.compare_digest(digest, row["password_hash"]) and row["totp_nonce"]:
            secret = _totp_secret(master_key, row["totp_nonce"])
            accepted_step = _matching_totp_step(secret, data.code, row["last_totp_step"])
        if accepted_step is not None:
            token = secrets.token_urlsafe(32)
            cur.execute(
                """
                UPDATE admin_credentials
                SET failed_attempts = 0, blocked_until = NULL, last_totp_step = %s
                WHERE user_id = %s
                """,
                (accepted_step, row["user_id"]),
            )
            cur.execute("DELETE FROM admin_sessions WHERE user_id = %s AND expires_at <= now()", (row["user_id"],))
            cur.execute(
                "INSERT INTO admin_sessions VALUES (%s, %s, now() + interval '1 hour')",
                (admin_token_hash(token), row["user_id"]),
            )
        elif row:
            cur.execute(
                """
                UPDATE admin_credentials
                SET failed_attempts = CASE WHEN failed_attempts = 4 THEN 0 ELSE failed_attempts + 1 END,
                    blocked_until = CASE WHEN failed_attempts = 4
                        THEN clock_timestamp() + interval '15 minutes' ELSE NULL END
                WHERE user_id = %s
                """,
                (row["user_id"],),
            )
    if token is None:
        raise _invalid_login()
    return {
        "access_token": token,
        "can_review_drivers": row["can_review_drivers"],
        "can_manage_pricing": row["can_manage_pricing"],
    }


@router.post("/logout", status_code=204)
def logout(credentials=Depends(bearer), admin=Depends(current_admin)):
    with connect_db() as conn:
        conn.execute("DELETE FROM admin_sessions WHERE token_hash = %s",
                     (admin_token_hash(credentials.credentials),))
    return Response(status_code=204)


def provision():
    import argparse

    parser = argparse.ArgumentParser(description="Create or rotate existing user's admin login")
    parser.add_argument("user_id", type=int)
    parser.add_argument("email")
    parser.add_argument("--review-drivers", action="store_true")
    parser.add_argument("--manage-pricing", action="store_true")
    args = parser.parse_args()
    email = args.email.strip().lower()
    if not EMAIL.fullmatch(email) or len(email) > 254:
        parser.error("Enter a valid email address")
    if not (args.review_drivers or args.manage_pricing):
        parser.error("Select at least one permission")
    if not sys.stdin.isatty() or not sys.stdout.isatty():
        parser.error("Use a private interactive terminal")
    try:
        master_key = _totp_master_key()
    except ValueError as error:
        parser.error(str(error))
    password = getpass.getpass("New admin password: ")
    if not 15 <= len(password) <= 256 or password != getpass.getpass("Repeat password: "):
        parser.error("Passwords must match and have 15 to 256 characters")
    salt = secrets.token_bytes(16)
    nonce = secrets.token_bytes(32)
    secret = _totp_secret(master_key, nonce)
    print("In your authenticator, add AMAN DRIVE Admin as a time-based account.")
    print("Setup key (keep private): " + base64.b32encode(secret).decode())
    code = getpass.getpass("Current six-digit authenticator code: ").strip()
    if not re.fullmatch(r"[0-9]{6}", code) or _matching_totp_step(secret, code, None) is None:
        parser.error("Authenticator code did not match. No account changes were made.")
    with connect_db() as conn:
        conn.execute(
            """
            INSERT INTO admin_credentials
                (user_id, email, salt, password_hash, can_review_drivers, can_manage_pricing, totp_nonce)
            VALUES (%s, %s, %s, %s, %s, %s, %s)
            ON CONFLICT (user_id) DO UPDATE SET email = EXCLUDED.email, salt = EXCLUDED.salt,
                password_hash = EXCLUDED.password_hash,
                can_review_drivers = EXCLUDED.can_review_drivers,
                can_manage_pricing = EXCLUDED.can_manage_pricing,
                totp_nonce = EXCLUDED.totp_nonce, last_totp_step = NULL,
                failed_attempts = 0, blocked_until = NULL
            """,
            (args.user_id, email, salt, _password_hash(password, salt),
             args.review_drivers, args.manage_pricing, nonce),
        )
        conn.execute("DELETE FROM admin_sessions WHERE user_id = %s", (args.user_id,))
    print("Admin login saved. Previous admin sessions were revoked.")


if __name__ == "__main__":
    provision()
