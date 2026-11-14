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
