# The tools an engineer needs on this repo. This file is yours: add to it.
#
# Your main language: 1-node, 1-python, 1-go or 1-rust (or 1, for none). The
# tag moves, so a rebuild brings updates and security fixes. What each image
# holds: https://github.com/JUMPSTART_OWNER/modules/tree/main/images/dev
FROM ghcr.io/JUMPSTART_OWNER/dev:1-node

# A second language is one line. With Go or Rust, start from theirs above and
# copy the other.
# COPY --from=ghcr.io/JUMPSTART_OWNER/dev:1-node /opt/node /opt/node

# Claude Code, and any system packages you need.
RUN apt-get update \
 && apt-get install -y --no-install-recommends claude-code \
 && rm -rf /var/lib/apt/lists/*

# Other coding agents. They need Node: with another main language, also
# uncomment the COPY line above.
# RUN npm install --global @openai/codex
# RUN npm install --global @github/copilot
