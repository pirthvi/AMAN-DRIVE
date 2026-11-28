BEGIN;

CREATE TABLE admin_credentials (
    user_id BIGINT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    email TEXT NOT NULL UNIQUE,
    salt BYTEA NOT NULL CHECK (octet_length(salt) = 16),
    password_hash BYTEA NOT NULL CHECK (octet_length(password_hash) = 32),
    can_review_drivers BOOLEAN NOT NULL,
    can_manage_pricing BOOLEAN NOT NULL,
    failed_attempts INTEGER NOT NULL DEFAULT 0,
    blocked_until TIMESTAMPTZ,
    CHECK (can_review_drivers OR can_manage_pricing)
);

CREATE TABLE admin_sessions (
    token_hash BYTEA PRIMARY KEY CHECK (octet_length(token_hash) = 32),
    user_id BIGINT NOT NULL REFERENCES admin_credentials(user_id) ON DELETE CASCADE,
    expires_at TIMESTAMPTZ NOT NULL
);

CREATE INDEX admin_sessions_owner ON admin_sessions(user_id);
COMMIT;
