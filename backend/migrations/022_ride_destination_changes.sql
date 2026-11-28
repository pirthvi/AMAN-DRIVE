CREATE TABLE ride_destination_changes (
    ride_id BIGINT PRIMARY KEY REFERENCES ride_fare_agreements(ride_id) ON DELETE CASCADE,
    original_dropoff TEXT,
    proposed_dropoff TEXT,
    latitude DOUBLE PRECISION CHECK (latitude BETWEEN -90 AND 90),
    longitude DOUBLE PRECISION CHECK (longitude BETWEEN -180 AND 180),
    fare_paisa INTEGER NOT NULL CHECK (fare_paisa > 0),
    commission_paisa INTEGER NOT NULL CHECK (commission_paisa BETWEEN 0 AND fare_paisa),
    return_rule_id BIGINT REFERENCES intercity_return_rules(id),
    status TEXT NOT NULL DEFAULT 'pending'
        CHECK (status IN ('pending', 'approved', 'declined', 'expired')),
    requested_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    resolved_at TIMESTAMPTZ,
    CHECK ((status = 'pending') = (resolved_at IS NULL))
);
