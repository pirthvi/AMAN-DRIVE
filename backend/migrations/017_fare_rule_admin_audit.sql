CREATE TABLE fare_rule_admin_audit (
    fare_rule_id BIGINT PRIMARY KEY REFERENCES fare_rules(id),
    admin_user_id BIGINT REFERENCES users(id) ON DELETE SET NULL
);
