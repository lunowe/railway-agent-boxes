# syntax=docker/dockerfile:1.7
#
# One repo, three boxes. The last stage picks the target named by AGENT_BOX:
#   workstation  browser terminal (ttyd + tmux) and code-server behind Caddy
#   t3code       T3 Code server (its own pairing auth)
#   opencode     OpenCode server behind Caddy
# Railway services point at boxes/<box>/Dockerfile, which are copies of this file
# with a different AGENT_BOX default (scripts/sync-dockerfiles.sh writes them).
# Local build: docker build --build-arg AGENT_BOX=opencode -t opencode-box .
#
# Every download is pinned to an exact version and checked against a SHA-256.
# Bump a version: change the ARG and both checksums (see README "Updating pins").

ARG AGENT_BOX=workstation

FROM ubuntu:24.04@sha256:168a88cc61bdd95c8f871e3903d4e0a525e340c2b28a70dadd6d1503ecc7c391 AS base

ARG TARGETARCH
ARG NODE_VERSION=24.23.0
ARG NODE_SHA256_AMD64=2fc22187ff0f84142061112bb34fa8e1f5161172f0735b8aa98ba45917fa2369
ARG NODE_SHA256_ARM64=2887a787e600588c0bac69748f8544b5627aff1e6957634225e6f59940297d7b
ARG CADDY_VERSION=2.11.9
ARG CADDY_SHA256_AMD64=5b8cb7faf8726a2028ad96a66e54e6e81e8f361bc6175e5d22bbd997cc5177fb
ARG CADDY_SHA256_ARM64=5e377cff994fc9362a6fcf695c53f226cfca3a3ef85bd3a3687cf252d6310165
ARG UV_VERSION=0.13.13
ARG UV_SHA256_AMD64=f5721ccf97321af0b405ca7d615a830a332848e3dfb293bcd93e95c829ab37a9
ARG UV_SHA256_ARM64=0fde2c32458c8679c6abfd391a99a3c313527d777859ac2331aa9882bff0aa9e
ARG GH_VERSION=2.106.1
ARG GH_SHA256_AMD64=1bbab1a7006c882dcfb729ea48dd592958b0a681b38da26692018f941955266d
ARG GH_SHA256_ARM64=b661012cb007e5bb27ddc95946c1a4280d266f93af0c99cae7623b7480b72024
ARG OPENCODE_VERSION=2.4.5
ARG OPENCODE_SHA256_AMD64=51a439e5522d4dd05c2ac8e97cf3cfddeffdc3d4116f644acb901741d940fdff
ARG OPENCODE_SHA256_ARM64=d9728b00903624972871c9c19d5c66a1851f8499d532c93666acf5a465454a5e

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# System packages. Ubuntu's archive is versioned by the pinned base image digest.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates curl wget git git-lfs openssh-client openssh-server \
      build-essential pkg-config python3 python3-venv python3-pip python3-dev \
      ripgrep fd-find jq tmux less vim-tiny nano unzip zip xz-utils file \
      procps iproute2 htop tini gosu tzdata locales sqlite3 \
 && ln -s /usr/bin/fdfind /usr/local/bin/fd \
 && rm -f /etc/ssh/ssh_host_* \
 && rm -rf /var/lib/apt/lists/*

# Pinned binaries: arch-specific URL + checksum, verified before anything runs.
RUN set -eu; \
    case "${TARGETARCH:-amd64}" in \
      amd64) NODE_ARCH=x64;   NODE_SHA=$NODE_SHA256_AMD64;  GO_ARCH=amd64; CADDY_SHA=$CADDY_SHA256_AMD64; \
             UV_ARCH=x86_64;  UV_SHA=$UV_SHA256_AMD64;       GH_SHA=$GH_SHA256_AMD64; \
             OC_ARCH=x64;     OC_SHA=$OPENCODE_SHA256_AMD64 ;; \
      arm64) NODE_ARCH=arm64; NODE_SHA=$NODE_SHA256_ARM64;  GO_ARCH=arm64; CADDY_SHA=$CADDY_SHA256_ARM64; \
             UV_ARCH=aarch64; UV_SHA=$UV_SHA256_ARM64;       GH_SHA=$GH_SHA256_ARM64; \
             OC_ARCH=arm64;   OC_SHA=$OPENCODE_SHA256_ARM64 ;; \
      *) echo "unsupported arch ${TARGETARCH}"; exit 1 ;; \
    esac; \
    fetch() { curl -fsSL --retry 3 -o "$2" "$1" && echo "$3  $2" | sha256sum -c -; }; \
    cd /tmp; \
    fetch "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-${NODE_ARCH}.tar.xz" node.tar.xz "$NODE_SHA"; \
    tar -xJf node.tar.xz -C /usr/local --strip-components=1 --no-same-owner \
      --exclude='*/CHANGELOG.md' --exclude='*/README.md' --exclude='*/LICENSE' --exclude='*/include'; \
    fetch "https://github.com/caddyserver/caddy/releases/download/v${CADDY_VERSION}/caddy_${CADDY_VERSION}_linux_${GO_ARCH}.tar.gz" caddy.tgz "$CADDY_SHA"; \
    tar -xzf caddy.tgz -C /usr/local/bin caddy; \
    fetch "https://github.com/astral-sh/uv/releases/download/${UV_VERSION}/uv-${UV_ARCH}-unknown-linux-gnu.tar.gz" uv.tgz "$UV_SHA"; \
    tar -xzf uv.tgz -C /usr/local/bin --strip-components=1; \
    fetch "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_linux_${GO_ARCH}.tar.gz" gh.tgz "$GH_SHA"; \
    tar -xzf gh.tgz -C /usr/local --strip-components=1 --no-same-owner "gh_${GH_VERSION}_linux_${GO_ARCH}/bin/gh"; \
    fetch "https://github.com/anomalyco/opencode/releases/download/v${OPENCODE_VERSION}/opencode-linux-${OC_ARCH}.tar.gz" opencode.tgz "$OC_SHA"; \
    tar -xzf opencode.tgz -C /usr/local/bin opencode; \
    chown root:root /usr/local/bin/*; chmod 0755 /usr/local/bin/*; \
    rm -rf /tmp/*; \
    node --version; caddy version; uv --version; gh --version | head -1; opencode --version

# Agent CLIs from a committed lockfile (integrity hashes for every package).
COPY agents/package.json agents/package-lock.json /opt/agents/
RUN cd /opt/agents \
 && npm ci --omit=dev --no-audit --no-fund \
 && rm -rf node_modules/@anthropic-ai/claude-code-linux-*-musl \
 && npm cache clean --force \
 && /opt/agents/node_modules/.bin/claude --version \
 && /opt/agents/node_modules/.bin/codex --version

# Unprivileged user. Ubuntu 24.04 ships "ubuntu" with uid 1000; replace it with dev.
# "*" = no password but not locked, so key-only SSH works while password login is impossible.
RUN userdel -r ubuntu 2>/dev/null || true \
 && useradd --uid 1000 --user-group --create-home --shell /bin/bash dev \
 && usermod -p '*' dev \
 && useradd --system --no-create-home --shell /usr/sbin/nologin --home-dir /nonexistent caddy

COPY rootfs/ /
RUN chmod 0755 /usr/local/bin/box-* \
 && cp -a /etc/skel/. /home/dev/ && chown -R dev:dev /home/dev

# dev's own PATH (self-updated agents in ~/.local, ~/.npm-global first) is set by
# box-entrypoint and /etc/profile.d/agent-box.sh; this one also serves `railway ssh` (root).
ENV IS_SANDBOX=1 \
    PATH=/opt/agents/node_modules/.bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

ENTRYPOINT ["/usr/bin/tini", "-g", "--", "/usr/local/bin/box-entrypoint"]

# ---------------------------------------------------------------------------
FROM base AS workstation

ARG TARGETARCH
ARG TTYD_VERSION=1.7.7
ARG TTYD_SHA256_AMD64=8a217c968aba172e0dbf3f34447218dc015bc4d5e59bf51db2f2cd12b7be4f55
ARG TTYD_SHA256_ARM64=b38acadd89d1d396a0f5649aa52c539edbad07f4bc7348b27b4f4b7219dd4165
ARG CODE_SERVER_VERSION=4.149.0
ARG CODE_SERVER_SHA256_AMD64=2a6afc1696d11214b03ac6114e7a46e87d6454efb022f9d5bee4d1fd10e510c1
ARG CODE_SERVER_SHA256_ARM64=f9b22c68c3a6a4ecacd06ff6ad800f2913af33c6c87dfa5715f0b54fedbc7067

RUN set -eu; \
    case "${TARGETARCH:-amd64}" in \
      amd64) T_ARCH=x86_64;  T_SHA=$TTYD_SHA256_AMD64; CS_ARCH=amd64; CS_SHA=$CODE_SERVER_SHA256_AMD64 ;; \
      arm64) T_ARCH=aarch64; T_SHA=$TTYD_SHA256_ARM64; CS_ARCH=arm64; CS_SHA=$CODE_SERVER_SHA256_ARM64 ;; \
    esac; \
    fetch() { curl -fsSL --retry 3 -o "$2" "$1" && echo "$3  $2" | sha256sum -c -; }; \
    cd /tmp; \
    fetch "https://github.com/tsl0922/ttyd/releases/download/${TTYD_VERSION}/ttyd.${T_ARCH}" ttyd "$T_SHA"; \
    install -m 0755 ttyd /usr/local/bin/ttyd; \
    fetch "https://github.com/coder/code-server/releases/download/v${CODE_SERVER_VERSION}/code-server-${CODE_SERVER_VERSION}-linux-${CS_ARCH}.tar.gz" cs.tgz "$CS_SHA"; \
    mkdir -p /opt/code-server; \
    tar -xzf cs.tgz -C /opt/code-server --strip-components=1 --no-same-owner; \
    ln -s /opt/code-server/bin/code-server /usr/local/bin/code-server; \
    rm -rf /tmp/*; \
    ttyd --version; code-server --version | head -1; rm -rf /root/.config /root/.local

ENV AGENT_BOX=workstation

# ---------------------------------------------------------------------------
FROM base AS t3code

ARG TARGETARCH
ARG T3_VERSION=0.1.14
ARG T3_SHA256_AMD64=fa7dac81fc43fe23a0fca9aff1dfbbd3aee1c34de8081a5c3055246153ced0d2
ARG T3_SHA256_ARM64=33044030a98677fd09fc47eb2ad01eea166c53416be25fe46269c97fe27c82af

# The official release archive of the `t3` CLI (what `npm i -g t3` downloads), unmodified.
RUN set -eu; \
    case "${TARGETARCH:-amd64}" in \
      amd64) A=linux-x64;   SHA=$T3_SHA256_AMD64 ;; \
      arm64) A=linux-arm64; SHA=$T3_SHA256_ARM64 ;; \
    esac; \
    cd /tmp; \
    curl -fsSL --retry 3 -o t3.tgz "https://github.com/pingdotgg/t3code/releases/download/v${T3_VERSION}/t3-${T3_VERSION}-${A}.tar.gz"; \
    echo "$SHA  t3.tgz" | sha256sum -c -; \
    mkdir -p /opt/t3; \
    tar -xzf t3.tgz -C /opt/t3 --strip-components=1 --no-same-owner; \
    ln -s /opt/t3/t3 /usr/local/bin/t3; \
    rm -rf /tmp/*; \
    t3 --version

ENV AGENT_BOX=t3code

# ---------------------------------------------------------------------------
FROM base AS opencode
ENV AGENT_BOX=opencode

# ---------------------------------------------------------------------------
FROM ${AGENT_BOX} AS final
