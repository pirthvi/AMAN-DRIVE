BEGIN;

ALTER TABLE ride_negotiations
    ADD COLUMN destination_latitude DOUBLE PRECISION,
    ADD COLUMN destination_longitude DOUBLE PRECISION,
    ADD CONSTRAINT negotiation_destination_valid CHECK (
        (destination_latitude IS NULL AND destination_longitude IS NULL)
        OR (destination_latitude IS NOT NULL AND destination_longitude IS NOT NULL
            AND destination_latitude BETWEEN -90 AND 90
            AND destination_longitude BETWEEN -180 AND 180)
    );

CREATE TABLE ride_driver_assents (
    offer_id BIGINT PRIMARY KEY REFERENCES ride_fare_offers(id) ON DELETE CASCADE,
    trip_meters DOUBLE PRECISION NOT NULL,
    trip_seconds DOUBLE PRECISION NOT NULL,
    pickup_meters DOUBLE PRECISION NOT NULL,
    pickup_seconds DOUBLE PRECISION NOT NULL,
    accepted_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);

CREATE TABLE ride_fare_agreements (
    ride_id BIGINT PRIMARY KEY REFERENCES rides(id) ON DELETE CASCADE,
    offer_id BIGINT NOT NULL UNIQUE REFERENCES ride_fare_offers(id) ON DELETE CASCADE,
    amount_paisa INTEGER NOT NULL CHECK (amount_paisa > 0),
    minimum_sustainable_paisa INTEGER NOT NULL CHECK (
        minimum_sustainable_paisa >= 0 AND minimum_sustainable_paisa <= amount_paisa
    ),
    commission_paisa INTEGER NOT NULL CHECK (commission_paisa BETWEEN 0 AND amount_paisa),
    fare_rule_id BIGINT NOT NULL REFERENCES fare_rules(id),
    return_rule_id BIGINT REFERENCES intercity_return_rules(id),
    locked_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);

COMMIT;
