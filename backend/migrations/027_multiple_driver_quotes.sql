BEGIN;

ALTER TABLE ride_negotiations ADD COLUMN multi_offer BOOLEAN NOT NULL DEFAULT FALSE;

CREATE TABLE ride_driver_quotes (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    ride_id BIGINT NOT NULL REFERENCES ride_negotiations(ride_id) ON DELETE CASCADE,
    driver_user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    amount_paisa INTEGER NOT NULL CHECK (amount_paisa > 0),
    trip_meters DOUBLE PRECISION NOT NULL,
    trip_seconds DOUBLE PRECISION NOT NULL,
    pickup_meters DOUBLE PRECISION NOT NULL,
    pickup_seconds DOUBLE PRECISION NOT NULL,
    commission_bps INTEGER NOT NULL CHECK (commission_bps BETWEEN 0 AND 9999),
    UNIQUE (ride_id, driver_user_id)
);

COMMIT;
