BEGIN;

ALTER TABLE fare_rules ADD COLUMN commission_bps INTEGER NOT NULL DEFAULT 1000
    CHECK (commission_bps BETWEEN 0 AND 9999);

ALTER TABLE ride_driver_assents ADD COLUMN commission_bps INTEGER NOT NULL DEFAULT 1000
    CHECK (commission_bps BETWEEN 0 AND 9999);

COMMIT;
