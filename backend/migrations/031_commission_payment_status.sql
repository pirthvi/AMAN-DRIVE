BEGIN;

ALTER TABLE driver_commission_ledger
    ADD COLUMN paid_at TIMESTAMPTZ,
    ADD COLUMN recorded_paid_by BIGINT REFERENCES users(id) ON DELETE SET NULL;

CREATE INDEX driver_commission_unpaid
    ON driver_commission_ledger (driver_user_id, recorded_at)
    WHERE paid_at IS NULL AND commission_paisa > 0;

COMMIT;
