ALTER TABLE rides
    ADD COLUMN booking_mode TEXT CHECK (booking_mode IN ('local_city', 'city_to_city')),
    ADD COLUMN vehicle_type TEXT CHECK (vehicle_type IN (
        'bike', 'rickshaw', 'non_ac_car', 'ac_car', 'loader_rickshaw', 'shehzore'
    )),
    ADD CONSTRAINT rides_booking_choices_paired
        CHECK ((booking_mode IS NULL) = (vehicle_type IS NULL));
