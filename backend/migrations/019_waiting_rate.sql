ALTER TABLE fare_rules
    ADD COLUMN waiting_paisa_per_minute INTEGER CHECK (waiting_paisa_per_minute >= 0);
