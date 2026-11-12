CREATE TABLE IF NOT EXISTS driver_applications (
    user_id BIGINT PRIMARY KEY
        REFERENCES driver_profiles(user_id) ON DELETE CASCADE,
    status TEXT NOT NULL DEFAULT 'draft'
        CHECK (status IN ('draft','pending','approved','rejected')),
    revision INTEGER NOT NULL DEFAULT 0 CHECK (revision >= 0),
    submitted_revision INTEGER,
    details JSONB NOT NULL DEFAULT '{}'::jsonb,
    submitted_at TIMESTAMPTZ,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CHECK (
        submitted_revision IS NULL OR
        submitted_revision BETWEEN 0 AND revision
    )
);

CREATE TABLE IF NOT EXISTS driver_documents (
    id TEXT PRIMARY KEY,
    user_id BIGINT NOT NULL
        REFERENCES driver_applications(user_id) ON DELETE CASCADE,
    document_type TEXT NOT NULL
        CHECK (document_type ~ '^[a-z][a-z0-9_]{0,63}$'),
    content_type TEXT NOT NULL
        CHECK (content_type IN (
            'image/jpeg','image/png','application/pdf'
        )),
    content BYTEA NOT NULL
        CHECK (octet_length(content) BETWEEN 1 AND 5242880),
    sha256 TEXT NOT NULL
        CHECK (sha256 ~ '^[0-9a-f]{64}$'),
    uploaded_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (user_id, document_type)
);

ALTER TABLE driver_review_audit
    ADD COLUMN IF NOT EXISTS application_revision INTEGER;
