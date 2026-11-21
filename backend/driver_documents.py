import hashlib
import json
import uuid
from pathlib import Path
from fastapi import APIRouter, Depends, HTTPException, Request
from auth import can_review_drivers, connect_db, current_user

router = APIRouter(prefix="/driver", tags=["Driver documents"])
RULES = json.loads(
    Path(__file__).with_name("driver_document_rules.json").read_text()
)
TYPES = set(RULES["required_uploads"]) | set(RULES["conditional_uploads"])
MAX_SIZE = min(RULES["max_file_bytes"], 5242880)



import hashlib
import json
import uuid
from pathlib import Path
from fastapi import APIRouter, Depends, HTTPException, Request
from auth import connect_db, current_user

router = APIRouter(prefix="/driver", tags=["Driver documents"])
RULES = json.loads(
    Path(__file__).with_name("driver_document_rules.json").read_text()
)
TYPES = set(RULES["required_uploads"]) | set(RULES["conditional_uploads"])
MAX_SIZE = min(RULES["max_file_bytes"], 5242880)

def driver_id(user):
    if "driver" not in user.get("roles", []):
        raise HTTPException(403, "Driver account required")
    return user["user_id"]

def lock_driver(cur, uid):
    cur.execute(
        "SELECT approval_status FROM driver_profiles "
        "WHERE user_id=%s FOR UPDATE", (uid,)
    )
    row = cur.fetchone()
    if not row:
        raise HTTPException(404, "Driver profile not found")
    if row[0] == "approved":
        raise HTTPException(409, "Approved documents require admin reopening")

@router.put("/documents/{document_type}")
async def upload_document(
    document_type: str, request: Request,
    user: dict = Depends(current_user)
):
    uid = driver_id(user)
    if document_type not in TYPES:
        raise HTTPException(422, "Unknown document type")
    data = bytearray()
    async for chunk in request.stream():
        if len(data) + len(chunk) > MAX_SIZE:
            raise HTTPException(413, "Maximum file size is 5 MB")
        data.extend(chunk)
    raw = bytes(data)
    if raw.startswith(b"\xff\xd8\xff"):
        mime = "image/jpeg"
    elif raw.startswith(b"\x89PNG\r\n\x1a\n"):
        mime = "image/png"
    elif raw.startswith(b"%PDF-"):
        mime = "application/pdf"
    else:
        raise HTTPException(415, "JPEG, PNG or PDF required")
    declared = request.headers.get("content-type", "").split(";")[0].lower()
    if declared != mime:
        raise HTTPException(415, "File header and content type differ")
    photos = {"driver_selfie", "vehicle_front", "vehicle_rear"}
    if document_type in photos and mime == "application/pdf":
        raise HTTPException(415, "Photo must be JPEG or PNG")
    digest = hashlib.sha256(raw).hexdigest()
    with connect_db() as conn:
        with conn.cursor() as cur:
            lock_driver(cur, uid)
            cur.execute(
                "INSERT INTO driver_applications (user_id) VALUES (%s) "
                "ON CONFLICT (user_id) DO NOTHING", (uid,)
            )
            cur.execute(
                "INSERT INTO driver_documents "
                "(id,user_id,document_type,content_type,content,sha256) "
                "VALUES (%s,%s,%s,%s,%s,%s) "
                "ON CONFLICT (user_id,document_type) DO UPDATE SET "
                "content_type=EXCLUDED.content_type, content=EXCLUDED.content, "
                "sha256=EXCLUDED.sha256, uploaded_at=NOW()",
                (uuid.uuid4().hex, uid, document_type, mime, raw, digest)
            )
            cur.execute(
                "UPDATE driver_applications SET revision=revision+1, "
                "status='draft', submitted_revision=NULL, submitted_at=NULL, "
                "updated_at=NOW() WHERE user_id=%s RETURNING revision", (uid,)
            )
            revision = cur.fetchone()[0]
            cur.execute(
                "UPDATE driver_profiles SET approval_status='pending', "
                "reviewed_at=NULL WHERE user_id=%s", (uid,)
            )
        conn.commit()
    return {"document_type": document_type, "revision": revision,
            "size": len(raw), "status": "draft"}

@router.get("/documents")
def list_documents(user: dict = Depends(current_user)):
    uid = driver_id(user)
    with connect_db() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT document_type,content_type,octet_length(content) "
                "FROM driver_documents WHERE user_id=%s ORDER BY document_type",
                (uid,)
            )
            rows = cur.fetchall()
    return {"documents": [
        {"type": r[0], "content_type": r[1], "size": r[2]} for r in rows
    ], "required": RULES["required_uploads"]}


from fastapi import Response

admin_router = APIRouter(prefix="/admin/drivers", tags=["Driver review"])

def require_document_admin(user):
    if not can_review_drivers(user["user_id"]):
        raise HTTPException(403, "Admin permission required")

@admin_router.get("/applications")
def list_pending_applications(user: dict = Depends(current_user)):
    require_document_admin(user)
    with connect_db() as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT user_id, details->>'full_name', details->>'city', submitted_at
                FROM driver_applications
                WHERE status = 'pending'
                  AND submitted_revision = revision
                  AND user_id <> %s
                ORDER BY submitted_at ASC NULLS LAST, user_id ASC
                """,
                (user["user_id"],),
            )
            rows = cur.fetchall()
    return [
        {"driver_user_id": uid, "full_name": name,
         "city": city, "submitted_at": submitted_at}
        for uid, name, city, submitted_at in rows
    ]


def read_private_document(uid, document_type):
    if document_type not in TYPES:
        raise HTTPException(404, "Document not found")
    with connect_db() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT content_type,content FROM driver_documents "
                "WHERE user_id=%s AND document_type=%s",
                (uid, document_type)
            )
            row = cur.fetchone()
    if not row:
        raise HTTPException(404, "Document not found")
    ext = {"image/jpeg": "jpg", "image/png": "png",
           "application/pdf": "pdf"}[row[0]]
    return Response(
        content=bytes(row[1]), media_type=row[0],
        headers={
            "Cache-Control": "private, no-store",
            "X-Content-Type-Options": "nosniff",
            "Content-Disposition":
                f'attachment; filename="{document_type}.{ext}"'
        }
    )

@router.get("/documents/{document_type}")
def own_document(document_type: str, user: dict = Depends(current_user)):
    return read_private_document(driver_id(user), document_type)

@admin_router.get("/{user_id}/documents")
def admin_document_list(user_id: int, user: dict = Depends(current_user)):
    require_document_admin(user)
    with connect_db() as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT 1 FROM driver_profiles WHERE user_id=%s",
                        (user_id,))
            if not cur.fetchone():
                raise HTTPException(404, "Driver not found")
            cur.execute(
                "SELECT document_type,content_type,octet_length(content) "
                "FROM driver_documents WHERE user_id=%s ORDER BY document_type",
                (user_id,)
            )
            rows = cur.fetchall()
    return {"driver_user_id": user_id, "documents": [
        {"type": r[0], "content_type": r[1], "size": r[2]} for r in rows
    ]}

@admin_router.get("/{user_id}/documents/{document_type}")
def admin_document(user_id: int, document_type: str,
                   user: dict = Depends(current_user)):
    require_document_admin(user)
    return read_private_document(user_id, document_type)


import re
from datetime import date, datetime, timedelta, timezone
from typing import Literal
from pydantic import BaseModel, Field

class DriverSubmission(BaseModel):
    full_name: str = Field(min_length=2, max_length=150)
    date_of_birth: date
    cnic_number: str = Field(min_length=13, max_length=13)
    cnic_lifetime: bool = False
    cnic_expiry: date | None = None
    license_number: str = Field(min_length=3, max_length=64)
    license_category: str = Field(min_length=2, max_length=40)
    license_expiry: date
    license_back_has_details: bool
    registration_has_extra_pages: bool
    vehicle_owned_by_driver: bool
    vehicle_type: Literal[
        "bike", "rickshaw", "non_ac_car", "ac_car",
        "loader_rickshaw", "shehzore"
    ]
    vehicle_registration_number: str = Field(min_length=2, max_length=30)
    vehicle_make_model: str = Field(min_length=2, max_length=100)
    vehicle_colour: str = Field(min_length=2, max_length=40)
    city: str = Field(min_length=2, max_length=80)

def validate_submission(body):
    today = datetime.now(timezone(timedelta(hours=5))).date()
    age = today.year - body.date_of_birth.year
    age -= (today.month, today.day) < (
        body.date_of_birth.month, body.date_of_birth.day
    )
    if age < 18:
        raise HTTPException(422, "Minimum driver age is 18")
    if not re.fullmatch(r"[0-9]{13}", body.cnic_number):
        raise HTTPException(422, "CNIC must contain 13 digits")
    if not body.cnic_lifetime:
        if body.cnic_expiry is None or body.cnic_expiry < today:
            raise HTTPException(422, "Valid CNIC expiry required")
    if body.license_expiry < today:
        raise HTTPException(422, "Driving license has expired")
    for value in (
        body.full_name, body.license_number,
        body.license_category, body.vehicle_registration_number,
        body.vehicle_make_model, body.vehicle_colour, body.city
    ):
        if len(value.strip()) < 2:
            raise HTTPException(422, "Profile fields cannot be blank")

def required_documents(details):
    required = set(RULES["required_uploads"])
    if details.get("license_back_has_details"):
        required.add("driving_license_back")
    if details.get("registration_has_extra_pages"):
        required.add("registration_extra_pages")
    if not details.get("vehicle_owned_by_driver", True):
        required.add("owner_authorization")
    regional = RULES.get("regional_requirements", {})
    city_rules = regional.get(details.get("city", "").strip().casefold(), {})
    required.update(city_rules.get(details.get("vehicle_type"), []))
    return required


@router.post("/application/submit")
def submit_application(
    body: DriverSubmission, user: dict = Depends(current_user)
):
    uid = driver_id(user)
    validate_submission(body)
    details = json.loads(body.json())
    details["city"] = body.city.strip()
    needed = required_documents(details)
    with connect_db() as conn:
        with conn.cursor() as cur:
            lock_driver(cur, uid)
            cur.execute(
                "SELECT document_type FROM driver_documents WHERE user_id=%s",
                (uid,)
            )
            uploaded = {r[0] for r in cur.fetchall()}
            missing = sorted(needed - uploaded)
            if missing:
                raise HTTPException(422, {"missing_documents": missing})
            cur.execute(
                "INSERT INTO driver_applications (user_id) VALUES (%s) "
                "ON CONFLICT (user_id) DO NOTHING", (uid,)
            )
            cur.execute(
                "UPDATE driver_applications SET status='pending', "
                "revision=revision+1, submitted_revision=revision+1, "
                "details=%s::jsonb, submitted_at=NOW(), updated_at=NOW() "
                "WHERE user_id=%s RETURNING revision",
                (json.dumps(details), uid)
            )
            revision = cur.fetchone()[0]
            cur.execute(
                "UPDATE driver_profiles SET approval_status='pending', "
                "reviewed_at=NULL WHERE user_id=%s", (uid,)
            )
        conn.commit()
    return {
        "status": "pending",
        "review_status": "pending_manual_review",
        "ocr_status": "not_run",
        "revision": revision
    }

def application_view(uid):
    with connect_db() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT 1 FROM driver_profiles WHERE user_id=%s", (uid,)
            )
            if not cur.fetchone():
                raise HTTPException(404, "Driver not found")
            cur.execute(
                "SELECT status,revision,submitted_revision,details "
                "FROM driver_applications WHERE user_id=%s", (uid,)
            )
            row = cur.fetchone()
            status, revision, submitted, details = (
                row if row else ("draft", 0, None, {})
            )
            cur.execute(
                "SELECT document_type FROM driver_documents WHERE user_id=%s",
                (uid,)
            )
            uploaded = {r[0] for r in cur.fetchall()}
            reason = None
            if status == "rejected":
                cur.execute(
                    "SELECT reason FROM driver_review_audit "
                    "WHERE driver_user_id=%s "
                    "ORDER BY reviewed_at DESC,id DESC LIMIT 1", (str(uid),)
                )
                review = cur.fetchone()
                reason = review[0] if review else None
    needed = required_documents(details)
    return {
        "driver_user_id": uid, "status": status, "revision": revision,
        "submitted_revision": submitted, "details": details,
        "required_documents": sorted(needed),
        "uploaded_documents": sorted(uploaded),
        "missing_documents": sorted(needed - uploaded),
        "rejection_reason": reason
    }

@router.get("/application")
def own_application(user: dict = Depends(current_user)):
    return application_view(driver_id(user))

@admin_router.get("/{user_id}/application")
def admin_application(user_id: int, user: dict = Depends(current_user)):
    require_document_admin(user)
    return application_view(user_id)
