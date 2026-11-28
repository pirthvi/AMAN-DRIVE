BEGIN;

ALTER TABLE ride_fare_agreements
    DROP CONSTRAINT ride_fare_agreements_check,
    ALTER COLUMN minimum_sustainable_paisa TYPE NUMERIC,
    ADD CHECK (minimum_sustainable_paisa >= 0),
    ADD COLUMN commission_bps INTEGER CHECK (commission_bps BETWEEN 0 AND 9999);

UPDATE ride_fare_agreements AS agreement
SET commission_bps = rule.commission_bps
FROM fare_rules AS rule
WHERE rule.id = agreement.fare_rule_id;

ALTER TABLE ride_fare_agreements
    ALTER COLUMN commission_bps SET DEFAULT 1000,
    ALTER COLUMN commission_bps SET NOT NULL;

COMMIT;
