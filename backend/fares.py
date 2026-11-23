from decimal import Decimal, ROUND_CEILING, ROUND_HALF_UP
from typing import Literal

BookingMode = Literal["local_city", "city_to_city"]
VehicleType = Literal[
    "bike", "rickshaw", "non_ac_car", "ac_car", "loader_rickshaw", "shehzore"
]


COMMISSION_RATE = Decimal("0.10")


def transport_commission(agreed_fare_paisa):
    commission = Decimal(agreed_fare_paisa) * COMMISSION_RATE
    return int(commission.to_integral_value(rounding=ROUND_HALF_UP))


def sustainable_fare(required_driver_paisa):
    gross = required_driver_paisa / (1 - COMMISSION_RATE)
    floor = int(gross.to_integral_value(rounding=ROUND_CEILING))
    # Commission is rounded separately, so verify the actual net in paisa.
    if floor - transport_commission(floor) < required_driver_paisa:
        floor += 1
    return floor


def estimate_fare(conn, booking_mode, vehicle_type, distance_meters, duration_seconds):
    # Intercity estimates need a route-specific return cost before they can be shown.
    if booking_mode != "local_city" or duration_seconds is None:
        return None

    rule = conn.execute(
        """
        SELECT rule.id, rule.base_paisa, rule.per_kilometer_paisa, rule.minimum_paisa,
               cost.fuel_liters_per_100_km, cost.fuel_paisa_per_liter,
               cost.maintenance_paisa_per_km, cost.tyres_paisa_per_km,
               cost.depreciation_paisa_per_km, cost.earnings_paisa_per_hour,
               cost.pickup_allowance_meters, cost.pickup_allowance_seconds
        FROM (
            SELECT id, base_paisa, per_kilometer_paisa, minimum_paisa
            FROM fare_rules
            WHERE booking_mode = %s AND vehicle_type = %s
              AND effective_from <= NOW()
            ORDER BY effective_from DESC
            LIMIT 1
        ) AS rule
        JOIN driver_cost_rules AS cost ON cost.fare_rule_id = rule.id
        """,
        (booking_mode, vehicle_type),
    ).fetchone()
    if rule is None:
        return None

    (rule_id, base, per_kilometer, minimum, fuel_liters, fuel_price,
     maintenance, tyres, depreciation, hourly_earnings, pickup_meters,
     pickup_seconds) = rule
    kilometers = Decimal(str(distance_meters)) / 1000
    covered_kilometers = kilometers + Decimal(pickup_meters) / 1000
    covered_hours = (Decimal(str(duration_seconds)) + pickup_seconds) / 3600
    running_cost = fuel_liters * fuel_price / 100 + maintenance + tyres + depreciation
    required = covered_kilometers * running_cost + covered_hours * hourly_earnings
    floor = sustainable_fare(required)
    fare = max(Decimal(minimum), base + kilometers * per_kilometer)
    amount = max(floor, int(fare.to_integral_value(rounding=ROUND_HALF_UP)))
    commission = transport_commission(amount)
    return {
        "currency": "PKR",
        "amount_paisa": amount,
        "rule_id": rule_id,
        "minimum_sustainable_paisa": floor,
        "commission_paisa": commission,
        "driver_after_commission_paisa": amount - commission,
    }
