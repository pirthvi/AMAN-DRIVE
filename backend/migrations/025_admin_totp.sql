ALTER TABLE admin_credentials
    ADD COLUMN totp_nonce BYTEA CHECK (octet_length(totp_nonce) = 32),
    ADD COLUMN last_totp_step BIGINT CHECK (last_totp_step >= 0);
