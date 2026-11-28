CREATE TABLE ride_waiting_requests (
    ride_id BIGINT PRIMARY KEY REFERENCES ride_fare_agreements(ride_id) ON DELETE CASCADE,
    minutes INTEGER NOT NULL CHECK (minutes BETWEEN 1 AND 1440),
    rate_paisa_per_minute INTEGER NOT NULL CHECK (rate_paisa_per_minute > 0),
    amount_paisa BIGINT GENERATED ALWAYS AS (minutes::bigint * rate_paisa_per_minute) STORED,
    status TEXT NOT NULL DEFAULT 'pending'
        CHECK (status IN ('pending', 'approved', 'declined', 'expired')),
    requested_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    resolved_at TIMESTAMPTZ,
    CHECK ((status = 'pending') = (resolved_at IS NULL))
);
