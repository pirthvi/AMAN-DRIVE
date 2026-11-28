BEGIN;

CREATE TABLE driver_commission_ledger (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    ride_id BIGINT UNIQUE REFERENCES rides(id) ON DELETE SET NULL,
    driver_user_id BIGINT REFERENCES users(id) ON DELETE SET NULL,
    transportation_fare_paisa INTEGER NOT NULL CHECK (transportation_fare_paisa > 0),
    commission_paisa INTEGER NOT NULL CHECK (
        commission_paisa BETWEEN 0 AND transportation_fare_paisa
    ),
    recorded_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);

CREATE INDEX driver_commission_ledger_history ON driver_commission_ledger (driver_user_id, id DESC);

COMMIT;
