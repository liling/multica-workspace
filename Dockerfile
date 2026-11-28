# syntax=docker/dockerfile:1
#
# On-prem workspace image.
# GitHub-only artifacts are already present in BOOTSTRAP_IMAGE. Everything in
# this file must be buildable from China-friendly mirrors so the server does
# not need direct access to github.com.

ARG BOOTSTRAP_IMAGE=ghcr.io/liling/multica-workspace-bootstrap:0.13.0
ARG PYTHON_VERSION=3.14.10
ARG PYPI_MIRROR=https://pypi.tuna.tsinghua.edu.cn/simple
ARG HERMES_VERSION=0.23.4
ARG HERMES_COMMIT=8fc0374447313e276f6b9a2764bfc750190c966a

FROM ${BOOTSTRAP_IMAGE}

USER root
ENV DEBIAN_FRONTEND=noninteractive

# Prefer TUNA wherever it provides the required upstream. npm has no equivalent
# TUNA registry mirror, so npmmirror is the explicit exception.
ARG DEBIAN_MIRROR=https://mirrors.tuna.tsinghua.edu.cn/debian
ARG DEBIAN_SECURITY_MIRROR=https://mirrors.tuna.tsinghua.edu.cn/debian-security
ARG NODE_MIRROR=https://mirrors.tuna.tsinghua.edu.cn/nodejs-release
ARG NPM_REGISTRY=https://registry.npmmirror.com
ARG PYTHON_VERSION
ARG PYPI_MIRROR
ARG HERMES_VERSION
ARG HERMES_COMMIT
ENV UV_DEFAULT_INDEX=${PYPI_MIRROR} \
    UV_PYTHON_DOWNLOADS=never \
    UV_PYTHON_PREFERENCE=only-system

RUN mkdir -p /opt/python/${PYTHON_VERSION}
RUN tar -xzf /opt/python-install-only.tar.gz -C /opt/python/${PYTHON_VERSION} --strip-components=1 \
    && rm /opt/python-install-only.tar.gz \
    && /opt/python/${PYTHON_VERSION}/bin/python3.14 --version
RUN set -eux; \
    echo "/opt/python/${PYTHON_VERSION}/lib" > /etc/ld.so.conf.d/python-${PYTHON_VERSION}.conf; \
    ldconfig; \
    PYTHON="/opt/python/${PYTHON_VERSION}/bin/python3.14"; \
    "$PYTHON" -m ensurepip; \
    "$PYTHON" -m pip install --no-cache-dir --index-url "$UV_DEFAULT_INDEX" uv==0.13.5; \
    ln -sf "/opt/python/${PYTHON_VERSION}/bin/uv" /usr/local/bin/uv; \
    uv --version

ENV PYTHONUNBUFFERED=1

RUN set -eux; \
    cd /opt/hermes; \
    sed -i 's/exclude-newer = "3 days"/exclude-newer = false/' pyproject.toml; \
    UV_CACHE_DIR=/tmp/uv-cache uv venv --python "/opt/python/${PYTHON_VERSION}/bin/python3.14" \
      --no-python-downloads /opt/hermes/.venv; \
    UV_CACHE_DIR=/tmp/uv-cache uv export --frozen \
      --no-sources-package psutil --no-default-groups --extra acp --extra mcp \
      --no-emit-project --format requirements.txt --no-header -o /tmp/hermes-requirements.txt \
      --python "/opt/python/${PYTHON_VERSION}/bin/python3.14" --no-python-downloads; \
    sed -i '/^psutil @ git+https:\/\/github.com\/giampaolo\/psutil.git/d' /tmp/hermes-requirements.txt; \
    if grep -Eq 'https?://(github\.com|files\.pythonhosted\.org|pypi\.org/simple)| @ git\+' \
      /tmp/hermes-requirements.txt; then echo 'unexpected external package source in Linux ACP requirements' >&2; exit 1; fi; \
    UV_CACHE_DIR=/tmp/uv-cache uv pip sync --require-hashes --index-url "$UV_DEFAULT_INDEX" \
      --python "/opt/hermes/.venv/bin/python3.14" /tmp/hermes-requirements.txt; \
    UV_CACHE_DIR=/tmp/uv-cache uv pip install --no-build-isolation --index-url "$UV_DEFAULT_INDEX" \
      --python "/opt/hermes/.venv/bin/python3.14" setuptools==84.1.0 wheel==0.48.0; \
    UV_CACHE_DIR=/tmp/uv-cache uv pip install --no-deps --no-build-isolation --index-url "$UV_DEFAULT_INDEX" \
      --python "/opt/hermes/.venv/bin/python3.14" --editable /opt/hermes; \
    "/opt/hermes/.venv/bin/python3.14" -c 'import mcp'; \
    rm -rf /tmp/uv-cache; \
    "/opt/python/${PYTHON_VERSION}/bin/python3.14" /opt/hermes/scripts/write_install_stamp.py \
      --output /opt/hermes/install-stamp.json --commit "$HERMES_COMMIT" --branch "v${HERMES_VERSION}" \
      --base-version "$HERMES_VERSION" --distance 0 --source ci --distribution docker \
      --update-mechanism external; \
    printf '%s\n' '#!/bin/sh' 'PATH="/opt/hermes/.venv/bin:$PATH"' \
      'exec /opt/hermes/.venv/bin/hermes "$@"' > /usr/local/bin/hermes; \
    chmod 0755 /usr/local/bin/hermes; \
    hermes --version; hermes acp --check

ARG PI_VERSION=1.7.0
ARG CODEX_VERSION=0.172.0
ARG CHROME_DEVTOOLS_MCP_VERSION=1.12.0
ARG PNPM_VERSION=12.15.0

# Switch Debian package sources before the first package installation performed
# on the server. Debian trixie uses deb822 sources by default.
RUN set -eux; \
    if [ -f /etc/apt/sources.list.d/debian.sources ]; then \
      sed -i \
        -e "s|https\?://deb.debian.org/debian-security|${DEBIAN_SECURITY_MIRROR}|g" \
        -e "s|https\?://deb.debian.org/debian|${DEBIAN_MIRROR}|g" \
        /etc/apt/sources.list.d/debian.sources; \
    fi; \
    if [ -f /etc/apt/sources.list ]; then \
      sed -i \
        -e "s|https\?://deb.debian.org/debian-security|${DEBIAN_SECURITY_MIRROR}|g" \
        -e "s|https\?://deb.debian.org/debian|${DEBIAN_MIRROR}|g" \
        /etc/apt/sources.list; \
    fi

# Development, browser, font and network troubleshooting tools.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        bash \
        git \
        curl \
        wget \
        ca-certificates \
        tar \
        xz-utils \
        ripgrep \
        fd-find \
        openssh-client \
        vim \
        python3 \
        jq \
        build-essential \
        tini \
        chromium \
        fonts-noto-cjk \
        fontconfig \
        docker-cli \
        sudo \
        gh \
        dnsutils \
        iputils-ping \
        iproute2 \
        netcat-openbsd \
        traceroute \
    && fc-cache -f \
    && rm -rf /var/lib/apt/lists/*

# Install the latest Node 26 patch release from TUNA for the current architecture.
RUN set -eux; \
    case "$(dpkg --print-architecture)" in \
      amd64) NODE_ARCH=x64 ;; \
      arm64) NODE_ARCH=arm64 ;; \
      *) echo "Unsupported Node architecture: $(dpkg --print-architecture)" >&2; exit 2 ;; \
    esac; \
    NODE_BASE="${NODE_MIRROR%/}/latest-v26.x"; \
    NODE_FILE="$(curl -fsSL "$NODE_BASE/SHASUMS256.txt" \
      | awk -v arch="$NODE_ARCH" '$2 ~ ("node-v[0-9.]+-linux-" arch "\\.tar\\.xz$") {print $2; exit}')"; \
    test -n "$NODE_FILE"; \
    echo "Installing Node from $NODE_BASE/$NODE_FILE"; \
    curl -fsSL "$NODE_BASE/$NODE_FILE" -o /tmp/node.tar.xz; \
    tar -xJf /tmp/node.tar.xz -C /usr/local --strip-components=1; \
    rm /tmp/node.tar.xz; \
    node --version; \
    node --version | grep -q '^v26\.'; \
    npm --version

# Install npm-distributed workstation tools from the China-friendly registry.
RUN set -eux; \
    npm config set registry "$NPM_REGISTRY"; \
    npm install -g --ignore-scripts "@earendil-works/pi-coding-agent@${PI_VERSION}"; \
    npm install -g "@openai/codex@${CODEX_VERSION}" "chrome-devtools-mcp@${CHROME_DEVTOOLS_MCP_VERSION}"; \
    npm install -g --allow-scripts=pnpm "pnpm@${PNPM_VERSION}"

# MEM-742 Guard vNext is vendored byte-for-byte at the reviewed Playbook SHA.
# Install it at build time: the on-prem server never downloads Guard from GitHub.
# /etc/codex is a system configuration layer and is not hidden by the
# persistent /home/multica/.codex Compose volume.
COPY --chmod=0644 guard-vnext/*.py /etc/codex/hooks/guard-vnext/
COPY --chmod=0644 guard-vnext/codex-system.toml /etc/codex/config.toml
RUN set -eux; \
    install -d -o 0 -g 0 -m 0755 /etc/codex /etc/codex/hooks /etc/codex/hooks/guard-vnext; \
    for dir in /etc/codex /etc/codex/hooks /etc/codex/hooks/guard-vnext; do \
      test "$(stat -c %a:%u:%g "$dir")" = 755:0:0; \
    done; \
    PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=/etc/codex/hooks/guard-vnext \
      python3 -c 'import guard_vnext, observe_stop; assert guard_vnext.MAX_BLOCKS == 3'; \
    python3 -c 'import pathlib,tomllib; c=tomllib.loads(pathlib.Path("/etc/codex/config.toml").read_text()); h=c["hooks"]["Stop"][0]["hooks"][0]; m=c["mcp_servers"]["gitnexus"]; assert h["command"] == "python3 /etc/codex/hooks/guard-vnext/observe_stop.py" and h["timeout"] == 8; assert m["command"] == "/usr/local/bin/gitnexus" and m["args"] == ["mcp"]'; \
    test "$(stat -c %a:%u:%g /etc/codex/config.toml)" = 644:0:0; \
    test "$(stat -c %a:%u:%g /etc/codex/hooks/guard-vnext/guard_vnext.py)" = 644:0:0

RUN groupadd --gid 1000 multica \
    && useradd --uid 1000 --gid 1000 --create-home --home-dir /home/multica --shell /bin/bash multica \
    && install -d -o 1000 -g 1000 -m 0700 /home/multica/.ssh \
    && install -d -o 1000 -g 1000 -m 0755 /home/multica/.multica /home/multica/.hermes /home/multica/.pi/agent /home/multica/.codex /home/multica/.config/gh /home/multica/multica_workspaces \
    && install -d -o 1000 -g 1000 -m 0755 /run/multica-workspace \
    && printf '%s\n' 'multica ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/multica \
    && chmod 0440 /etc/sudoers.d/multica \
    && visudo -cf /etc/sudoers.d/multica

# Multica + Codex discovers user skills under HOME/.agents/skills.
# Copy the pinned offline payload as the runtime user; do not install into CODEX_HOME.
RUN set -eux; \
    install -d -o 1000 -g 1000 -m 0755 /home/multica/.agents /home/multica/.agents/skills; \
    su -s /bin/bash multica -c 'cp -R /opt/gitnexus/codex-skills/. /home/multica/.agents/skills/'

# Validate the complete runtime contract. Multica comes from the bootstrap image;
# every other tool above comes from TUNA/npmmirror-backed server-side installation.
RUN set -eux; \
    su -s /bin/bash multica -c 'set -euo pipefail; id -u; id -g; test "$HOME" = /home/multica; \
      pi --version; codex --version; multica version; gitnexus --version; hermes --version; hermes acp --check; gh --version; docker --version; \
      chromium --version; chrome-devtools-mcp --version; python3 --version; jq --version; pnpm --version; \
      fc-match "Noto Sans CJK SC" | grep -qi "NotoSansCJK"; \
      command -v host; command -v dig; command -v nslookup; command -v ping; command -v wget; \
      command -v ip; command -v ss; command -v nc; command -v traceroute; \
      printf "%s\n" "checking system Codex config readability"; \
      stat -c "%a:%u:%g %n" /etc/codex /etc/codex/hooks /etc/codex/hooks/guard-vnext /etc/codex/config.toml; \
      test -x /etc/codex && test -x /etc/codex/hooks && test -x /etc/codex/hooks/guard-vnext; \
      test -r /etc/codex/config.toml; \
      printf "%s\n" "checking Guard hook readability"; test -r /etc/codex/hooks/guard-vnext/observe_stop.py; \
      printf "%s\n" "checking GitNexus Skill directory traversal and file readability"; \
      test -x "$HOME/.agents/skills" && test -x "$HOME/.agents/skills/gitnexus-cli"; \
      test -r "$HOME/.agents/skills/gitnexus-cli/SKILL.md"; \
      printf "%s\n" "checking non-root UID"; test "$(id -u)" = 1000'; \
    test "$(stat -c %a:%u:%g /home/multica/.ssh)" = 700:1000:1000; \
    test "$(stat -c %a:%u:%g /run/multica-workspace)" = 755:1000:1000

ENV GITNEXUS_LBUG_EXTENSION_INSTALL=load-only

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
COPY healthcheck.sh /usr/local/bin/healthcheck.sh
RUN chmod +x /usr/local/bin/entrypoint.sh /usr/local/bin/healthcheck.sh

ENV HOME=/home/multica
WORKDIR /home/multica/multica_workspaces
USER multica

ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/entrypoint.sh"]
CMD ["--no-auto-update"]
HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 CMD ["/usr/local/bin/healthcheck.sh"]
