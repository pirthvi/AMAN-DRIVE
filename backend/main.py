import os

import psycopg
from fastapi import FastAPI, HTTPException

app = FastAPI(title="AMAN DRIVE API", version="0.1.0")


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
