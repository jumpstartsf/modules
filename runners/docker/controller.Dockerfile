# The runner controller: starts and removes the containers jobs run in
# (README.md). Never runs a job itself.
FROM docker:29-cli AS docker

# Not Alpine: AWS's sign-in helper needs glibc.
FROM debian:13-slim
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl nftables openssl python3 \
 && rm -rf /var/lib/apt/lists/*
COPY --from=docker /usr/local/bin/docker /usr/local/bin/docker
COPY --from=docker /usr/local/libexec/docker/cli-plugins/docker-buildx /usr/local/libexec/docker/cli-plugins/docker-buildx
# How the machine signs in. onprem/install-controller.sh gets the same file from this line.
ADD --checksum=sha256:949002df36dfcfad8d5d0e94a66ff6a07b65be25e3d363e3dc466bda40afe7e9 https://raw.githubusercontent.com/jumpstartsf/github-access-app/v1.5.0/clients/machine.py /app/machine.py
RUN python3 /app/machine.py helper
COPY onprem/bridge.py docker/cache.py /app/
COPY docker/runner /app/runner
# Root in this container only, because Docker's socket belongs to root.
#trivy:ignore:DS-0002
USER root
# A path to the mounted key of a GitHub App for runners, in setups from before
# machine.py. Not the key.
#trivy:ignore:DS-0031
ENV GITHUB_APP_KEY_FILE=/config/runner-app.pem
ENTRYPOINT ["python3", "-u", "/app/bridge.py", "--host", "docker", "--keys", "/config"]
