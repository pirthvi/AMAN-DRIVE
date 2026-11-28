CREATE TABLE driver_cost_rules (
    fare_rule_id BIGINT PRIMARY KEY REFERENCES fare_rules(id),
    fuel_liters_per_100_km NUMERIC NOT NULL CHECK (fuel_liters_per_100_km BETWEEN 0 AND 100),
    fuel_paisa_per_liter INTEGER NOT NULL CHECK (fuel_paisa_per_liter >= 0),
    maintenance_paisa_per_km INTEGER NOT NULL CHECK (maintenance_paisa_per_km >= 0),
    tyres_paisa_per_km INTEGER NOT NULL CHECK (tyres_paisa_per_km >= 0),
    depreciation_paisa_per_km INTEGER NOT NULL CHECK (depreciation_paisa_per_km >= 0),
    earnings_paisa_per_hour INTEGER NOT NULL CHECK (earnings_paisa_per_hour > 0),
    pickup_allowance_meters INTEGER NOT NULL CHECK (pickup_allowance_meters >= 0),
    pickup_allowance_seconds INTEGER NOT NULL CHECK (pickup_allowance_seconds >= 0)
);
