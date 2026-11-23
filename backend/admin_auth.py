import getpass
import hashlib
import hmac
import re
import secrets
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


def _password_hash(password, salt):
    return hashlib.scrypt(password.encode(), salt=salt, n=32768, r=8, p=3,
                          maxmem=64 * 1024 * 1024, dklen=32)


def _invalid_login():
    return HTTPException(401, "Invalid email or password, or sign-in temporarily unavailable")


@router.post("/login")
def login(response: Response, body: Any = Body()):
    # Validate explicitly so framework errors never echo password input.
    try:
        data = AdminLogin.model_validate(body)
    except ValueError:
        raise _invalid_login() from None
    response.headers["Cache-Control"] = "no-store"
    email = data.email.strip().lower()
    token = None
    with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
        cur.execute(
            """
            SELECT user_id, salt, password_hash, can_review_drivers, can_manage_pricing,
                   COALESCE(blocked_until > clock_timestamp(), FALSE) AS blocked
            FROM admin_credentials WHERE email = %s FOR UPDATE
            """,
            (email,),
        )
        row = cur.fetchone()
        if row and row["blocked"]:
            raise _invalid_login()
        digest = _password_hash(data.password, row["salt"] if row else bytes(16))
        if row and hmac.compare_digest(digest, row["password_hash"]):
            token = secrets.token_urlsafe(32)
            cur.execute(
                "UPDATE admin_credentials SET failed_attempts = 0, blocked_until = NULL WHERE user_id = %s",
                (row["user_id"],),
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
    password = getpass.getpass("New admin password: ")
    if not 15 <= len(password) <= 256 or password != getpass.getpass("Repeat password: "):
        parser.error("Passwords must match and have 15 to 256 characters")
    salt = secrets.token_bytes(16)
    with connect_db() as conn:
        conn.execute(
            """
            INSERT INTO admin_credentials
                (user_id, email, salt, password_hash, can_review_drivers, can_manage_pricing)
            VALUES (%s, %s, %s, %s, %s, %s)
            ON CONFLICT (user_id) DO UPDATE SET email = EXCLUDED.email, salt = EXCLUDED.salt,
                password_hash = EXCLUDED.password_hash,
                can_review_drivers = EXCLUDED.can_review_drivers,
                can_manage_pricing = EXCLUDED.can_manage_pricing,
                failed_attempts = 0, blocked_until = NULL
            """,
            (args.user_id, email, salt, _password_hash(password, salt),
             args.review_drivers, args.manage_pricing),
        )
        conn.execute("DELETE FROM admin_sessions WHERE user_id = %s", (args.user_id,))
    print("Admin login saved. Previous admin sessions were revoked.")


if __name__ == "__main__":
    provision()
