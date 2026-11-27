# The published OpenMausBot server image, plus the agent CLIs your bots run on.
# Derived from deploy/local/Dockerfile in OpenMausBot (Apache-2.0), see NOTICE.
ARG BASE_IMAGE=ghcr.io/milind-soni/openmausbot:latest
FROM ${BASE_IMAGE}
USER root

# Space-separated npm packages. Empty installs none.
ARG ENGINES="@anthropic-ai/claude-code @openai/codex"
RUN if [ -n "$ENGINES" ]; then \
      HOME=/tmp/engines-build npm install -g $ENGINES && rm -rf /tmp/engines-build; \
    fi

# Grok Build, from xAI's own installer. Off unless GROK_VERSION is set (e.g. 1.0.41).
ARG GROK_VERSION=""
RUN if [ -n "$GROK_VERSION" ]; then \
      mkdir -p /tmp/grok-install \
      && curl -fsSL https://x.ai/cli/install.sh -o /tmp/grok-install/install.sh \
      && HOME=/tmp/grok-install PATH="/tmp/grok-install/.grok/bin:$PATH" bash /tmp/grok-install/install.sh "$GROK_VERSION" \
      && install -m 0755 "$(readlink -f /tmp/grok-install/.grok/bin/grok)" /usr/local/bin/grok \
      && rm -rf /tmp/grok-install; \
    fi

USER maus
