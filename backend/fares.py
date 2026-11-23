from decimal import Decimal, ROUND_HALF_UP
from typing import Literal

BookingMode = Literal["local_city", "city_to_city"]
VehicleType = Literal[
    "bike", "rickshaw", "non_ac_car", "ac_car", "loader_rickshaw", "shehzore"
]


def estimate_fare(conn, booking_mode, vehicle_type, distance_meters):
    rule = conn.execute(
        """
        SELECT id, base_paisa, per_kilometer_paisa, minimum_paisa
        FROM fare_rules
        WHERE booking_mode = %s AND vehicle_type = %s
          AND effective_from <= NOW()
        ORDER BY effective_from DESC
        LIMIT 1
        """,
        (booking_mode, vehicle_type),
    ).fetchone()
    if rule is None:
        return None

    rule_id, base, per_kilometer, minimum = rule
    kilometers = Decimal(str(distance_meters)) / 1000
    fare = max(Decimal(minimum), base + kilometers * per_kilometer)
    return {
        "currency": "PKR",
        "amount_paisa": int(fare.to_integral_value(rounding=ROUND_HALF_UP)),
        "rule_id": rule_id,
    }
