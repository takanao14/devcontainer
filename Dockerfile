FROM ubuntu:26.04 AS mise-bootstrap

# renovate: datasource=github-releases depName=jdx/mise
ARG MISE_VERSION=2026.10.10

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        bash bash-completion build-essential ca-certificates curl \
        file git gnupg iproute2 iputils-ping jq less locales \
        nodejs npm openssh-client procps ripgrep rsync shellcheck sudo tar unzip vim-tiny wget zip \
    && locale-gen en_US.UTF-8 \
    && rm -rf /var/lib/apt/lists/*

# Bootstrap version and digests are recorded in tools/common/SOURCE.
RUN set -eu; \
    arch=$(dpkg --print-architecture); \
    case "$arch" in \
        amd64) asset=x64; checksum=7d79972e15549b286dcf9e25ef8c4fcef3d9fd7c0332d11cdfbc7d2842c418be ;; \
        arm64) asset=arm64; checksum=3978fbccfa2284b12e46cbf6df53cae118ec1f2fa780b6a204e6c9c792b620f6 ;; \
        *) echo "Unsupported mise architecture: $arch" >&2; exit 1 ;; \
    esac; \
    curl -fsSL --retry 3 "https://github.com/jdx/mise/releases/download/v${MISE_VERSION}/mise-v${MISE_VERSION}-linux-$asset" -o /tmp/mise; \
    printf '%s  /tmp/mise\n' "$checksum" | sha256sum -c -; \
    install -m 0755 /tmp/mise /usr/local/bin/mise; \
    rm /tmp/mise

FROM mise-bootstrap
ARG USERNAME=developer
ARG USER_UID=1000
ARG USER_GID=1000
COPY tools/common/ /usr/local/share/devcontainer-images/common-tools/
RUN set -eu; \
    export MISE_CONFIG_FILE=/usr/local/share/devcontainer-images/common-tools/config.toml; \
    export MISE_DATA_DIR=/opt/dev-tools/mise; \
    export MISE_CACHE_DIR=/tmp/mise-cache; \
    mise install --yes --locked; \
    ln -s "$(mise which yq)" /usr/local/bin/yq; \
    rm -rf /tmp/mise-cache

# Ubuntu's base image includes a user with UID 1000.
RUN if id ubuntu >/dev/null 2>&1; then userdel -r ubuntu; fi \
    && groupadd --gid "${USER_GID}" "${USERNAME}" \
    && useradd --uid "${USER_UID}" --gid "${USER_GID}" --create-home --shell /bin/bash "${USERNAME}" \
    && printf '%s ALL=(ALL) PASSWD:ALL\n' "${USERNAME}" > "/etc/sudoers.d/${USERNAME}" \
    && chmod 0440 "/etc/sudoers.d/${USERNAME}"

RUN set -eu; \
    build_epoch=$(date -u +%s); \
    cutoff=$(date -u -d "@$((build_epoch - 172800))" +%Y-%m-%dT%H:%M:%SZ); \
    npm install -g --before="$cutoff" @openai/codex@latest @anthropic-ai/claude-code@latest; \
    npm cache clean --force; \
    mkdir -p /usr/local/share/devcontainer-images; \
    printf '%s\n' "$cutoff" > /usr/local/share/devcontainer-images/npm-before.txt

RUN set -eu; \
    arch=$(dpkg --print-architecture); \
    case "$arch" in \
        amd64) asset=agy_cli_linux_x64.tar.gz ;; \
        arm64) asset=agy_cli_linux_arm64.tar.gz ;; \
        *) echo "Unsupported Antigravity architecture: $arch" >&2; exit 1 ;; \
    esac; \
    cutoff=$(cat /usr/local/share/devcontainer-images/npm-before.txt); \
    releases=$(curl -fsSL --retry 3 https://api.github.com/repos/google-antigravity/antigravity-cli/releases); \
    release=$(printf '%s' "$releases" | jq -ec --arg cutoff "$cutoff" ' \
        map(select(.draft == false and .prerelease == false and .published_at <= $cutoff)) \
        | max_by(.published_at) // error("No Antigravity release meets the age policy")'); \
    asset_info=$(printf '%s' "$release" | jq -ec --arg name "$asset" '.assets[] | select(.name == $name)'); \
    digest=$(printf '%s' "$asset_info" | jq -er '.digest | select(test("^sha256:[0-9a-f]{64}$")) | ltrimstr("sha256:")'); \
    url=$(printf '%s' "$asset_info" | jq -er '.browser_download_url | select(startswith("https://github.com/google-antigravity/antigravity-cli/releases/download/"))'); \
    staging=$(mktemp -d); \
    archive="$staging/agy.tar.gz"; \
    curl -fsSL --retry 3 "$url" -o "$archive"; \
    printf '%s  %s\n' "$digest" "$archive" | sha256sum -c -; \
    tar -xzf "$archive" -C "$staging" antigravity; \
    install -m 0755 "$staging/antigravity" /usr/local/bin/agy; \
    rm -rf "$staging"

# Keep the complete native package (including helpers) owned by the image.
RUN set -eu; \
    manifest=$(find /usr/local/lib/node_modules/@openai/codex -name codex-package.json); \
    test -f "$manifest"; \
    package=$(dirname "$manifest"); \
    for executable in bin/codex bin/codex-code-mode-host codex-path/rg codex-resources/bwrap; do \
        test -x "$package/$executable"; \
    done; \
    ln -s "$package" /usr/local/share/devcontainer-images/codex-package
COPY --chmod=0755 scripts/codex-daemon-prepare.sh /usr/local/bin/devcontainer-codex-prepare

RUN { codex --version && claude --version && agy --version && node --version; } \
    > /usr/local/share/devcontainer-images/versions.txt
ENV LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 \
    MISE_MINIMUM_RELEASE_AGE=2d \
    CODEX_HOME=/home/developer/.codex \
    CLAUDE_CONFIG_DIR=/home/developer/.claude \
    DISABLE_UPDATES=1 DISABLE_AUTOUPDATER=1 AGY_CLI_DISABLE_AUTO_UPDATE=true
USER ${USERNAME}
RUN mkdir -p /home/developer/.codex /home/developer/.claude \
    && install -d -m 0700 /home/developer/.gemini
WORKDIR /workspace
CMD ["bash"]
