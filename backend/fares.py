from decimal import Decimal, ROUND_CEILING, ROUND_HALF_UP
from typing import Literal

BookingMode = Literal["local_city", "city_to_city"]
VehicleType = Literal[
    "bike", "rickshaw", "non_ac_car", "ac_car", "loader_rickshaw", "shehzore"
]


DEFAULT_COMMISSION_BPS = 1000


def transport_commission(agreed_fare_paisa, commission_bps=DEFAULT_COMMISSION_BPS):
    commission = Decimal(agreed_fare_paisa) * commission_bps / 10000
    return int(commission.to_integral_value(rounding=ROUND_HALF_UP))


def sustainable_fare(required_driver_paisa, commission_bps=DEFAULT_COMMISSION_BPS):
    gross = Decimal(required_driver_paisa) * 10000 / (10000 - commission_bps)
    floor = int(gross.to_integral_value(rounding=ROUND_CEILING))
    # Commission is rounded separately, so verify the actual net in paisa.
    if floor - transport_commission(floor, commission_bps) < required_driver_paisa:
        floor += 1
    return floor


def _intercity_return_rule(conn, vehicle_type, pickup, destination):
    matches = conn.execute(
        """
        SELECT id, empty_return_meters, empty_return_seconds,
               return_passenger_probability, return_cost_factor
        FROM (
            SELECT DISTINCT ON (route_key) *
            FROM intercity_return_rules
            WHERE vehicle_type = %s AND effective_from <= NOW()
            ORDER BY route_key, effective_from DESC
        ) AS current_rules
        WHERE origin_latitudes @> %s::numeric
          AND origin_longitudes @> %s::numeric
          AND destination_latitudes @> %s::numeric
          AND destination_longitudes @> %s::numeric
        LIMIT 2
        """,
        (vehicle_type, *pickup, *destination),
    ).fetchall()
    return matches[0] if len(matches) == 1 else None


def estimate_fare(
    conn, booking_mode, vehicle_type, distance_meters, duration_seconds,
    *, pickup=None, destination=None, driver_pickup=None, locked_rule_id=None,
):
    if duration_seconds is None:
        return None

    rule = conn.execute(
        """
        SELECT rule.id, rule.base_paisa, rule.per_kilometer_paisa, rule.minimum_paisa, rule.commission_bps,
               cost.fuel_liters_per_100_km, cost.fuel_paisa_per_liter,
               cost.maintenance_paisa_per_km, cost.tyres_paisa_per_km,
               cost.depreciation_paisa_per_km, cost.earnings_paisa_per_hour,
               cost.pickup_allowance_meters, cost.pickup_allowance_seconds
        FROM (
            SELECT id, base_paisa, per_kilometer_paisa, minimum_paisa, commission_bps
            FROM fare_rules
            WHERE booking_mode = %s AND vehicle_type = %s
              AND effective_from <= NOW()
              AND (%s::bigint IS NULL OR id = %s)
            ORDER BY effective_from DESC
            LIMIT 1
        ) AS rule
        JOIN driver_cost_rules AS cost ON cost.fare_rule_id = rule.id
        """,
        (booking_mode, vehicle_type, locked_rule_id, locked_rule_id),
    ).fetchone()
    if rule is None:
        return None

    (rule_id, base, per_kilometer, minimum, commission_bps, fuel_liters, fuel_price,
     maintenance, tyres, depreciation, hourly_earnings, pickup_meters,
     pickup_seconds) = rule
    if driver_pickup is not None:
        actual_meters, actual_seconds = (Decimal(str(value)) for value in driver_pickup)
        pickup_meters = max(pickup_meters, actual_meters)
        pickup_seconds = max(pickup_seconds, actual_seconds)
    kilometers = Decimal(str(distance_meters)) / 1000
    covered_kilometers = kilometers + Decimal(pickup_meters) / 1000
    covered_hours = (Decimal(str(duration_seconds)) + pickup_seconds) / 3600
    return_rule_id = None
    if booking_mode == "city_to_city":
        if pickup is None or destination is None:
            return None
        return_rule = _intercity_return_rule(conn, vehicle_type, pickup, destination)
        if return_rule is None:
            return None
        return_rule_id, empty_meters, empty_seconds, passenger_probability, cost_factor = return_rule
        expected_share = (1 - passenger_probability) * cost_factor
        covered_kilometers += Decimal(empty_meters) * expected_share / 1000
        covered_hours += Decimal(empty_seconds) * expected_share / 3600
    running_cost = fuel_liters * fuel_price / 100 + maintenance + tyres + depreciation
    required = covered_kilometers * running_cost + covered_hours * hourly_earnings
    floor = sustainable_fare(required, commission_bps)
    fare = max(Decimal(minimum), base + kilometers * per_kilometer)
    amount = max(floor, int(fare.to_integral_value(rounding=ROUND_HALF_UP)))
    commission = transport_commission(amount, commission_bps)
    result = {
        "currency": "PKR",
        "amount_paisa": amount,
        "rule_id": rule_id,
        "commission_bps": commission_bps,
        "minimum_sustainable_paisa": floor,
        "commission_paisa": commission,
        "driver_after_commission_paisa": amount - commission,
    }
    if return_rule_id is not None:
        result["return_rule_id"] = return_rule_id
    return result
