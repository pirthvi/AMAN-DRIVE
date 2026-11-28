ALTER TABLE ride_negotiations
    ADD COLUMN rejected_by TEXT CHECK (rejected_by IN ('customer', 'driver')),
    ADD COLUMN rejected_offer_id BIGINT REFERENCES ride_fare_offers(id),
    ADD CONSTRAINT rejection_record_complete
        CHECK ((rejected_by IS NULL) = (rejected_offer_id IS NULL));
