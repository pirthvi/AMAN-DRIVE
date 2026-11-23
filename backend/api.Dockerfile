FROM python:3.13-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY --chmod=644 main.py admin_auth.py admin_pricing.py auth.py rides.py fares.py driver_documents.py driver_document_rules.json account_deletion.html .
USER 10001:10001
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000"]
