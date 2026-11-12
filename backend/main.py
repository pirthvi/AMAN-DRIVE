from auth import router as auth_router
import os

import psycopg
from fastapi import FastAPI, HTTPException

app = FastAPI(title="AMAN DRIVE API", version="0.1.0")
app.include_router(auth_router)

from driver_documents import router as documents_router
from driver_documents import admin_router as document_admin_router

app.include_router(documents_router)
app.include_router(document_admin_router)



@app.get("/health")
def health():
    try:
        with psycopg.connect(
            host="db",
            dbname=os.environ["POSTGRES_DB"],
            user=os.environ["POSTGRES_USER"],
            password=os.environ["POSTGRES_PASSWORD"],
            connect_timeout=5,
        ) as conn:
            conn.execute("SELECT 1").fetchone()
    except psycopg.Error:
        raise HTTPException(
            status_code=503,
            detail="Database unavailable",
        ) from None

    return {"status": "ok", "database": "connected"}


from fastapi.middleware.cors import CORSMiddleware

app.add_middleware(
    CORSMiddleware,
    allow_origins=['https://expert-spoon-jrgrxqgx74rp2476-3000.app.github.dev'],
    allow_methods=["POST"],
    allow_headers=["Content-Type"],
)
