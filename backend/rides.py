import json
import math
import os
from urllib.error import HTTPError
from urllib.parse import urlsplit
from urllib.request import urlopen

from typing import Literal

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, ConfigDict, Field
from psycopg.errors import UniqueViolation
from psycopg.rows import dict_row
from auth import connect_db, current_user, require_approved_driver
from fares import BookingMode, DEFAULT_COMMISSION_BPS, VehicleType, estimate_fare, transport_commission

router = APIRouter(prefix="/rides", tags=["rides"])

COLUMNS = """
id, customer_user_id, driver_user_id,
pickup, dropoff, status, created_at, accepted_at, booking_mode, vehicle_type
"""

class RoutePoint(BaseModel):
    latitude: float = Field(ge=-90, le=90)
    longitude: float = Field(ge=-180, le=180)


class RideRequest(BaseModel):
    pickup: str = Field(min_length=1, max_length=500)
    dropoff: str = Field(min_length=1, max_length=500)
    booking_mode: BookingMode | None = None
    vehicle_type: VehicleType | None = None
    pickup_latitude: float | None = Field(default=None, ge=-90, le=90)
    pickup_longitude: float | None = Field(default=None, ge=-180, le=180)
    destination_point: RoutePoint | None = None
    multi_offer: bool = False
    offer_paisa: int | None = Field(default=None, strict=True, gt=0, le=2147483647)


class Counteroffer(BaseModel):
    previous_offer_id: int = Field(strict=True, gt=0, le=9223372036854775807)
    amount_paisa: int = Field(strict=True, gt=0, le=2147483647)


class OfferSelection(BaseModel):
    offer_id: int = Field(strict=True, gt=0, le=9223372036854775807)


class DriverAssent(OfferSelection):
    quote_paisa: int | None = Field(default=None, strict=True, gt=0, le=2147483647)
    expected_commission_bps: int | None = Field(default=None, strict=True, ge=0, le=9999)
    driver_location: RoutePoint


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

    distance, duration = _road_leg(body.pickup, body.destination)
    result = {"distance_meters": distance}
    if body.booking_mode is not None:
        with connect_db() as conn:
            fare = estimate_fare(
                conn, body.booking_mode, body.vehicle_type, distance, duration,
                pickup=(body.pickup.latitude, body.pickup.longitude),
                destination=(body.destination.latitude, body.destination.longitude),
            )
            if fare is not None:
                fare.pop("commission_bps")
            result["fare"] = fare
    return result


def _road_leg(pickup, destination):
    base_url = os.getenv("ROUTING_BASE_URL", "").strip().rstrip("/")
    base = urlsplit(base_url)
    if (base.scheme not in ("https", "http") or not base.hostname
            or base.username is not None or base.query or base.fragment):
        raise HTTPException(503, "Road distance is not configured")

    points = ";".join(
        f"{point.longitude:.6f},{point.latitude:.6f}"
        for point in (pickup, destination)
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
    try:
        if type(duration) not in (int, float) or not math.isfinite(duration) or duration < 0:
            duration = None
    except OverflowError:
        duration = None
    return distance, duration


@router.get("/mine")
def list_own_rides(user=Depends(current_user)):
    if "customer" not in user.get("roles", []):
        raise HTTPException(403, "Customer account required")

    with connect_db() as conn:
        with conn.cursor(row_factory=dict_row) as cur:
            cur.execute(
                "SELECT " + COLUMNS + """,
                       COALESCE(summary.negotiated, FALSE) AS negotiated,
                       summary.fare_state, summary.driver_quote_count
                FROM rides
                LEFT JOIN LATERAL (
                    SELECT TRUE AS negotiated,
                           CASE
                               WHEN negotiation.customer_cancelled_at IS NOT NULL THEN 'cancelled'
                               WHEN negotiation.rejected_by IS NOT NULL THEN 'rejected'
                               WHEN rides.status = 'cancelled'
                                 OR (rides.status = 'requested'
                                     AND negotiation.expires_at <= statement_timestamp()) THEN 'expired'
                               WHEN rides.status <> 'requested' THEN NULL
                               WHEN negotiation.driver_user_id IS NOT NULL THEN 'negotiating'
                               WHEN negotiation.multi_offer THEN 'collecting'
                           END AS fare_state,
                           CASE WHEN negotiation.multi_offer THEN (
                               SELECT count(*) FROM ride_driver_quotes AS quote
                               WHERE quote.ride_id = rides.id
                           ) END AS driver_quote_count
                    FROM ride_negotiations AS negotiation
                    WHERE negotiation.ride_id = rides.id
                ) AS summary ON TRUE
                WHERE customer_user_id = %s
                ORDER BY created_at DESC, id DESC
                """,
                (user["user_id"],),
            )
            return cur.fetchall()


def _require_commission_current(cur, driver_id, *, customer=False):
    cur.execute(
        """
        SELECT 1 FROM driver_commission_ledger
        WHERE driver_user_id = %s AND paid_at IS NULL AND commission_paisa > 0
          AND recorded_at <= statement_timestamp() - INTERVAL '168 hours'
        LIMIT 1
        """,
        (driver_id,),
    )
    if cur.fetchone() is not None:
        message = (
            "This driver cannot take new rides until their overdue commission is paid."
            if customer else
            "New rides are locked. Ask AMAN DRIVE to confirm your overdue commission payment."
        )
        raise HTTPException(409, message)


@router.get("/available")
def list_available_rides(user=Depends(require_approved_driver)):
    with connect_db() as conn:
        with conn.cursor(row_factory=dict_row) as cur:
            _require_commission_current(cur, user["user_id"])
            cur.execute(
                """
                SELECT id, pickup, dropoff, status, created_at, booking_mode, vehicle_type,
                       EXISTS (SELECT 1 FROM ride_negotiations WHERE ride_id = rides.id) AS negotiated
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
                  AND NOT EXISTS (
                      SELECT 1 FROM ride_driver_offer_skips AS skip
                      WHERE skip.ride_id = rides.id AND skip.driver_user_id = %s
                  )
                  AND (vehicle_type IS NULL OR vehicle_type = (
                      SELECT details ->> 'vehicle_type'
                      FROM driver_applications WHERE user_id = %s
                  ))
                ORDER BY created_at ASC, id ASC
                """,
                (user["user_id"],) * 4,
            )
            return cur.fetchall()


@router.get("/assigned")
def list_assigned_rides(user=Depends(require_approved_driver)):
    with connect_db() as conn:
        with conn.cursor(row_factory=dict_row) as cur:
            cur.execute(
                """
                SELECT id, pickup, dropoff, status, created_at, booking_mode, vehicle_type, accepted_at,
                       EXISTS (SELECT 1 FROM ride_negotiations WHERE ride_id = rides.id) AS negotiated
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

    if body.multi_offer and (
        body.offer_paisa is None or body.pickup_latitude is None or body.destination_point is None
    ):
        raise HTTPException(422, "Driver quotes require an opening fare and both route points")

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
                        INSERT INTO ride_negotiations (
                            ride_id, expires_at, destination_latitude, destination_longitude, multi_offer
                        )
                        VALUES (%s, clock_timestamp() + INTERVAL '10 minutes', %s, %s, %s)
                        RETURNING expires_at
                        """,
                        (ride["id"],
                         body.destination_point.latitude if body.destination_point else None,
                         body.destination_point.longitude if body.destination_point else None, body.multi_offer),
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
                _require_commission_current(cur, user["user_id"])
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


def _negotiation_participant(
    cur, ride_id, user, *, lock=False, allow_skipped=False, include_quote_outcome=False,
):
    statement = """
        SELECT rides.customer_user_id, rides.status, rides.vehicle_type,
               rides.booking_mode, rides.pickup_latitude, rides.pickup_longitude,
               negotiation.destination_latitude, negotiation.destination_longitude,
               negotiation.driver_user_id, negotiation.expires_at,
               negotiation.rejected_by, negotiation.rejected_offer_id, negotiation.multi_offer,
               negotiation.customer_cancelled_at, clock_timestamp() AS server_time,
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
                    """
                    SELECT details ->> 'vehicle_type' AS vehicle_type
                    FROM driver_applications
                    WHERE user_id = %s AND (%s OR NOT EXISTS (
                        SELECT 1 FROM ride_driver_offer_skips
                        WHERE ride_id = %s AND driver_user_id = %s
                    ))
                    """,
                    (uid, allow_skipped, ride_id, uid),
                )
                application = cur.fetchone()
                if application is not None and application["vehicle_type"] == ride["vehicle_type"]:
                    return ride, "driver"
            if include_quote_outcome and ride["multi_offer"]:
                cur.execute(
                    """
                    SELECT amount_paisa FROM ride_driver_quotes
                    WHERE ride_id = %s AND driver_user_id = %s
                    """,
                    (ride_id, uid),
                )
                quote = cur.fetchone()
                if quote is not None:
                    ride["own_quote_paisa"] = quote["amount_paisa"]
                    return ride, "quote_viewer"
    raise HTTPException(404, "Fare negotiation not found")


@router.get("/{ride_id}/offers")
def list_fare_offers(ride_id: int, user=Depends(current_user)):
    with connect_db() as conn:
        with conn.cursor(row_factory=dict_row) as cur:
            cur.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
            ride, role = _negotiation_participant(cur, ride_id, user, include_quote_outcome=True)
            if role == "quote_viewer":
                if ride["driver_user_id"] is not None:
                    outcome = "cancelled" if ride["customer_cancelled_at"] else "not_selected"
                elif not ride["is_open"] or ride["status"] != "requested":
                    outcome = "cancelled" if ride["customer_cancelled_at"] else "closed"
                else:
                    raise HTTPException(404, "Fare negotiation not found")
                return {
                    "quote_outcome": outcome,
                    "own_quote_paisa": ride["own_quote_paisa"],
                    "expires_at": ride["expires_at"],
                    "server_time": ride["server_time"],
                    "offers": [],
                }
            agreement = _fare_agreement(cur, ride_id)
            commission_bps = DEFAULT_COMMISSION_BPS
            cur.execute(
                """
                SELECT offer.id, offer.offered_by, offer.amount_paisa, offer.created_at,
                       COALESCE(assent.commission_bps = %s OR (offer.id = %s), FALSE) AS driver_assented
                FROM ride_fare_offers AS offer
                LEFT JOIN ride_driver_assents AS assent ON assent.offer_id = offer.id
                WHERE offer.ride_id = %s
                ORDER BY id
                """,
                (commission_bps, agreement["offer_id"] if agreement else None, ride_id),
            )
            offers = cur.fetchall()
            if role == "driver" and agreement is None:
                for offer in offers:
                    amount = offer["amount_paisa"]
                    offer["driver_after_commission_paisa"] = amount - transport_commission(amount, commission_bps)
            # A driver outside the conversation only sees the opening offer.
            if role == "driver" and ride["driver_user_id"] is None:
                offers = offers[:1]
            collecting = (
                ride["multi_offer"] and ride["driver_user_id"] is None
                and ride["status"] == "requested" and ride["is_open"]
            )
            quotes = []
            if collecting or (role == "driver" and ride["multi_offer"]):
                cur.execute(
                    """
                    SELECT quote.id, quote.amount_paisa
                    FROM ride_driver_quotes AS quote
                    WHERE quote.ride_id = %s AND (%s OR quote.driver_user_id = %s)
                    ORDER BY quote.id
                    """,
                    (ride_id, role == "customer", user["user_id"]),
                )
                quotes = cur.fetchall()
            return {
                "expires_at": ride["expires_at"],
                "server_time": ride["server_time"],
                "offers": offers,
                "quote_outcome": (
                    "selected" if role == "driver" and not collecting and quotes else None
                ),
                "own_quote_paisa": (
                    quotes[0]["amount_paisa"] if role == "driver" and quotes else None
                ),
                "collecting_quotes": collecting,
                "quotes": quotes,
                "agreement": agreement,
                "rejected_by": ride["rejected_by"],
                "customer_cancelled": ride["customer_cancelled_at"] is not None,
                "can_cancel": role == "customer" and ride["status"] == "requested" and ride["is_open"],
                "can_skip": (
                    role == "driver" and ride["driver_user_id"] is None
                    and ride["status"] == "requested" and ride["is_open"]
                ),
                "can_reject": bool(
                    ride["status"] == "requested" and ride["is_open"] and offers
                    and offers[-1]["offered_by"] != role
                    and (role == "customer" or ride["driver_user_id"] == user["user_id"])
                ),
                "commission_bps": commission_bps if agreement is None else None,
            }


@router.post("/{ride_id}/offers", status_code=201)
def counter_fare_offer(ride_id: int, body: Counteroffer, user=Depends(current_user)):
    with connect_db() as conn:
        with conn.cursor(row_factory=dict_row) as cur:
            ride, role = _negotiation_participant(cur, ride_id, user, lock=True)
            if role == "driver":
                _require_commission_current(cur, user["user_id"])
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
            if ride["multi_offer"] and ride["driver_user_id"] is None:
                raise HTTPException(409, "Submit a driver quote before negotiating")
            if role == "driver" and ride["driver_user_id"] is None:
                cur.execute(
                    "UPDATE ride_negotiations SET driver_user_id = %s WHERE ride_id = %s",
                    (user["user_id"], ride_id),
                )
            return _insert_offer(cur, ride_id, role, body.amount_paisa)


@router.post("/{ride_id}/offers/cancel")
def cancel_customer_booking(ride_id: int, user=Depends(current_user)):
    with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
        cur.execute("LOCK TABLE rides IN ROW EXCLUSIVE MODE")
        ride, role = _negotiation_participant(cur, ride_id, user, lock=True)
        if role != "customer":
            raise HTTPException(403, "Only the ride customer can cancel this booking")
        if ride["customer_cancelled_at"] is not None:
            return {"status": "cancelled"}
        cur.execute("SELECT clock_timestamp() AS now")
        if ride["status"] != "requested" or ride["expires_at"] <= cur.fetchone()["now"]:
            raise HTTPException(409, "Only open, unconfirmed bookings can be cancelled")

        cur.execute("UPDATE rides SET status = 'cancelled' WHERE id = %s", (ride_id,))
        cur.execute(
            """
            UPDATE ride_negotiations
            SET customer_cancelled_at = clock_timestamp()
            WHERE ride_id = %s
            """,
            (ride_id,),
        )
        return {"status": "cancelled"}


@router.post("/{ride_id}/offers/skip")
def skip_fare_offer(ride_id: int, body: OfferSelection, user=Depends(require_approved_driver)):
    with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
        ride, role = _negotiation_participant(cur, ride_id, user, lock=True, allow_skipped=True)
        if role != "driver" or ride["driver_user_id"] is not None:
            raise HTTPException(409, "This offer is already in negotiation")
        _require_current_offer(cur, ride, ride_id, body.offer_id)
        cur.execute(
            """
            INSERT INTO ride_driver_offer_skips (ride_id, driver_user_id)
            VALUES (%s, %s) ON CONFLICT DO NOTHING
            """,
            (ride_id, user["user_id"]),
        )
    return {"status": "skipped"}


@router.post("/{ride_id}/offers/reject")
def reject_fare_offer(ride_id: int, body: OfferSelection, user=Depends(current_user)):
    with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
        ride, role = _negotiation_participant(cur, ride_id, user, lock=True)
        if role == "driver" and ride["driver_user_id"] != user["user_id"]:
            raise HTTPException(403, "Only a participating driver can close the negotiation")

        result = {"rejected_by": role, "offer_id": body.offer_id}
        if ride["rejected_by"] == role and ride["rejected_offer_id"] == body.offer_id:
            return result
        offer = _require_current_offer(cur, ride, ride_id, body.offer_id)
        if offer["offered_by"] == role:
            raise HTTPException(409, "Only the other participant can reject this offer")

        cur.execute(
            """
            UPDATE ride_negotiations
            SET rejected_by = %s, rejected_offer_id = %s, expires_at = clock_timestamp()
            WHERE ride_id = %s
            """,
            (role, body.offer_id, ride_id),
        )
        return result


def _require_current_offer(cur, ride, ride_id, offer_id):
    cur.execute("SELECT clock_timestamp() AS now")
    if ride["status"] != "requested" or ride["expires_at"] <= cur.fetchone()["now"]:
        raise HTTPException(409, "Fare negotiation has closed")
    cur.execute(
        "SELECT id, offered_by, amount_paisa FROM ride_fare_offers "
        "WHERE ride_id = %s ORDER BY id DESC LIMIT 1",
        (ride_id,),
    )
    offer = cur.fetchone()
    if offer is None or offer["id"] != offer_id:
        raise HTTPException(409, "Select the latest fare offer")
    return offer


def _negotiated_route(ride):
    if ride["pickup_latitude"] is None or ride["destination_latitude"] is None:
        raise HTTPException(409, "Pickup and destination coordinates are required")
    return (
        RoutePoint(latitude=ride["pickup_latitude"], longitude=ride["pickup_longitude"]),
        RoutePoint(latitude=ride["destination_latitude"], longitude=ride["destination_longitude"]),
    )


def _require_eligible_driver(cur, driver_id, vehicle_type):
    cur.execute(
        """
        SELECT 1 FROM driver_profiles AS profile
        JOIN driver_applications AS application ON application.user_id = profile.user_id
        WHERE profile.user_id = %s AND profile.approval_status = 'approved'
          AND application.details ->> 'vehicle_type' = %s
        FOR SHARE OF profile, application
        """,
        (driver_id, vehicle_type),
    )
    if cur.fetchone() is None:
        raise HTTPException(409, "Driver is no longer eligible for this ride")


def _estimate_negotiated_fare(conn, ride, trip, approach):
    pickup, destination = _negotiated_route(ride)
    fare = estimate_fare(
        conn, ride["booking_mode"], ride["vehicle_type"], *trip,
        pickup=(pickup.latitude, pickup.longitude),
        destination=(destination.latitude, destination.longitude),
        driver_pickup=approach,
    )
    if fare is None:
        raise HTTPException(409, "Sustainable fare rules are unavailable")
    return fare


def _fare_agreement(cur, ride_id):
    cur.execute(
        """
        SELECT offer_id, amount_paisa, commission_paisa, locked_at
        FROM ride_fare_agreements WHERE ride_id = %s
        """,
        (ride_id,),
    )
    return cur.fetchone()


@router.post("/{ride_id}/offers/driver-assent")
def assent_to_fare(ride_id: int, body: DriverAssent, user=Depends(require_approved_driver)):
    with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
        _require_commission_current(cur, user["user_id"])
        ride, role = _negotiation_participant(cur, ride_id, user)
        if role != "driver":
            raise HTTPException(403, "A driver must assent to the offer")
        _require_current_offer(cur, ride, ride_id, body.offer_id)
        pickup, destination = _negotiated_route(ride)

    trip = _road_leg(pickup, destination)
    approach = _road_leg(body.driver_location, pickup)
    if trip[1] is None or approach[1] is None:
        raise HTTPException(502, "Road duration is required to check the fare")

    with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
        ride, role = _negotiation_participant(cur, ride_id, user, lock=True)
        if role != "driver":
            raise HTTPException(403, "A driver must assent to the offer")
        offer = _require_current_offer(cur, ride, ride_id, body.offer_id)
        collecting = ride["multi_offer"] and ride["driver_user_id"] is None
        if body.quote_paisa is not None:
            if not collecting:
                raise HTTPException(409, "Driver quote collection is closed")
            offer["amount_paisa"] = body.quote_paisa
        if collecting:
            cur.execute(
                "SELECT amount_paisa, commission_bps FROM ride_driver_quotes "
                "WHERE ride_id = %s AND driver_user_id = %s",
                (ride_id, user["user_id"]),
            )
            existing = cur.fetchone()
            if existing:
                if existing["amount_paisa"] != offer["amount_paisa"]:
                    raise HTTPException(409, "You already sent a quote")
                return _assent_receipt(offer, existing["commission_bps"])
            cur.execute("SELECT count(*) AS total FROM ride_driver_quotes WHERE ride_id = %s", (ride_id,))
            if cur.fetchone()["total"] >= 5:
                raise HTTPException(409, "This ride already has five driver quotes")
        _require_eligible_driver(cur, user["user_id"], ride["vehicle_type"])
        _require_commission_current(cur, user["user_id"])
        fare = _estimate_negotiated_fare(conn, ride, trip, approach)
        commission_bps = fare["commission_bps"]
        if body.expected_commission_bps is not None and body.expected_commission_bps != commission_bps:
            raise HTTPException(409, "Commission changed. Refresh the fare before agreeing.")
        if collecting:
            cur.execute(
                """
                INSERT INTO ride_driver_quotes
                    (ride_id, driver_user_id, amount_paisa, trip_meters, trip_seconds,
                     pickup_meters, pickup_seconds, commission_bps)
                VALUES (%s, %s, %s, %s, %s, %s, %s, %s)
                """,
                (ride_id, user["user_id"], offer["amount_paisa"], *trip, *approach, commission_bps),
            )
            return _assent_receipt(offer, commission_bps)

        if ride["driver_user_id"] is None:
            cur.execute(
                "UPDATE ride_negotiations SET driver_user_id = %s WHERE ride_id = %s",
                (user["user_id"], ride_id),
            )
        cur.execute(
            """
            INSERT INTO ride_driver_assents
                (offer_id, trip_meters, trip_seconds, pickup_meters, pickup_seconds, commission_bps)
            VALUES (%s, %s, %s, %s, %s, %s)
            ON CONFLICT (offer_id) DO UPDATE SET
                trip_meters = EXCLUDED.trip_meters, trip_seconds = EXCLUDED.trip_seconds,
                pickup_meters = EXCLUDED.pickup_meters, pickup_seconds = EXCLUDED.pickup_seconds,
                commission_bps = EXCLUDED.commission_bps,
                accepted_at = clock_timestamp()
            """,
            (body.offer_id, *trip, *approach, commission_bps),
        )
        return _assent_receipt(offer, commission_bps)


def _assent_receipt(offer, commission_bps):
    commission = transport_commission(offer["amount_paisa"], commission_bps)
    return {
        "offer_id": offer["id"],
        "amount_paisa": offer["amount_paisa"],
        "commission_paisa": commission,
        "driver_after_commission_paisa": offer["amount_paisa"] - commission,
    }


class QuoteSelection(BaseModel):
    quote_id: int = Field(strict=True, gt=0, le=9223372036854775807)


@router.post("/{ride_id}/offers/select-driver")
def select_driver_quote(ride_id: int, body: QuoteSelection, user=Depends(current_user)):
    with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
        ride, role = _negotiation_participant(cur, ride_id, user, lock=True)
        if role != "customer":
            raise HTTPException(403, "Only the ride customer can choose the driver")
        if not ride["multi_offer"]:
            raise HTTPException(409, "This ride does not collect driver quotes")
        cur.execute(
            "SELECT * FROM ride_driver_quotes WHERE ride_id = %s AND id = %s",
            (ride_id, body.quote_id),
        )
        quote = cur.fetchone()
        if quote is None:
            raise HTTPException(404, "Driver quote not found")
        if ride["driver_user_id"] is not None:
            if ride["driver_user_id"] == quote["driver_user_id"]:
                return {"status": "selected"}
            raise HTTPException(409, "A driver has already been selected")
        cur.execute("SELECT clock_timestamp() AS now")
        if ride["status"] != "requested" or ride["expires_at"] <= cur.fetchone()["now"]:
            raise HTTPException(409, "Fare negotiation has closed")
        _require_eligible_driver(cur, quote["driver_user_id"], ride["vehicle_type"])
        _require_commission_current(cur, quote["driver_user_id"], customer=True)
        cur.execute(
            "UPDATE ride_negotiations SET driver_user_id = %s WHERE ride_id = %s",
            (quote["driver_user_id"], ride_id),
        )
        offer = _insert_offer(cur, ride_id, "driver", quote["amount_paisa"])
        cur.execute(
            """
            INSERT INTO ride_driver_assents
                (offer_id, trip_meters, trip_seconds, pickup_meters, pickup_seconds, commission_bps)
            VALUES (%s, %s, %s, %s, %s, %s)
            """,
            (offer["id"], quote["trip_meters"], quote["trip_seconds"], quote["pickup_meters"],
             quote["pickup_seconds"], quote["commission_bps"]),
        )
        return {"status": "selected"}


@router.post("/{ride_id}/offers/lock")
def lock_customer_fare(ride_id: int, body: OfferSelection, user=Depends(current_user)):
    try:
        with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
            cur.execute("LOCK TABLE rides IN ROW EXCLUSIVE MODE")
            ride, role = _negotiation_participant(cur, ride_id, user, lock=True)
            if role != "customer":
                raise HTTPException(403, "Only the ride customer can lock the fare")

            agreement = _fare_agreement(cur, ride_id)
            if agreement is not None:
                if agreement["offer_id"] != body.offer_id:
                    raise HTTPException(409, "A different fare is already locked")
                return agreement

            offer = _require_current_offer(cur, ride, ride_id, body.offer_id)
            cur.execute(
                """
                SELECT trip_meters, trip_seconds, pickup_meters, pickup_seconds, commission_bps
                FROM ride_driver_assents WHERE offer_id = %s
                """,
                (body.offer_id,),
            )
            assent = cur.fetchone()
            driver_id = ride["driver_user_id"]
            if driver_id is None or assent is None:
                raise HTTPException(409, "Driver assent is required for this offer")
            _require_eligible_driver(cur, driver_id, ride["vehicle_type"])
            _require_commission_current(cur, driver_id, customer=True)
            fare = _estimate_negotiated_fare(
                conn, ride,
                (assent["trip_meters"], assent["trip_seconds"]),
                (assent["pickup_meters"], assent["pickup_seconds"]),
            )
            if assent["commission_bps"] != fare["commission_bps"]:
                raise HTTPException(409, "Commission changed. Driver assent is required again.")
            cur.execute(
                """
                INSERT INTO ride_fare_agreements
                    (ride_id, offer_id, amount_paisa, minimum_sustainable_paisa,
                     commission_paisa, commission_bps, fare_rule_id, return_rule_id)
                VALUES (%s, %s, %s, %s, %s, %s, %s, %s)
                RETURNING offer_id, amount_paisa, commission_paisa, locked_at
                """,
                (ride_id, body.offer_id, offer["amount_paisa"],
                 fare["minimum_sustainable_paisa"],
                 transport_commission(offer["amount_paisa"], fare["commission_bps"]),
                 fare["commission_bps"], fare["rule_id"], fare.get("return_rule_id")),
            )
            agreement = cur.fetchone()
            cur.execute(
                """
                UPDATE rides SET driver_user_id = %s, status = 'accepted',
                                 accepted_at = clock_timestamp()
                WHERE id = %s
                """,
                (driver_id, ride_id),
            )
            return agreement
    except UniqueViolation:
        raise HTTPException(409, "The driver already has an active ride") from None


@router.get("/driver-quotes")
def list_driver_quotes(
    before_id: int | None = Query(default=None, gt=0, le=9223372036854775807),
    limit: int = Query(default=50, ge=1, le=100),
    user=Depends(require_approved_driver),
):
    with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
        cur.execute(
            """
            SELECT quote.id, quote.ride_id, quote.amount_paisa,
                CASE
                    WHEN negotiation.customer_cancelled_at IS NOT NULL THEN 'cancelled'
                    WHEN negotiation.driver_user_id <> quote.driver_user_id THEN 'not_selected'
                    WHEN negotiation.driver_user_id = quote.driver_user_id
                         AND ride.status IN ('accepted', 'in_progress', 'completed') THEN ride.status
                    WHEN ride.status <> 'requested' OR negotiation.expires_at <= statement_timestamp()
                        THEN 'closed'
                    WHEN negotiation.driver_user_id = quote.driver_user_id THEN 'selected'
                    ELSE 'pending'
                END AS outcome
            FROM ride_driver_quotes AS quote
            JOIN ride_negotiations AS negotiation ON negotiation.ride_id = quote.ride_id
            JOIN rides AS ride ON ride.id = quote.ride_id
            WHERE quote.driver_user_id = %s AND quote.id <= %s
            ORDER BY quote.id DESC
            LIMIT %s
            """,
            (user["user_id"], 9223372036854775807 if before_id is None else before_id - 1,
             limit + 1),
        )
        quotes = cur.fetchall()
    return {
        "quotes": quotes[:limit],
        "next_before_id": quotes[limit - 1]["id"] if len(quotes) > limit else None,
    }


@router.get("/driver-commission")
def list_driver_commission(
    before_id: int | None = Query(default=None, gt=0, le=9223372036854775807),
    limit: int = Query(default=50, ge=1, le=100),
    user=Depends(current_user),
):
    if "driver" not in user["roles"]:
        raise HTTPException(403, "Driver account required")
    with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
        cur.execute(
            """
            SELECT id, ride_id, transportation_fare_paisa, commission_paisa, recorded_at, paid_at,
                   recorded_at + INTERVAL '168 hours' AS due_at
            FROM driver_commission_ledger
            WHERE driver_user_id = %s AND id <= %s
            ORDER BY id DESC
            LIMIT %s
            """,
            (user["user_id"], 9223372036854775807 if before_id is None else before_id - 1,
             limit + 1),
        )
        entries = cur.fetchall()
        cur.execute(
            """
            SELECT COALESCE(sum(commission_paisa), 0) AS unpaid_paisa,
                   min(recorded_at) + INTERVAL '168 hours' AS next_due_at,
                   COALESCE(min(recorded_at) <= statement_timestamp() - INTERVAL '168 hours',
                            false) AS rides_locked
            FROM driver_commission_ledger
            WHERE driver_user_id = %s AND paid_at IS NULL AND commission_paisa > 0
            """,
            (user["user_id"],),
        )
        balance = cur.fetchone()
    return {
        "balance": balance,
        "entries": entries[:limit],
        "next_before_id": entries[limit - 1]["id"] if len(entries) > limit else None,
    }


class WaitingRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    minutes: int = Field(strict=True, ge=1, le=1440)


class ChargeDecision(BaseModel):
    model_config = ConfigDict(extra="forbid")

    decision: Literal["approved", "declined"]


WAITING_COLUMNS = """
    minutes, rate_paisa_per_minute, amount_paisa, status, requested_at, resolved_at
"""


def _ride_charge_context(cur, ride_id, user, *, lock=False):
    statement = """
        SELECT ride.status, ride.customer_user_id, ride.driver_user_id,
               ride.dropoff, ride.booking_mode, ride.vehicle_type,
               ride.pickup_latitude, ride.pickup_longitude,
               agreement.fare_rule_id, agreement.amount_paisa AS original_fare_paisa,
               agreement.offer_id, agreement.commission_bps, rule.waiting_paisa_per_minute,
               COALESCE(change.fare_paisa, agreement.amount_paisa) AS fare_paisa
        FROM rides AS ride
        LEFT JOIN ride_fare_agreements AS agreement ON agreement.ride_id = ride.id
        LEFT JOIN fare_rules AS rule ON rule.id = agreement.fare_rule_id
        LEFT JOIN ride_destination_changes AS change
            ON change.ride_id = ride.id AND change.status = 'approved'
        WHERE ride.id = %s
          AND ((%s AND ride.customer_user_id = %s) OR (%s AND ride.driver_user_id = %s))
    """
    if lock:
        statement += " FOR UPDATE OF ride"
    uid = user["user_id"]
    roles = user["roles"]
    approved_driver = "driver" in roles and user["driver_approval"] == "approved"
    cur.execute(statement, (ride_id, "customer" in roles, uid, approved_driver, uid))
    ride = cur.fetchone()
    if ride is None:
        raise HTTPException(404, "Ride not found")
    return ride


def _waiting_request(cur, ride_id):
    cur.execute(
        "SELECT " + WAITING_COLUMNS + " FROM ride_waiting_requests WHERE ride_id = %s",
        (ride_id,),
    )
    return cur.fetchone()


@router.get("/{ride_id}/waiting")
def get_waiting_charge(ride_id: int, user=Depends(current_user)):
    with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
        cur.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
        ride = _ride_charge_context(cur, ride_id, user)
        request = _waiting_request(cur, ride_id)
        approved = request["amount_paisa"] if request and request["status"] == "approved" else 0
        fare = ride["fare_paisa"]
        return {
            "request": request,
            "fare_paisa": fare,
            "total_paisa": fare + approved if fare is not None else None,
            "can_request": (
                ride["driver_user_id"] == user["user_id"] and ride["status"] == "in_progress"
                and bool(ride["waiting_paisa_per_minute"]) and request is None
                and ride["customer_user_id"] is not None
            ),
        }


@router.post("/{ride_id}/waiting")
def request_waiting_charge(
    ride_id: int, body: WaitingRequest, user=Depends(require_approved_driver),
):
    with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
        ride = _ride_charge_context(cur, ride_id, user, lock=True)
        if ride["driver_user_id"] != user["user_id"]:
            raise HTTPException(403, "Only the assigned driver can request waiting charges")

        request = _waiting_request(cur, ride_id)
        if request is not None:
            if request["minutes"] == body.minutes:
                return request
            raise HTTPException(409, "A waiting request already exists for this ride")

        rate = ride["waiting_paisa_per_minute"]
        if ride["status"] != "in_progress" or not rate or ride["customer_user_id"] is None:
            raise HTTPException(409, "Waiting charges are unavailable for this ride")

        cur.execute(
            """
            INSERT INTO ride_waiting_requests (ride_id, minutes, rate_paisa_per_minute)
            VALUES (%s, %s, %s)
            RETURNING
            """ + WAITING_COLUMNS,
            (ride_id, body.minutes, rate),
        )
        return cur.fetchone()


@router.post("/{ride_id}/waiting/decision")
def decide_waiting_charge(ride_id: int, body: ChargeDecision, user=Depends(current_user)):
    with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
        ride = _ride_charge_context(cur, ride_id, user, lock=True)
        if ride["customer_user_id"] != user["user_id"] or "customer" not in user["roles"]:
            raise HTTPException(403, "Only the ride customer can decide waiting charges")
        request = _waiting_request(cur, ride_id)
        if request is None:
            raise HTTPException(404, "Waiting request not found")
        if request["status"] == body.decision:
            return request
        if ride["status"] != "in_progress" or request["status"] != "pending":
            raise HTTPException(409, "This waiting request is closed")

        cur.execute(
            """
            UPDATE ride_waiting_requests
            SET status = %s, resolved_at = clock_timestamp()
            WHERE ride_id = %s
            RETURNING
            """ + WAITING_COLUMNS,
            (body.decision, ride_id),
        )
        return cur.fetchone()


class DestinationChange(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    dropoff: str = Field(min_length=1, max_length=500)
    destination: RoutePoint


DESTINATION_COLUMNS = """
    original_dropoff, proposed_dropoff, latitude, longitude,
    fare_paisa, commission_paisa, status, requested_at, resolved_at
"""


def _destination_change(cur, ride_id):
    cur.execute(
        "SELECT " + DESTINATION_COLUMNS + " FROM ride_destination_changes WHERE ride_id = %s",
        (ride_id,),
    )
    return cur.fetchone()


def _can_propose_destination(ride, uid):
    return (
        ride["driver_user_id"] == uid and ride["customer_user_id"] is not None
        and ride["status"] == "in_progress" and ride["fare_rule_id"] is not None
        and ride["pickup_latitude"] is not None and ride["pickup_longitude"] is not None
    )


@router.get("/{ride_id}/destination-change")
def get_destination_change(ride_id: int, user=Depends(current_user)):
    with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
        cur.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
        ride = _ride_charge_context(cur, ride_id, user)
        change = _destination_change(cur, ride_id)
        return {
            "request": change,
            "original_fare_paisa": ride["original_fare_paisa"],
            "fare_paisa": ride["fare_paisa"],
            "can_request": change is None and _can_propose_destination(ride, user["user_id"]),
        }


@router.post("/{ride_id}/destination-change")
def propose_destination_change(
    ride_id: int, body: DestinationChange, user=Depends(require_approved_driver),
):
    destination = body.destination
    with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
        ride = _ride_charge_context(cur, ride_id, user)
        if not _can_propose_destination(ride, user["user_id"]):
            raise HTTPException(409, "Destination changes are unavailable for this ride")
        pickup = RoutePoint(latitude=ride["pickup_latitude"], longitude=ride["pickup_longitude"])

    distance, duration = _road_leg(pickup, destination)
    with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
        ride = _ride_charge_context(cur, ride_id, user, lock=True)
        if not _can_propose_destination(ride, user["user_id"]):
            raise HTTPException(409, "Destination changes are unavailable for this ride")
        change = _destination_change(cur, ride_id)
        if change is not None:
            if (change["proposed_dropoff"], change["latitude"], change["longitude"]) == (
                body.dropoff, destination.latitude, destination.longitude,
            ):
                return change
            raise HTTPException(409, "A destination change already exists for this ride")

        cur.execute(
            "SELECT pickup_meters, pickup_seconds FROM ride_driver_assents WHERE offer_id = %s",
            (ride["offer_id"],),
        )
        assent = cur.fetchone()
        fare = estimate_fare(
            conn, ride["booking_mode"], ride["vehicle_type"], distance, duration,
            pickup=(pickup.latitude, pickup.longitude),
            destination=(destination.latitude, destination.longitude),
            driver_pickup=(assent["pickup_meters"], assent["pickup_seconds"]) if assent else None,
            locked_rule_id=ride["fare_rule_id"],
            commission_bps=ride["commission_bps"],
        )
        if fare is None:
            raise HTTPException(409, "A fare could not be calculated for the new destination")
        amount = max(ride["original_fare_paisa"], fare["amount_paisa"])
        if amount > 2147483647:
            raise HTTPException(409, "The revised fare is above the supported limit")

        cur.execute(
            """
            INSERT INTO ride_destination_changes
                (ride_id, original_dropoff, proposed_dropoff, latitude, longitude,
                 fare_paisa, commission_paisa, return_rule_id)
            VALUES (%s, %s, %s, %s, %s, %s, %s, %s)
            RETURNING
            """ + DESTINATION_COLUMNS,
            (ride_id, ride["dropoff"], body.dropoff, destination.latitude, destination.longitude,
             amount, transport_commission(amount, fare["commission_bps"]), fare.get("return_rule_id")),
        )
        return cur.fetchone()


@router.post("/{ride_id}/destination-change/decision")
def decide_destination_change(ride_id: int, body: ChargeDecision, user=Depends(current_user)):
    with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
        cur.execute("LOCK TABLE rides IN ROW EXCLUSIVE MODE")
        ride = _ride_charge_context(cur, ride_id, user, lock=True)
        if ride["customer_user_id"] != user["user_id"] or "customer" not in user["roles"]:
            raise HTTPException(403, "Only the ride customer can decide destination changes")
        change = _destination_change(cur, ride_id)
        if change is None:
            raise HTTPException(404, "Destination change not found")
        if change["status"] == body.decision:
            return change
        if ride["status"] != "in_progress" or change["status"] != "pending":
            raise HTTPException(409, "This destination change is closed")

        if body.decision == "approved":
            cur.execute(
                "UPDATE rides SET dropoff = %s WHERE id = %s",
                (change["proposed_dropoff"], ride_id),
            )
        cur.execute(
            """
            UPDATE ride_destination_changes
            SET status = %s, resolved_at = clock_timestamp()
            WHERE ride_id = %s
            RETURNING
            """ + DESTINATION_COLUMNS,
            (body.decision, ride_id),
        )
        return cur.fetchone()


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
        # Acquire the write lock before the row lock to match account deletion.
        conn.execute("LOCK TABLE rides IN ROW EXCLUSIVE MODE")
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
            if target == "completed":
                cur.execute(
                    """
                    UPDATE ride_destination_changes
                    SET status = 'expired', resolved_at = clock_timestamp()
                    WHERE ride_id = %s AND status = 'pending'
                    """,
                    (ride_id,),
                )
                cur.execute(
                    """
                    UPDATE ride_waiting_requests
                    SET status = 'expired', resolved_at = clock_timestamp()
                    WHERE ride_id = %s AND status = 'pending'
                    """,
                    (ride_id,),
                )
                cur.execute(
                    """
                    INSERT INTO driver_commission_ledger
                        (ride_id, driver_user_id, transportation_fare_paisa, commission_paisa)
                    SELECT agreement.ride_id, %s,
                           COALESCE(change.fare_paisa, agreement.amount_paisa),
                           COALESCE(change.commission_paisa, agreement.commission_paisa)
                    FROM ride_fare_agreements AS agreement
                    LEFT JOIN ride_destination_changes AS change
                        ON change.ride_id = agreement.ride_id AND change.status = 'approved'
                    WHERE agreement.ride_id = %s
                    """,
                    (driver_id, ride_id),
                )
    return {"status": target}
