AMAN DRIVE — Checkpoint: 15 November 2026

Completed:
- Backend and database health checks passed.
- Development OTP login passed in terminal and browser.
- Driver registration form opened successfully.
- App runs on port 8082; backend runs on port 8000.
- Backend port 8000 was made public for browser testing.
- Fixed document upload Content-Type using file signatures.
- flutter analyze lib/driver_document_api.dart: No issues found.

Next:
- Restart Flutter and test a sample JPG upload.
- Upload success has NOT yet been verified.
- Then test remaining documents and application submission.

Start existing backend containers:
docker start backend-db-1 backend-api-1

Start app:
flutter run -d web-server --web-hostname 0.0.0.0 --web-port 8082 --dart-define=API_BASE_URL=https://${CODESPACE_NAME}-8000.app.github.dev

Database and uploaded files require a separate backup.

## Ride backend checkpoint — 2026-11-15
- Applied 006_rides.sql to the local PostgreSQL database.
- Added backend/rides.py and connected it in backend/main.py.
- POST /rides and POST /rides/{ride_id}/accept load successfully.
- Six permission/input checks passed using simulated identities.
- PostgreSQL integration checks passed: create, accept, duplicate
  prevention, busy-driver rejection, self-accept rejection, and
  unchanged ride after failed acceptance.
- Temporary test users and rides were rolled back.
- Real login/token flow and simultaneous acceptance remain untested.
- Flutter ride screens are not connected yet.
- Port 8082 and document-upload browser checks deferred until tonight.
- Git commit/push and database/files backup still need verification.

## Pause checkpoint — 2026-11-15
Confirmed code commit: a23a6b0, pushed to origin/main.
Ride creation/acceptance and database checks passed.
Permission tests used simulated login identities.
Temporary test data was rolled back.

Resume here:
1. Add customer own-rides and approved-driver available-rides APIs.
2. Test access permissions and returned ride data.
3. Connect Flutter ride screens to these APIs.
4. Verify real login/session flow and concurrent acceptance.
5. Resume port 8082 and sample document-upload checks.
6. Verify application submission and Pending status.
7. Verify database and uploaded-files backups.

Do not repeat migration 006; it is already applied locally.

## Cloud workspace checkpoint — 2026-11-21

- Added customer own-rides and approved-driver available-rides APIs and connected them to Flutter.
- Verified development OTP sign-in for both roles in Chromium, then requested and accepted a ride. Refreshing the customer list showed the accepted status.
- Verified simultaneous acceptance against a disposable PostgreSQL database. One driver received HTTP 200 and the other received HTTP 409.
- Flutter web build, analysis and three widget tests passed. The browser verification used local CanvasKit assets.
- Changes are in the cloud working copy and have not been pushed to GitHub.
- Verified all seven required driver document uploads in Chromium using a synthetic JPG. The API accepted each upload as image/jpeg.
- Submitted the driver application in Chromium. The confirmation screen displayed “Awaiting manual review” and the disposable PostgreSQL database recorded pending status for the application and driver profile.
- Tested a full PostgreSQL custom-format dump and restored it into a separate empty database. Test account roles, the pending application, all seven JPEGs (including their bytes and hashes), and a ride matched after restore. A new ride received a higher ID.
- Driver documents uploaded through the current API are stored in PostgreSQL, so the full database dump contains those files.
- No original database container, volume, or backup archive was available in this workspace. The original backup and restore remain unverified.
- Driver sign-in now checks the persisted application status. Chromium verified that a returning driver with a pending application sees the review status instead of the blank form.
- Verified in Chromium that a pending driver can refresh the status after admin approval and open Available rides in the existing session.
- Added a private assigned-rides list for approved drivers. Chromium verified that an accepted ride moves to this list and remains visible after signing in again.
- Added shared ride details. Chromium verified that the assigned driver can start and complete the ride and the customer can refresh to see both states. PostgreSQL integration checks covered access, transition order, repeated actions, and rebooking after completion.
- Added the pending driver applications list. Chromium verified the admin entry point after OTP login, pending rows, refresh, and denial of unauthenticated and regular-driver API access.
- Added the admin application review page. Chromium verified private JPEG preview and PDF download, approval and rejection, and queue refresh. The database recorded both decisions and the API denied forbidden reads and stale reviews.
- Gradle assembleDebug passed with JDK 21 and Android SDK 36. Verified the arm64-v8a APK signature and archive integrity. This was a build-only check without a backend URL or device installation.
- Added Spext SMS delivery to the current OTP flow. Use backend AUTH_MODE=spext with AUTH_SECRET and SPEXT_API_KEY. The supplied v3 payload defaults to hash; set SPEXT_API_KEY_FIELD=apikey only if the account requires the public documentation format. Mock-provider and PostgreSQL checks passed. Live AMAN DRIVE OTP delivery is pending backend secret configuration.
- Verified configurable PostgreSQL host and port for running FastAPI outside Docker. With POSTGRES_HOST=127.0.0.1, health and development OTP worked against the temporary local database. Windows setup is still pending.

## Resume the live Spext OTP check in Codespaces

Use the `aman-drive-cloud-verified` branch in the existing `expert spoon`
Codespace. Its existing PostgreSQL container holds the original database.
Back up that database before working on it. The API build below can reuse the
running database without recreating its container.

The repository Codespaces secret `SPEXT_API_KEY` becomes available to the shell
when the Codespace restarts. Keep the database settings and `AUTH_SECRET` in
the existing ignored `backend/.env`. For the OTP test, keep the forwarded API
port private. Use the Compose override to enable Spext only in the API service.

From the `backend` directory, with the existing database running:

```sh
docker compose -p backend -f compose.yaml -f api.compose.yaml -f spext.compose.yaml up -d --no-deps --build api
curl -fsS http://127.0.0.1:8000/health
```

Once health passes, request one OTP from AMAN DRIVE for your own number and
enter the SMS code to confirm sign-in. The override defaults to the supplied
`hash` field. Use `SPEXT_API_KEY_FIELD=apikey` if the Spext account docs specify
that field. The real delivery test is pending until the Codespace is available.

## Android release configuration

The Android main manifest includes Internet permission for the FastAPI
connection. The release build can be signed with the project's upload
keystore by supplying `AMAN_ANDROID_KEYSTORE` (absolute path),
`AMAN_ANDROID_STORE_PASSWORD`, `AMAN_ANDROID_KEY_ALIAS`, and
`AMAN_ANDROID_KEY_PASSWORD` in the build environment. With none supplied the
release is unsigned. Keep the upload keystore and its credentials outside Git.

The signed release build will also need the permanent HTTPS backend URL as
`API_BASE_URL`. A release package and testing on a physical phone are pending.
