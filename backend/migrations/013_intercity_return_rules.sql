CREATE TABLE intercity_return_rules (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    route_key TEXT NOT NULL CHECK (length(btrim(route_key)) > 0),
    vehicle_type TEXT NOT NULL CHECK (vehicle_type IN (
        'bike', 'rickshaw', 'non_ac_car', 'ac_car', 'loader_rickshaw', 'shehzore'
    )),
    origin_latitudes NUMRANGE NOT NULL CHECK (
        NOT isempty(origin_latitudes) AND origin_latitudes <@ numrange(-90, 90, '[]')
    ),
    origin_longitudes NUMRANGE NOT NULL CHECK (
        NOT isempty(origin_longitudes) AND origin_longitudes <@ numrange(-180, 180, '[]')
    ),
    destination_latitudes NUMRANGE NOT NULL CHECK (
        NOT isempty(destination_latitudes) AND destination_latitudes <@ numrange(-90, 90, '[]')
    ),
    destination_longitudes NUMRANGE NOT NULL CHECK (
        NOT isempty(destination_longitudes) AND destination_longitudes <@ numrange(-180, 180, '[]')
    ),
    empty_return_meters INTEGER NOT NULL CHECK (empty_return_meters >= 0),
    empty_return_seconds INTEGER NOT NULL CHECK (empty_return_seconds >= 0),
    return_passenger_probability NUMERIC NOT NULL CHECK (return_passenger_probability BETWEEN 0 AND 1),
    return_cost_factor NUMERIC NOT NULL CHECK (return_cost_factor BETWEEN 0 AND 1),
    effective_from TIMESTAMPTZ NOT NULL,
    UNIQUE (route_key, vehicle_type, effective_from)
);
