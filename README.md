# AMAN DRIVE

AMAN DRIVE is a ride booking Android application.

## Project Goals

- Customer and Driver separate sections.
- Mobile number login with OTP.
- Admin approval for drivers.
- Local City and City to City bookings.
- Bike, Rickshaw, Non-AC Car, AC Car, Loader Rickshaw and Shehzore.
- GPS pickup and destination.
- Secure backend and PostgreSQL database.
- Separate fare rules for each vehicle.

## Technology

- Flutter
- Dart
- Android

## Project Status

Initial development setup.

## Optional pickup map and route preview

The app supports a compact pickup map when its build defines both
`MAP_TILE_URL` (an HTTPS tile template with `{z}`, `{x}` and `{y}`) and
`MAP_TILE_ATTRIBUTION` (the provider's required attribution). Use a public tile
template without secrets and confirm the provider permits app traffic. Without
these settings, the GPS point can still be adjusted using the direction buttons.

Set `ROUTING_BASE_URL` in the backend environment to a trusted OSRM-compatible
service to enable customer road-distance previews. Use HTTPS outside a private
network. The routing service receives the selected pickup and destination
coordinates and must support the `driving` profile. No provider is configured
by default. With a vehicle selected, the route preview includes a PKR estimate
when an effective fare rule and its driver costs are configured and the route
supplies both distance and time. The estimate includes the configured pickup
allowance and the initial 10% driver commission. Intercity previews also need
one effective return rule for the vehicle and the trip direction. The expected
empty return distance and time are weighted by the probability of returning
empty and the configured return-cost factor. Missing or overlapping matches
leave the fare unavailable. Return probabilities are configured inputs.
Confirmed return bookings and automatic demand analysis are pending. The
migrations include no tariffs. Previewing does not lock the booking price or
create a commission ledger entry.
