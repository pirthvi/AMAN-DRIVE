CREATE TABLE ride_driver_offer_skips (
    ride_id BIGINT NOT NULL REFERENCES ride_negotiations(ride_id) ON DELETE CASCADE,
    driver_user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    skipped_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    PRIMARY KEY (ride_id, driver_user_id)
);

CREATE INDEX ride_driver_offer_skips_driver ON ride_driver_offer_skips (driver_user_id);
