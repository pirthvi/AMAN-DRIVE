# AMAN DRIVE checkpoint — 12 November 2026
- Flutter OTP request successfully reaches backend through port 3001.
- Six-digit OTP screen created and connected.
- requestOtp and verifyOtp implemented in lib/auth_api.dart.
- Customer/driver role passed to verification.
- Dart analysis passed for all three Flutter files; release build passed.
- Development mode only: no SMS sent.
- OTP verification has NOT yet been tested successfully.
- Next: inspect development code generation in backend/auth.py,
  retrieve a fresh test code and test verification in the app.
- Persistent login and post-login navigation remain unfinished.
- API uses compose.yaml + api.compose.yaml + driver-review.compose.yaml.
- Preview on port 3001 uses a temporary Python server from this chat.
  Recreate that server if it stops; it serves build/web and proxies
  /api/auth/request-otp and /api/auth/verify-otp to localhost:8000.
- Preserve existing database volume. Never use docker compose down -v.
