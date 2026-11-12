# AMAN DRIVE checkpoint
Base commit: 3882358
Development admin user ID: 3

Completed:
- Database recovered; existing backend_pgdata reused.
- Database backup archive verified.
- Driver approval guard logic tested.
- Admin review API running.
- Audit migration 004 applied.
- Approve, reject, audit and duplicate-review tests passed.
- Non-admin, unauthenticated and self-review restrictions tested.
- Temporary test records removed.

Remaining:
- Driver document upload/submission and Flutter integration.
- Real SMS verification.
- Attach approved-driver guard to ride acceptance.

Next action:
Continue driver registration/document submission.
Preserve existing main.dart and phone_screen.dart changes.
Do not repeat completed backend setup/tests without a new reason.

Runtime:
Use compose.yaml, api.compose.yaml and driver-review.compose.yaml together.
Review integration test requires a current development admin session.

## 2026-11-12: Driver documents and applications
- API version 0.1.0; document and admin routers activated.
- Upload/privacy checks passed: PNG upload, owner/admin download,
  other-driver denial, invalid-header rejection and original preservation.
- Lifecycle passed: missing uploads blocked, submit, reject with reason,
  correction, unsubmitted correction blocked, resubmit and approve.
- Approved uploads locked; application status and audit revisions passed.
- Temporary test records cleaned.
- Tests: check_driver_documents.py and check_driver_application.py.
- Run tests inside backend-api-1 with a fresh development admin session:
  docker exec -i backend-api-1 python - < backend/tests/check_driver_documents.py
  docker exec -i backend-api-1 python - < backend/tests/check_driver_application.py
- DB restarted; /health returned HTTP 200 with database connected.
- DB restart policy unless-stopped applied and saved in Compose override.
- Cause of earlier DB exit remains unconfirmed.
- Pending: file-size and conditional-document tests, stale revision checks,
  old review test update, Flutter integration and ride guard wiring.
- Real SMS, OCR and external identity verification remain unfinished.
