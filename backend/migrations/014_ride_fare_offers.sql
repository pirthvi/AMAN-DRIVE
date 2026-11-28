BEGIN;

CREATE TABLE ride_negotiations (
    ride_id BIGINT PRIMARY KEY REFERENCES rides(id) ON DELETE CASCADE,
    driver_user_id BIGINT REFERENCES users(id) ON DELETE SET NULL,
    expires_at TIMESTAMPTZ NOT NULL
);

CREATE TABLE ride_fare_offers (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    ride_id BIGINT NOT NULL REFERENCES ride_negotiations(ride_id) ON DELETE CASCADE,
    offered_by TEXT NOT NULL CHECK (offered_by IN ('customer', 'driver')),
    amount_paisa INTEGER NOT NULL CHECK (amount_paisa > 0),
    created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);

CREATE INDEX ride_fare_offers_history ON ride_fare_offers (ride_id, id);

COMMIT;
