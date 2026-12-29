# The runner controller: starts and removes the containers jobs run in
# (README.md). Never runs a job itself.
FROM docker:29-cli
RUN apk add --no-cache openssl python3
COPY onprem/bridge.py docker/providers.py /app/
COPY docker/runner /app/runner
# Root in this container only, because Docker's socket belongs to root.
#trivy:ignore:DS-0002
USER root
# A path to the mounted key, not the key.
#trivy:ignore:DS-0031
ENV GITHUB_APP_KEY_FILE=/config/runner-app.pem
ENTRYPOINT ["python3", "-u", "/app/bridge.py", "--host", "docker"]
