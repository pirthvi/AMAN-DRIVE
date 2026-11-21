from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from psycopg.errors import UniqueViolation
from psycopg.rows import dict_row
from auth import connect_db, current_user, require_approved_driver

router = APIRouter(prefix="/rides", tags=["rides"])

COLUMNS = """
id, customer_user_id, driver_user_id,
pickup, dropoff, status, created_at, accepted_at
"""

class RideRequest(BaseModel):
    pickup: str = Field(min_length=1, max_length=500)
    dropoff: str = Field(min_length=1, max_length=500)

@router.get("/mine")
def list_own_rides(user=Depends(current_user)):
    if "customer" not in user.get("roles", []):
        raise HTTPException(403, "Customer account required")

    with connect_db() as conn:
        with conn.cursor(row_factory=dict_row) as cur:
            cur.execute(
                "SELECT " + COLUMNS + """
                FROM rides
                WHERE customer_user_id = %s
                ORDER BY created_at DESC, id DESC
                """,
                (user["user_id"],),
            )
            return cur.fetchall()


@router.get("/available")
def list_available_rides(user=Depends(require_approved_driver)):
    with connect_db() as conn:
        with conn.cursor(row_factory=dict_row) as cur:
            cur.execute(
                """
                SELECT id, pickup, dropoff, status, created_at
                FROM rides
                WHERE status = 'requested'
                  AND driver_user_id IS NULL
                  AND customer_user_id <> %s
                ORDER BY created_at ASC, id ASC
                """,
                (user["user_id"],),
            )
            return cur.fetchall()


@router.get("/assigned")
def list_assigned_rides(user=Depends(require_approved_driver)):
    with connect_db() as conn:
        with conn.cursor(row_factory=dict_row) as cur:
            cur.execute(
                """
                SELECT id, pickup, dropoff, status, created_at, accepted_at
                FROM rides
                WHERE driver_user_id = %s
                ORDER BY accepted_at DESC NULLS LAST, id DESC
                """,
                (user["user_id"],),
            )
            return cur.fetchall()


@router.post("", status_code=201)
def create_ride(body: RideRequest, user=Depends(current_user)):
    if "customer" not in user.get("roles", []):
        raise HTTPException(403, "Customer account required")

    pickup = body.pickup.strip()
    dropoff = body.dropoff.strip()
    if not pickup or not dropoff:
        raise HTTPException(422, "Pickup and dropoff required")

    try:
        with connect_db() as conn:
            with conn.cursor(row_factory=dict_row) as cur:
                cur.execute(
                    """
                    INSERT INTO rides
                        (customer_user_id, pickup, dropoff)
                    VALUES (%s, %s, %s)
                    RETURNING """ + COLUMNS,
                    (user["user_id"], pickup, dropoff),
                )
                ride = cur.fetchone()
    except UniqueViolation:
        raise HTTPException(
            409, "You already have an active ride"
        ) from None
    return ride

@router.post("/{ride_id}/accept")
def accept_ride(
    ride_id: int,
    user=Depends(require_approved_driver),
):
    try:
        with connect_db() as conn:
            with conn.cursor(row_factory=dict_row) as cur:
                cur.execute(
                    """
                    UPDATE rides
                    SET driver_user_id = %s,
                        status = 'accepted',
                        accepted_at = now()
                    WHERE id = %s
                      AND status = 'requested'
                      AND driver_user_id IS NULL
                      AND customer_user_id <> %s
                    RETURNING """ + COLUMNS,
                    (user["user_id"], ride_id, user["user_id"]),
                )
                ride = cur.fetchone()
                if ride is None:
                    raise HTTPException(
                        409, "Ride unavailable for acceptance"
                    )
    except UniqueViolation:
        raise HTTPException(
            409, "You already have an active ride"
        ) from None
    return ride
