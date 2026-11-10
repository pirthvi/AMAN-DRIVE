BEGIN;

CREATE TABLE IF NOT EXISTS users (
  id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  phone TEXT NOT NULL UNIQUE
    CHECK (phone ~ '^\+923[0-9]{9}$'),
  full_name TEXT,
  phone_verified_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS user_roles (
  user_id BIGINT NOT NULL REFERENCES users(id),
  role TEXT NOT NULL CHECK (role IN ('customer', 'driver')),
  PRIMARY KEY (user_id, role)
);

CREATE TABLE IF NOT EXISTS driver_profiles (
  user_id BIGINT PRIMARY KEY,
  role TEXT NOT NULL DEFAULT 'driver' CHECK (role = 'driver'),
  approval_status TEXT NOT NULL DEFAULT 'pending'
    CHECK (approval_status IN ('pending', 'approved', 'rejected')),
  reviewed_at TIMESTAMPTZ,
  FOREIGN KEY (user_id, role) REFERENCES user_roles(user_id, role)
);

COMMIT;
