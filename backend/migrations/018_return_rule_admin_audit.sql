CREATE TABLE return_rule_admin_audit (
    return_rule_id BIGINT PRIMARY KEY REFERENCES intercity_return_rules(id),
    admin_user_id BIGINT REFERENCES users(id) ON DELETE SET NULL
);
