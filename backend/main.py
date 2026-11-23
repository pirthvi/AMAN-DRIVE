from pathlib import Path

from fastapi.responses import FileResponse

from auth import connect_db, router as auth_router

import psycopg
from fastapi import FastAPI, HTTPException

app = FastAPI(title="AMAN DRIVE API", version="0.1.0")

from rides import router as rides_router
app.include_router(rides_router)
app.include_router(auth_router)
from admin_auth import router as admin_auth_router
app.include_router(admin_auth_router)

from admin_pricing import router as pricing_admin_router
app.include_router(pricing_admin_router)

from driver_documents import router as documents_router
from driver_documents import admin_router as document_admin_router

app.include_router(documents_router)
app.include_router(document_admin_router)



@app.get("/health")
def health():
    try:
        with connect_db() as conn:
            conn.execute("SELECT 1").fetchone()
    except psycopg.Error:
        raise HTTPException(
            status_code=503,
            detail="Database unavailable",
        ) from None

    return {"status": "ok", "database": "connected"}


from fastapi.middleware.cors import CORSMiddleware

app.add_middleware(CORSMiddleware, allow_origins=['https://expert-spoon-jrgrxqgx74rp2476-3000.app.github.dev', 'https://expert-spoon-jrgrxqgx74rp2476-8082.app.github.dev'], allow_methods=['POST', 'GET', 'PUT'], allow_headers=['Content-Type', 'Authorization'])


@app.get("/account-deletion", include_in_schema=False)
def account_deletion_page():
    return FileResponse(
        Path(__file__).with_name("account_deletion.html"),
        media_type="text/html",
    )


# Optional local web preview on the API origin.
import os as _preview_os
from pathlib import Path as _PreviewPath
from fastapi.staticfiles import StaticFiles as _PreviewFiles

if _preview_os.environ.get('SERVE_WEB_PREVIEW') == '1':
    _preview_dir = _PreviewPath(__file__).resolve().parent.parent / 'build' / 'web'
    app.mount('/', _PreviewFiles(directory=str(_preview_dir), html=True), name='web-preview')
