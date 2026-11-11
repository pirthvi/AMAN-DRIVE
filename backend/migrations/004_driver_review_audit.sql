CREATE TABLE IF NOT EXISTS driver_review_audit (
    id BIGSERIAL PRIMARY KEY,
    driver_user_id TEXT NOT NULL,
    reviewer_user_id TEXT NOT NULL,
    decision TEXT NOT NULL CHECK (decision IN ('approved', 'rejected')),
    reason TEXT NOT NULL,
    reviewed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
