BEGIN;

ALTER TABLE rides
    ALTER COLUMN customer_user_id DROP NOT NULL,
    DROP CONSTRAINT rides_check1,
    ADD CONSTRAINT rides_customer_required_unless_completed
        CHECK (status = 'completed' OR customer_user_id IS NOT NULL),
    ADD CONSTRAINT rides_driver_required_for_active_assignment
        CHECK (status NOT IN ('accepted', 'in_progress') OR driver_user_id IS NOT NULL),
    ADD CONSTRAINT rides_completed_has_participant
        CHECK (status <> 'completed' OR customer_user_id IS NOT NULL OR driver_user_id IS NOT NULL);

COMMIT;
