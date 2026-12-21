# The runner bridge, with the docker command to start job containers.
# Built from runners/, so it can copy onprem/bridge.py (README.md).
FROM docker:29-cli
RUN apk add --no-cache openssl python3
COPY onprem/bridge.py /app/bridge.py
COPY docker/runner /app/runner
# Root in this container only: Docker's socket belongs to root. Jobs never
# run here.
#trivy:ignore:DS-0002
USER root
# Where the mounted key is: a path, not the key itself.
#trivy:ignore:DS-0031
ENV GITHUB_APP_KEY_FILE=/config/runner-app.pem
ENTRYPOINT ["python3", "-u", "/app/bridge.py", "--host", "docker"]
