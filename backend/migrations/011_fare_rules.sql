CREATE TABLE fare_rules (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    booking_mode TEXT NOT NULL CHECK (booking_mode IN ('local_city', 'city_to_city')),
    vehicle_type TEXT NOT NULL CHECK (vehicle_type IN (
        'bike', 'rickshaw', 'non_ac_car', 'ac_car', 'loader_rickshaw', 'shehzore'
    )),
    base_paisa INTEGER NOT NULL CHECK (base_paisa >= 0),
    per_kilometer_paisa INTEGER NOT NULL CHECK (per_kilometer_paisa >= 0),
    minimum_paisa INTEGER NOT NULL CHECK (minimum_paisa >= 0),
    effective_from TIMESTAMPTZ NOT NULL,
    UNIQUE (booking_mode, vehicle_type, effective_from)
);
