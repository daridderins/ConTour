FROM python:3.12-slim
WORKDIR /opt/contour
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1 PIP_DISABLE_PIP_VERSION_CHECK=1
COPY requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt && useradd --system --uid 10001 --create-home contour && mkdir /var/lib/contour && touch /var/lib/contour/.keep && chown -R contour:contour /var/lib/contour
COPY app ./app
USER contour
EXPOSE 8000
CMD ["waitress-serve", "--listen=0.0.0.0:8000", "--threads=4", "app.wsgi:app"]
