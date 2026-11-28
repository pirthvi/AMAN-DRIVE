from datetime import date
from decimal import Decimal
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Path
from psycopg.rows import dict_row
from psycopg.types.range import Range
from pydantic import BaseModel, ConfigDict, Field, StringConstraints, model_validator

from auth import connect_db, current_admin
from fares import BookingMode, DEFAULT_COMMISSION_BPS, VehicleType

router = APIRouter(prefix="/admin/pricing", tags=["Admin pricing"])

Nonnegative = Annotated[int, Field(strict=True, ge=0, le=2147483647)]
RuleId = Annotated[int, Field(strict=True, gt=0, le=9223372036854775807)]
PathId = Annotated[int, Path(gt=0, le=9223372036854775807)]


class FareRuleUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_rule_id: RuleId | None
    base_paisa: Nonnegative
    per_kilometer_paisa: Nonnegative
    minimum_paisa: Nonnegative
    commission_bps: Annotated[int, Field(strict=True, ge=DEFAULT_COMMISSION_BPS, le=DEFAULT_COMMISSION_BPS)] = DEFAULT_COMMISSION_BPS
    waiting_paisa_per_minute: Nonnegative | None = None
    fuel_liters_per_100_km: Decimal = Field(ge=0, le=100, decimal_places=4)
    fuel_paisa_per_liter: Nonnegative
    maintenance_paisa_per_km: Nonnegative
    tyres_paisa_per_km: Nonnegative
    depreciation_paisa_per_km: Nonnegative
    earnings_paisa_per_hour: Annotated[int, Field(strict=True, gt=0, le=2147483647)]
    pickup_allowance_meters: Nonnegative
    pickup_allowance_seconds: Nonnegative


def require_pricing_admin(user=Depends(current_admin)):
    if not user["can_manage_pricing"]:
        raise HTTPException(403, "Pricing admin access required")
    return user


def current_rule(conn, mode, vehicle):
    return conn.execute(
        """
        SELECT rule.id, rule.booking_mode, rule.vehicle_type, rule.effective_from,
               rule.base_paisa, rule.per_kilometer_paisa, rule.minimum_paisa,
               rule.waiting_paisa_per_minute,
               %s AS commission_bps,
               cost.fuel_liters_per_100_km, cost.fuel_paisa_per_liter,
               cost.maintenance_paisa_per_km, cost.tyres_paisa_per_km,
               cost.depreciation_paisa_per_km, cost.earnings_paisa_per_hour,
               cost.pickup_allowance_meters, cost.pickup_allowance_seconds
        FROM fare_rules AS rule
        LEFT JOIN driver_cost_rules AS cost ON cost.fare_rule_id = rule.id
        WHERE rule.booking_mode = %s AND rule.vehicle_type = %s
          AND rule.effective_from <= clock_timestamp()
        ORDER BY rule.effective_from DESC
        LIMIT 1
        """,
        (DEFAULT_COMMISSION_BPS, mode, vehicle),
    ).fetchone()


@router.get("/fare-rules/{mode}/{vehicle}", dependencies=[Depends(require_pricing_admin)])
def get_fare_rule(mode: BookingMode, vehicle: VehicleType):
    with connect_db() as conn:
        conn.row_factory = dict_row
        return {"rule": current_rule(conn, mode, vehicle)}


@router.post("/fare-rules/{mode}/{vehicle}", status_code=201)
def create_fare_rule(
    mode: BookingMode, vehicle: VehicleType, body: FareRuleUpdate,
    admin=Depends(require_pricing_admin),
):
    with connect_db() as conn:
        conn.row_factory = dict_row
        conn.execute("LOCK TABLE fare_rules IN SHARE ROW EXCLUSIVE MODE")
        previous = current_rule(conn, mode, vehicle)
        if body.expected_rule_id != (previous["id"] if previous else None):
            raise HTTPException(409, "Pricing changed. Refresh the rule and retry.")

        waiting_rate = body.waiting_paisa_per_minute
        if previous is not None and "waiting_paisa_per_minute" not in body.model_fields_set:
            waiting_rate = previous["waiting_paisa_per_minute"]

        row = conn.execute(
            """
            INSERT INTO fare_rules
                (booking_mode, vehicle_type, base_paisa, per_kilometer_paisa,
                 minimum_paisa, waiting_paisa_per_minute, commission_bps, effective_from)
            VALUES (%s, %s, %s, %s, %s, %s, %s, clock_timestamp())
            RETURNING id, effective_from
            """,
            (mode, vehicle, body.base_paisa, body.per_kilometer_paisa, body.minimum_paisa,
             waiting_rate, DEFAULT_COMMISSION_BPS),
        ).fetchone()
        conn.execute(
            """
            INSERT INTO driver_cost_rules
                (fare_rule_id, fuel_liters_per_100_km, fuel_paisa_per_liter,
                 maintenance_paisa_per_km, tyres_paisa_per_km, depreciation_paisa_per_km,
                 earnings_paisa_per_hour, pickup_allowance_meters, pickup_allowance_seconds)
            VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s)
            """,
            (row["id"], body.fuel_liters_per_100_km, body.fuel_paisa_per_liter,
             body.maintenance_paisa_per_km, body.tyres_paisa_per_km,
             body.depreciation_paisa_per_km, body.earnings_paisa_per_hour,
             body.pickup_allowance_meters, body.pickup_allowance_seconds),
        )
        conn.execute(
            "INSERT INTO fare_rule_admin_audit (fare_rule_id, admin_user_id) VALUES (%s, %s)",
            (row["id"], admin["user_id"]),
        )
        return {"rule": current_rule(conn, mode, vehicle)}


class RouteArea(BaseModel):
    model_config = ConfigDict(extra="forbid")

    south: Decimal = Field(ge=-90, le=90, decimal_places=8)
    north: Decimal = Field(ge=-90, le=90, decimal_places=8)
    west: Decimal = Field(ge=-180, le=180, decimal_places=8)
    east: Decimal = Field(ge=-180, le=180, decimal_places=8)

    @model_validator(mode="after")
    def ordered_bounds(self):
        if self.south >= self.north or self.west >= self.east:
            raise ValueError("South and west must be below north and east respectively")
        return self

    def ranges(self):
        return Range(self.south, self.north, "[]"), Range(self.west, self.east, "[]")


class ReturnRuleUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_rule_id: RuleId | None
    route_key: Annotated[str, StringConstraints(
        strip_whitespace=True, min_length=1, max_length=80, pattern=r"^[a-z0-9]+(-[a-z0-9]+)*$",
    )]
    origin: RouteArea
    destination: RouteArea
    empty_return_meters: Nonnegative
    empty_return_seconds: Nonnegative
    return_passenger_probability: Decimal = Field(ge=0, le=1, decimal_places=4)
    return_cost_factor: Decimal = Field(ge=0, le=1, decimal_places=4)


CURRENT_RETURN_RULES = """
    SELECT DISTINCT ON (route_key) *
    FROM intercity_return_rules
    WHERE vehicle_type = %s AND effective_from <= clock_timestamp()
    ORDER BY route_key, effective_from DESC
"""

RETURN_RULE_FIELDS = """
    id, route_key, vehicle_type, effective_from,
    json_build_object(
        'south', lower(origin_latitudes), 'north', upper(origin_latitudes),
        'west', lower(origin_longitudes), 'east', upper(origin_longitudes)
    ) AS origin,
    json_build_object(
        'south', lower(destination_latitudes), 'north', upper(destination_latitudes),
        'west', lower(destination_longitudes), 'east', upper(destination_longitudes)
    ) AS destination,
    empty_return_meters, empty_return_seconds, return_passenger_probability, return_cost_factor
"""


@router.get("/return-rules/{vehicle}", dependencies=[Depends(require_pricing_admin)])
def list_return_rules(vehicle: VehicleType):
    with connect_db() as conn:
        conn.row_factory = dict_row
        rows = conn.execute(
            "SELECT " + RETURN_RULE_FIELDS + " FROM (" + CURRENT_RETURN_RULES
            + ") AS current_rules ORDER BY route_key",
            (vehicle,),
        ).fetchall()
        return {"rules": rows}


@router.post("/return-rules/{vehicle}", status_code=201)
def create_return_rule(
    vehicle: VehicleType, body: ReturnRuleUpdate, admin=Depends(require_pricing_admin),
):
    bounds = (*body.origin.ranges(), *body.destination.ranges())
    with connect_db() as conn:
        conn.row_factory = dict_row
        conn.execute("LOCK TABLE intercity_return_rules IN SHARE ROW EXCLUSIVE MODE")
        current = conn.execute(
            "SELECT id FROM (" + CURRENT_RETURN_RULES + ") AS current_rules WHERE route_key = %s",
            (vehicle, body.route_key),
        ).fetchone()
        if body.expected_rule_id != (current["id"] if current else None):
            raise HTTPException(409, "Return rules changed. Refresh the rules and retry.")

        conflict = conn.execute(
            "SELECT route_key FROM (" + CURRENT_RETURN_RULES + """) AS current_rules
            WHERE route_key <> %s
              AND origin_latitudes && %s::numrange AND origin_longitudes && %s::numrange
              AND destination_latitudes && %s::numrange AND destination_longitudes && %s::numrange
            LIMIT 1
            """,
            (vehicle, body.route_key, *bounds),
        ).fetchone()
        if conflict:
            raise HTTPException(409, "This route overlaps " + conflict["route_key"])

        row = conn.execute(
            """
            INSERT INTO intercity_return_rules
                (route_key, vehicle_type, origin_latitudes, origin_longitudes,
                 destination_latitudes, destination_longitudes, empty_return_meters,
                 empty_return_seconds, return_passenger_probability, return_cost_factor,
                 effective_from)
            VALUES (%s, %s, %s::numrange, %s::numrange, %s::numrange, %s::numrange,
                    %s, %s, %s, %s, clock_timestamp())
            RETURNING
            """ + RETURN_RULE_FIELDS,
            (body.route_key, vehicle, *bounds, body.empty_return_meters,
             body.empty_return_seconds, body.return_passenger_probability, body.return_cost_factor),
        ).fetchone()
        conn.execute(
            "INSERT INTO return_rule_admin_audit (return_rule_id, admin_user_id) VALUES (%s, %s)",
            (row["id"], admin["user_id"]),
        )
        return {"rule": row}


@router.get("/daily-driver-report", dependencies=[Depends(require_pricing_admin)])
def daily_driver_report(day: date | None = None):
    with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
        cur.execute(
            "SELECT COALESCE(%s, (now() AT TIME ZONE 'Asia/Karachi')::date) AS day",
            (day,),
        )
        day = cur.fetchone()["day"]
        cur.execute(
            """
            WITH bounds AS (
                SELECT %s::date::timestamp AT TIME ZONE 'Asia/Karachi' AS start_at,
                       (%s::date + 1)::timestamp AT TIME ZONE 'Asia/Karachi' AS end_at
            ), events AS (
                SELECT ride.driver_user_id, 1 AS accepted, 0 AS completed,
                       0 AS recorded, 0 AS fare, 0 AS commission
                FROM rides AS ride CROSS JOIN bounds
                WHERE ride.accepted_at >= start_at AND ride.accepted_at < end_at
                  AND ride.driver_user_id IS NOT NULL
                UNION ALL
                SELECT ride.driver_user_id, 0, 1, (ledger.ride_id IS NOT NULL)::int,
                       COALESCE(ledger.transportation_fare_paisa, 0),
                       COALESCE(ledger.commission_paisa, 0)
                FROM rides AS ride CROSS JOIN bounds
                LEFT JOIN driver_commission_ledger AS ledger ON ledger.ride_id = ride.id
                WHERE ride.completed_at >= start_at AND ride.completed_at < end_at
                  AND ride.driver_user_id IS NOT NULL
            ), totals AS (
                SELECT driver_user_id, sum(accepted) AS accepted_rides,
                       sum(completed) AS completed_rides, sum(recorded) AS recorded_rides,
                       sum(fare) AS fare_paisa, sum(commission) AS commission_paisa
                FROM events
                GROUP BY driver_user_id
            )
            SELECT totals.*, application.details ->> 'full_name' AS driver_name
            FROM totals
            LEFT JOIN driver_applications AS application ON application.user_id = totals.driver_user_id
            ORDER BY driver_name NULLS LAST, driver_user_id
            """,
            (day, day),
        )
        return {"day": day, "drivers": cur.fetchall()}


@router.get("/drivers/{driver_id}/unpaid-commission", dependencies=[Depends(require_pricing_admin)])
def unpaid_driver_commission(driver_id: PathId):
    with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
        cur.execute(
            """
            SELECT id, ride_id, commission_paisa, recorded_at,
                   recorded_at + INTERVAL '168 hours' AS due_at
            FROM driver_commission_ledger
            WHERE driver_user_id = %s AND paid_at IS NULL AND commission_paisa > 0
            ORDER BY recorded_at, id
            LIMIT 100
            """,
            (driver_id,),
        )
        return {"entries": cur.fetchall()}


@router.post("/drivers/{driver_id}/commission/{entry_id}/record-payment")
def record_driver_commission_payment(
    driver_id: PathId, entry_id: PathId, admin=Depends(require_pricing_admin)
):
    with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
        cur.execute(
            """
            UPDATE driver_commission_ledger
            SET paid_at = clock_timestamp(), recorded_paid_by = %s
            WHERE id = %s AND driver_user_id = %s AND commission_paisa > 0 AND paid_at IS NULL
            RETURNING id, paid_at
            """,
            (admin["user_id"], entry_id, driver_id),
        )
        entry = cur.fetchone()
        if entry is None:
            cur.execute(
                """
                SELECT id, paid_at FROM driver_commission_ledger
                WHERE id = %s AND driver_user_id = %s AND paid_at IS NOT NULL
                """,
                (entry_id, driver_id),
            )
            entry = cur.fetchone()
        if entry is None:
            raise HTTPException(404, "Driver commission entry not found")
        return entry


@router.get("/overdue-driver-commission", dependencies=[Depends(require_pricing_admin)])
def overdue_driver_commission():
    with connect_db() as conn, conn.cursor(row_factory=dict_row) as cur:
        cur.execute(
            """
            WITH overdue AS (
                SELECT driver_user_id, sum(commission_paisa) AS overdue_paisa,
                       count(*) AS overdue_entries, min(recorded_at) AS oldest_recorded_at
                FROM driver_commission_ledger
                WHERE driver_user_id IS NOT NULL AND paid_at IS NULL AND commission_paisa > 0
                  AND recorded_at <= statement_timestamp() - INTERVAL '168 hours'
                GROUP BY driver_user_id
            )
            SELECT overdue.*, application.details ->> 'full_name' AS driver_name
            FROM overdue
            LEFT JOIN driver_applications AS application ON application.user_id = overdue.driver_user_id
            ORDER BY oldest_recorded_at, driver_user_id
            """
        )
        return {"drivers": cur.fetchall()}
