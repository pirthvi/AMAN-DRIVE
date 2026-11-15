BEGIN;

CREATE TABLE rides (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    customer_user_id BIGINT NOT NULL REFERENCES users(id),
    driver_user_id BIGINT REFERENCES users(id),
    pickup TEXT NOT NULL CHECK (length(trim(pickup)) > 0),
    dropoff TEXT NOT NULL CHECK (length(trim(dropoff)) > 0),
    status TEXT NOT NULL DEFAULT 'requested'
        CHECK (status IN (
            'requested', 'accepted', 'in_progress',
            'completed', 'cancelled'
        )),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    accepted_at TIMESTAMPTZ,
    completed_at TIMESTAMPTZ,
    CHECK (customer_user_id <> driver_user_id),
    CHECK (
        status NOT IN ('accepted', 'in_progress', 'completed')
        OR driver_user_id IS NOT NULL
    ),
    CHECK (
        status <> 'requested'
        OR driver_user_id IS NULL
    )
);

CREATE UNIQUE INDEX rides_one_active_driver
ON rides (driver_user_id)
WHERE status IN ('accepted', 'in_progress');

CREATE UNIQUE INDEX rides_one_active_customer
ON rides (customer_user_id)
WHERE status IN ('requested', 'accepted', 'in_progress');

COMMIT;
