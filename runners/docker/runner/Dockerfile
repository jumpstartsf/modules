# What one job runs in. The bridge builds it on this machine and rebuilds it
# every two weeks (IMAGE_AGE in bridge.py). GitHub stops sending jobs to a
# runner more than 30 days behind, so the base is its latest release on
# purpose, not a pinned one.
#trivy:ignore:DS-0001
FROM ghcr.io/actions/actions-runner:latest

LABEL dev.jumpstart.runner=image

USER root
# The tools Jumpstart's check and plan jobs expect of GitHub's own image that
# the base lacks. jq, curl, git and unzip are in the base.
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates openssh-client python3 xz-utils zstd \
 && curl -fsSLo /usr/share/keyrings/githubcli.gpg https://cli.github.com/packages/githubcli-archive-keyring.gpg \
 && echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli.gpg] https://cli.github.com/packages stable main" \
      > /etc/apt/sources.list.d/github-cli.list \
 && apt-get update \
 && apt-get install -y --no-install-recommends gh \
 && rm -rf /var/lib/apt/lists/* \
 && curl -fsSLo /tmp/aws.zip "https://awscli.amazonaws.com/awscli-exe-linux-$(uname -m).zip" \
 && unzip -q /tmp/aws.zip -d /tmp \
 && /tmp/aws/install \
 && rm -rf /tmp/aws /tmp/aws.zip \
 && aws --version && gh --version && python3 --version && zstd --version
USER runner
