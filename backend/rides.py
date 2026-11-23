from typing import Literal

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from psycopg.errors import UniqueViolation
from psycopg.rows import dict_row
from auth import connect_db, current_user, require_approved_driver

router = APIRouter(prefix="/rides", tags=["rides"])

COLUMNS = """
id, customer_user_id, driver_user_id,
pickup, dropoff, status, created_at, accepted_at, booking_mode, vehicle_type
"""

class RideRequest(BaseModel):
    pickup: str = Field(min_length=1, max_length=500)
    dropoff: str = Field(min_length=1, max_length=500)
    booking_mode: Literal["local_city", "city_to_city"] | None = None
    vehicle_type: Literal[
        "bike", "rickshaw", "non_ac_car", "ac_car", "loader_rickshaw", "shehzore"
    ] | None = None
    pickup_latitude: float | None = Field(default=None, ge=-90, le=90)
    pickup_longitude: float | None = Field(default=None, ge=-180, le=180)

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
                SELECT id, pickup, dropoff, status, created_at, booking_mode, vehicle_type
                FROM rides
                WHERE status = 'requested'
                  AND driver_user_id IS NULL
                  AND customer_user_id <> %s
                  AND (vehicle_type IS NULL OR vehicle_type = (
                      SELECT details ->> 'vehicle_type'
                      FROM driver_applications WHERE user_id = %s
                  ))
                ORDER BY created_at ASC, id ASC
                """,
                (user["user_id"], user["user_id"]),
            )
            return cur.fetchall()


@router.get("/assigned")
def list_assigned_rides(user=Depends(require_approved_driver)):
    with connect_db() as conn:
        with conn.cursor(row_factory=dict_row) as cur:
            cur.execute(
                """
                SELECT id, pickup, dropoff, status, created_at, booking_mode, vehicle_type, accepted_at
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

    if (body.booking_mode is None) != (body.vehicle_type is None):
        raise HTTPException(422, "Choose both booking mode and vehicle type")

    if (body.pickup_latitude is None) != (body.pickup_longitude is None):
        raise HTTPException(422, "Provide both pickup coordinates")

    try:
        with connect_db() as conn:
            with conn.cursor(row_factory=dict_row) as cur:
                cur.execute(
                    """
                    INSERT INTO rides
                        (customer_user_id, pickup, dropoff, booking_mode, vehicle_type,
                         pickup_latitude, pickup_longitude)
                    VALUES (%s, %s, %s, %s, %s, %s, %s)
                    RETURNING """ + COLUMNS,
                    (user["user_id"], pickup, dropoff, body.booking_mode, body.vehicle_type,
                     body.pickup_latitude, body.pickup_longitude),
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
                      AND (vehicle_type IS NULL OR vehicle_type = (
                          SELECT details ->> 'vehicle_type'
                          FROM driver_applications WHERE user_id = %s
                      ))
                    RETURNING """ + COLUMNS,
                    (user["user_id"], ride_id, user["user_id"], user["user_id"]),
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


@router.get("/{ride_id}")
def get_ride(ride_id: int, user=Depends(current_user)):
    roles = user.get("roles", [])
    approved_driver = "driver" in roles and user.get("driver_approval") == "approved"
    with connect_db() as conn:
        with conn.cursor(row_factory=dict_row) as cur:
            cur.execute(
                """
                SELECT id, pickup, dropoff, status, created_at, booking_mode, vehicle_type, accepted_at, completed_at,
                       pickup_latitude, pickup_longitude
                FROM rides
                WHERE id = %s
                  AND ((%s AND customer_user_id = %s)
                    OR (%s AND driver_user_id = %s))
                """,
                (ride_id, "customer" in roles, user["user_id"],
                 approved_driver, user["user_id"]),
            )
            ride = cur.fetchone()
    if ride is None:
        raise HTTPException(404, "Ride not found")
    return ride


@router.post("/{ride_id}/start")
def start_ride(ride_id: int, user=Depends(require_approved_driver)):
    return advance_ride(ride_id, user["user_id"], "accepted", "in_progress")


@router.post("/{ride_id}/complete")
def complete_ride(ride_id: int, user=Depends(require_approved_driver)):
    return advance_ride(ride_id, user["user_id"], "in_progress", "completed")


def advance_ride(ride_id, driver_id, previous, target):
    with connect_db() as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT status FROM rides
                WHERE id = %s AND driver_user_id = %s
                FOR UPDATE
                """,
                (ride_id, driver_id),
            )
            ride = cur.fetchone()
            if ride is None:
                raise HTTPException(404, "Ride not found")
            if ride[0] == target:
                return {"status": target}
            if ride[0] != previous:
                raise HTTPException(409, "Ride cannot move to that status")
            cur.execute(
                """
                UPDATE rides
                SET status = %s,
                    completed_at = CASE WHEN %s = 'completed' THEN now()
                                        ELSE completed_at END
                WHERE id = %s
                """,
                (target, target, ride_id),
            )
    return {"status": target}
