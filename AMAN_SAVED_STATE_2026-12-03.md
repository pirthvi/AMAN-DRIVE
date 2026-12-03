AMAN DRIVE checkpoint: 2026-12-03

Verified working:
- Customer ride list loads.
- Bike ride creation succeeds.
- Ride details display with requested status.

Database migrations applied successfully:
- 009_ride_booking_categories.sql
- 010_ride_pickup_coordinates.sql
- 023_fare_offer_rejection.sql
- 027_multiple_driver_quotes.sql
- 029_customer_booking_cancellation.sql

These migrations are already applied to the current database.
Do not blindly rerun them.
Database backup exists in backups/ and is excluded from this commit.
GitHub source alone does not back up the live database.

Pending:
- Preserve login after browser refresh.
- Verify driver flow and ride acceptance.
