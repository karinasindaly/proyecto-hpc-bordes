# Imagen del worker de detección de bordes: bordes:1.0
FROM python:3.12-slim

# Sin caché de pip y sin archivos .pyc para una imagen más ligera
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1

RUN pip install numpy==2.1.3 pillow==11.0.0

WORKDIR /app
COPY worker.py merge.py ./

# Por defecto ejecuta el worker; el índice lo inyecta Kubernetes en JOB_COMPLETION_INDEX
ENTRYPOINT ["python", "/app/worker.py"]
