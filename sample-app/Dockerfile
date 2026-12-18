# CloudLab web app - container image definition
# Small official base image + standard-library-only Python app + non-root user.
FROM python:3.13-alpine

# Install the Alpine security fixes published after the base image was built
# (in December 2026 the CI security gate stopped a build for two such High
# findings, in busybox and sqlite-libs, that already had fixes). Done first, so
# Docker reuses this layer for every app version instead of downloading again.
RUN apk upgrade --no-cache

ARG APP_VERSION=1.1.0
# HARDEN=true removes pip (Python's package installer) and the libraries it
# bundles. The app only uses the Python standard library, so pip is not needed
# at runtime - and Harbor's Trivy scan showed that all vulnerabilities in the
# first release (v1.0.0, built with HARDEN=false) came from pip's bundled
# packages. Removing them shrinks the attack surface.
ARG HARDEN=true

LABEL org.opencontainers.image.title="cloudlab-webapp" \
      org.opencontainers.image.description="Demo web service delivered through a Harbor private registry" \
      org.opencontainers.image.version="${APP_VERSION}"

ENV APP_VERSION=${APP_VERSION} \
    PORT=8000 \
    PYTHONUNBUFFERED=1

WORKDIR /app
COPY app.py .

RUN if [ "${HARDEN}" = "true" ]; then \
      rm -rf /usr/local/lib/python3.*/site-packages/pip \
             /usr/local/lib/python3.*/site-packages/pip-*.dist-info \
             /usr/local/lib/python3.*/ensurepip \
             /usr/local/bin/pip /usr/local/bin/pip3*; \
    fi \
 && adduser -D -u 10001 appuser

# run as an unprivileged user, never as root
USER appuser

EXPOSE 8000
HEALTHCHECK --interval=15s --timeout=3s --retries=3 \
  CMD wget -qO- http://127.0.0.1:8000/health || exit 1

CMD ["python", "app.py"]
