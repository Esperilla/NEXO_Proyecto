FROM python:3.12-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app.py .
RUN useradd -r -u 10001 portal
USER portal
EXPOSE 8000
# 2 procesos x 4 hilos: uno por vCPU de la VM B2ats_v2 (2 vCPU, 1 GB + swap)
CMD ["gunicorn", "-b", "0.0.0.0:8000", "-w", "2", "--threads", "4", "--access-logfile", "-", "app:app"]
