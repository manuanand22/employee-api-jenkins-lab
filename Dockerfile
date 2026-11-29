FROM python:3.12-slim

WORKDIR /app

# Apply available OS security updates
# Update OS packages and explicitly patch zstd vulnerability
RUN apt-get update \
    && apt-get upgrade -y --no-install-recommends \
    && apt-get install -y --only-upgrade libzstd1 \
    && rm -rf /var/lib/apt/lists/*

COPY requirements.txt .

RUN pip install --no-cache-dir -r requirements.txt

COPY app.py .

EXPOSE 5000

CMD ["python", "app.py"]
