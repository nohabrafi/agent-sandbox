FROM node:22-bookworm-slim

RUN apt-get update && apt-get install -y --no-install-recommends \
      git ripgrep ca-certificates curl less \
    && rm -rf /var/lib/apt/lists/* \
    && git config --system --add safe.directory '*'

RUN mkdir -p /home/node/.claude && chown node:node /home/node/.claude

USER node
RUN curl -fsSL https://claude.ai/install.sh | bash

ENV PATH="/home/node/.local/bin:${PATH}" \
    CLAUDE_CONFIG_DIR=/home/node/.claude \
    GIT_OPTIONAL_LOCKS=0 \
    DISABLE_AUTOUPDATER=1

WORKDIR /workspaces
CMD ["claude"]
