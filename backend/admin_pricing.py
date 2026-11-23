import os
from decimal import Decimal
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException
from psycopg.rows import dict_row
from pydantic import BaseModel, ConfigDict, Field

from auth import connect_db, current_user
from fares import BookingMode, VehicleType

router = APIRouter(prefix="/admin/pricing", tags=["Admin pricing"])

Nonnegative = Annotated[int, Field(strict=True, ge=0, le=2147483647)]
RuleId = Annotated[int, Field(strict=True, gt=0, le=9223372036854775807)]


class FareRuleUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_rule_id: RuleId | None
    base_paisa: Nonnegative
    per_kilometer_paisa: Nonnegative
    minimum_paisa: Nonnegative
    fuel_liters_per_100_km: Decimal = Field(ge=0, le=100, decimal_places=4)
    fuel_paisa_per_liter: Nonnegative
    maintenance_paisa_per_km: Nonnegative
    tyres_paisa_per_km: Nonnegative
    depreciation_paisa_per_km: Nonnegative
    earnings_paisa_per_hour: Annotated[int, Field(strict=True, gt=0, le=2147483647)]
    pickup_allowance_meters: Nonnegative
    pickup_allowance_seconds: Nonnegative


def require_pricing_admin(user=Depends(current_user)):
    allowed_ids = {
        entry.strip() for entry in os.getenv("AMAN_PRICING_ADMIN_IDS", "").split(",")
    }
    if str(user["user_id"]) not in allowed_ids:
        raise HTTPException(403, "Pricing admin access required")
    return user


def current_rule(conn, mode, vehicle):
    return conn.execute(
        """
        SELECT rule.id, rule.booking_mode, rule.vehicle_type, rule.effective_from,
               rule.base_paisa, rule.per_kilometer_paisa, rule.minimum_paisa,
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
        (mode, vehicle),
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

        row = conn.execute(
            """
            INSERT INTO fare_rules
                (booking_mode, vehicle_type, base_paisa, per_kilometer_paisa,
                 minimum_paisa, effective_from)
            VALUES (%s, %s, %s, %s, %s, clock_timestamp())
            RETURNING id, effective_from
            """,
            (mode, vehicle, body.base_paisa, body.per_kilometer_paisa, body.minimum_paisa),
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
