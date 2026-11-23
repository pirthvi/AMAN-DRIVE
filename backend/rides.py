import json
import math
import os
from urllib.error import HTTPError
from urllib.parse import urlsplit
from urllib.request import urlopen

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from psycopg.errors import UniqueViolation
from psycopg.rows import dict_row
from auth import connect_db, current_user, require_approved_driver
from fares import BookingMode, VehicleType, estimate_fare

router = APIRouter(prefix="/rides", tags=["rides"])

COLUMNS = """
id, customer_user_id, driver_user_id,
pickup, dropoff, status, created_at, accepted_at, booking_mode, vehicle_type
"""

class RideRequest(BaseModel):
    pickup: str = Field(min_length=1, max_length=500)
    dropoff: str = Field(min_length=1, max_length=500)
    booking_mode: BookingMode | None = None
    vehicle_type: VehicleType | None = None
    pickup_latitude: float | None = Field(default=None, ge=-90, le=90)
    pickup_longitude: float | None = Field(default=None, ge=-180, le=180)
    offer_paisa: int | None = Field(default=None, strict=True, gt=0, le=2147483647)


class Counteroffer(BaseModel):
    previous_offer_id: int = Field(strict=True, gt=0, le=9223372036854775807)
    amount_paisa: int = Field(strict=True, gt=0, le=2147483647)


class RoutePoint(BaseModel):
    latitude: float = Field(ge=-90, le=90)
    longitude: float = Field(ge=-180, le=180)


class RoutePreviewRequest(BaseModel):
    pickup: RoutePoint
    destination: RoutePoint
    booking_mode: BookingMode | None = None
    vehicle_type: VehicleType | None = None


@router.post("/route-preview")
def preview_route(body: RoutePreviewRequest, user=Depends(current_user)):
    if "customer" not in user.get("roles", []):
        raise HTTPException(403, "Customer account required")
    if (body.booking_mode is None) != (body.vehicle_type is None):
        raise HTTPException(422, "Choose both booking mode and vehicle type")

    base_url = os.getenv("ROUTING_BASE_URL", "").strip().rstrip("/")
    base = urlsplit(base_url)
    if (base.scheme not in ("https", "http") or not base.hostname
            or base.username is not None or base.query or base.fragment):
        raise HTTPException(503, "Road distance is not configured")

    points = ";".join(
        f"{point.longitude:.6f},{point.latitude:.6f}"
        for point in (body.pickup, body.destination)
    )
    url = f"{base_url}/route/v1/driving/{points}?overview=false&steps=false"
    try:
        with urlopen(url, timeout=6) as response:
            data = json.loads(response.read(65_536))
    except HTTPError as error:
        if error.code == 400:
            raise HTTPException(422, "No road route found") from None
        raise HTTPException(502, "Road distance service is unavailable") from None
    except (OSError, ValueError):
        raise HTTPException(502, "Road distance service is unavailable") from None

    if isinstance(data, dict) and data.get("code") in ("NoRoute", "NoSegment"):
        raise HTTPException(422, "No road route found")
    try:
        if data["code"] != "Ok":
            raise ValueError
        distance = data["routes"][0]["distance"]
        duration = data["routes"][0].get("duration")
        if type(distance) not in (int, float) or not math.isfinite(distance) or distance < 0:
            raise ValueError
    except (IndexError, KeyError, OverflowError, TypeError, ValueError):
        raise HTTPException(502, "Road distance service returned an invalid route") from None
    result = {"distance_meters": distance}
    if body.booking_mode is not None:
        if type(duration) not in (int, float) or not math.isfinite(duration) or duration < 0:
            duration = None
        with connect_db() as conn:
            result["fare"] = estimate_fare(
                conn, body.booking_mode, body.vehicle_type, distance, duration,
                pickup=(body.pickup.latitude, body.pickup.longitude),
                destination=(body.destination.latitude, body.destination.longitude),
            )
    return result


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
                  AND NOT EXISTS (
                      SELECT 1 FROM ride_negotiations AS negotiation
                      WHERE negotiation.ride_id = rides.id
                        AND (negotiation.expires_at <= clock_timestamp()
                             OR (negotiation.driver_user_id IS NOT NULL
                                 AND negotiation.driver_user_id <> %s))
                  )
                  AND (vehicle_type IS NULL OR vehicle_type = (
                      SELECT details ->> 'vehicle_type'
                      FROM driver_applications WHERE user_id = %s
                  ))
                ORDER BY created_at ASC, id ASC
                """,
                (user["user_id"], user["user_id"], user["user_id"]),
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
    if body.offer_paisa is not None and body.booking_mode is None:
        raise HTTPException(422, "Choose the booking mode and vehicle for a fare offer")

    try:
        with connect_db() as conn:
            with conn.cursor(row_factory=dict_row) as cur:
                cur.execute(
                    """
                    UPDATE rides SET status = 'cancelled'
                    FROM ride_negotiations
                    WHERE rides.id = ride_negotiations.ride_id
                      AND rides.customer_user_id = %s AND rides.status = 'requested'
                      AND ride_negotiations.expires_at <= clock_timestamp()
                    """,
                    (user["user_id"],),
                )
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
                if body.offer_paisa is not None:
                    cur.execute(
                        """
                        INSERT INTO ride_negotiations (ride_id, expires_at)
                        VALUES (%s, clock_timestamp() + INTERVAL '10 minutes')
                        RETURNING expires_at
                        """,
                        (ride["id"],),
                    )
                    ride["offer_expires_at"] = cur.fetchone()["expires_at"]
                    ride["offer"] = _insert_offer(cur, ride["id"], "customer", body.offer_paisa)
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
                      AND NOT EXISTS (
                          SELECT 1 FROM ride_negotiations WHERE ride_id = rides.id
                      )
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


def _insert_offer(cur, ride_id, role, amount):
    cur.execute(
        """
        INSERT INTO ride_fare_offers (ride_id, offered_by, amount_paisa)
        VALUES (%s, %s, %s)
        RETURNING id, offered_by, amount_paisa, created_at
        """,
        (ride_id, role, amount),
    )
    return cur.fetchone()


def _negotiation_participant(cur, ride_id, user, *, lock=False):
    statement = """
        SELECT rides.customer_user_id, rides.status, rides.vehicle_type,
               negotiation.driver_user_id, negotiation.expires_at,
               negotiation.expires_at > clock_timestamp() AS is_open
        FROM ride_negotiations AS negotiation
        JOIN rides ON rides.id = negotiation.ride_id
        WHERE rides.id = %s
    """
    if lock:
        statement += " FOR UPDATE OF rides, negotiation"
    cur.execute(statement, (ride_id,))
    ride = cur.fetchone()
    uid = user["user_id"]
    if ride is not None:
        if ride["customer_user_id"] == uid and "customer" in user["roles"]:
            return ride, "customer"
        if (ride["customer_user_id"] != uid and "driver" in user["roles"]
                and user["driver_approval"] == "approved"):
            if ride["driver_user_id"] == uid:
                return ride, "driver"
            if (ride["driver_user_id"] is None and ride["status"] == "requested"
                    and ride["is_open"]):
                cur.execute(
                    "SELECT details ->> 'vehicle_type' AS vehicle_type "
                    "FROM driver_applications WHERE user_id = %s",
                    (uid,),
                )
                application = cur.fetchone()
                if application is not None and application["vehicle_type"] == ride["vehicle_type"]:
                    return ride, "driver"
    raise HTTPException(404, "Fare negotiation not found")


@router.get("/{ride_id}/offers")
def list_fare_offers(ride_id: int, user=Depends(current_user)):
    with connect_db() as conn:
        with conn.cursor(row_factory=dict_row) as cur:
            cur.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
            ride, role = _negotiation_participant(cur, ride_id, user)
            cur.execute(
                """
                SELECT id, offered_by, amount_paisa, created_at
                FROM ride_fare_offers WHERE ride_id = %s
                ORDER BY id
                """,
                (ride_id,),
            )
            offers = cur.fetchall()
            # A driver outside the conversation only sees the opening offer.
            if role == "driver" and ride["driver_user_id"] is None:
                offers = offers[:1]
            return {"expires_at": ride["expires_at"], "offers": offers}


@router.post("/{ride_id}/offers", status_code=201)
def counter_fare_offer(ride_id: int, body: Counteroffer, user=Depends(current_user)):
    with connect_db() as conn:
        with conn.cursor(row_factory=dict_row) as cur:
            ride, role = _negotiation_participant(cur, ride_id, user, lock=True)
            cur.execute("SELECT clock_timestamp() AS now")
            if ride["status"] != "requested" or ride["expires_at"] <= cur.fetchone()["now"]:
                raise HTTPException(409, "Fare negotiation has closed")
            cur.execute(
                "SELECT id, offered_by FROM ride_fare_offers "
                "WHERE ride_id = %s ORDER BY id DESC LIMIT 1",
                (ride_id,),
            )
            latest = cur.fetchone()
            if latest["id"] != body.previous_offer_id or latest["offered_by"] == role:
                raise HTTPException(409, "Only the latest offer can be countered")
            if role == "driver" and ride["driver_user_id"] is None:
                cur.execute(
                    "UPDATE ride_negotiations SET driver_user_id = %s WHERE ride_id = %s",
                    (user["user_id"], ride_id),
                )
            return _insert_offer(cur, ride_id, role, body.amount_paisa)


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
