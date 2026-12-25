# syntax=docker/dockerfile:1.7
FROM ubuntu:24.04

ARG TARGETARCH
ARG NODE_VERSION=26.15.1
ARG NODE_ARM64_SHA256=47740c479c839dec174bfffccda8207540211c4d33031759fa168472f2fa6420
ARG NODE_X64_SHA256=382e7f8a496c242fcfa2063d23d7904cb5b0629a6cb059e26548f047511e41ae
ARG BUN_VERSION=1.5.0
ARG MOONBIT_ARCHIVE_VERSION=1.0.0-rc3+cb8f75789-nightly
ARG MOONBIT_ARM64_SHA256=10f4a50b21a6fa7bfabf3580c8d09413797dd6a5b47c657e2ca2933d8679f476
ARG MOONBIT_X64_SHA256=6f3acaea7242fc1fd508705ffed9fa1a47b8e6026319e272da90ddce1f759ee5
ARG ONLYOFFICE_BUILDER_VERSION=10.0.5
ARG PLAYWRIGHT_VERSION=1.63.0

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=en_US.UTF-8 \
    LC_ALL=en_US.UTF-8 \
    TZ=UTC \
    MOON_HOME=/opt/moon \
    PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers \
    WASMOFFICE_QA_X2T=/opt/onlyoffice/documentbuilder/x2t \
    WASMOFFICE_QA_SOFFICE=/usr/bin/soffice \
    WASMOFFICE_QA_OFFLINE_CONTAINER=1 \
    WASMOFFICE_QA_ONLYOFFICE_VERSION=10.0.5 \
    PATH="/opt/moon/bin:/opt/bun/bin:/opt/node/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

RUN apt-get update && apt-get install --no-install-recommends -y \
      ca-certificates \
      curl \
      git \
      locales \
      xz-utils \
      unzip \
      zip \
      build-essential \
      pkg-config \
      qpdf \
      poppler-utils \
      poppler-data \
      imagemagick \
      libxml2-utils \
      libfribidi-bin \
      libharfbuzz-bin \
      fontconfig \
      fonts-liberation \
      fonts-dejavu-core \
      libreoffice-core \
      libreoffice-writer \
      libreoffice-calc \
      libreoffice-impress \
      libgtk-3-0t64 \
      libcups2t64 \
      libnss3 \
      libnspr4 \
      libatk1.0-0t64 \
      libatk-bridge2.0-0t64 \
      libdrm2 \
      libxkbcommon0 \
      libxcomposite1 \
      libxdamage1 \
      libxfixes3 \
      libxrandr2 \
      libgbm1 \
      libasound2t64 \
      libpango-1.0-0 \
      libcairo2 \
      libglib2.0-0t64 \
      libx11-6 \
      libxcb1 \
      libxext6 \
    && locale-gen en_US.UTF-8 \
    && rm -rf /var/lib/apt/lists/* \
    && if ! command -v magick >/dev/null 2>&1; then \
         printf '#!/bin/sh\nexec /usr/bin/convert "$@"\n' > /usr/local/bin/magick \
         && chmod +x /usr/local/bin/magick; \
       fi \
    && git config --system --add safe.directory '*'

# Install pinned Node.js
RUN set -eux; \
    case "${TARGETARCH}" in \
      arm64) node_arch=arm64; sha="${NODE_ARM64_SHA256}" ;; \
      amd64) node_arch=x64; sha="${NODE_X64_SHA256}" ;; \
      *) echo "Unsupported TARGETARCH: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    curl -fsSL "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-${node_arch}.tar.xz" -o /tmp/node.tar.xz; \
    echo "${sha}  /tmp/node.tar.xz" | sha256sum -c -; \
    mkdir -p /opt/node; \
    tar -xJf /tmp/node.tar.xz -C /opt/node --strip-components=1; \
    rm /tmp/node.tar.xz; \
    node --version

# Install pinned Bun
RUN set -eux; \
    case "${TARGETARCH}" in \
      arm64) bun_arch=aarch64 ;; \
      amd64) bun_arch=x64 ;; \
      *) echo "Unsupported TARGETARCH: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    curl -fsSL "https://github.com/oven-sh/bun/releases/download/bun-v${BUN_VERSION}/bun-linux-${bun_arch}.zip" -o /tmp/bun.zip; \
    mkdir -p /opt/bun/bin; \
    unzip -q /tmp/bun.zip -d /tmp/bun-unpack; \
    mv /tmp/bun-unpack/bun-linux-${bun_arch}/bun /opt/bun/bin/bun; \
    chmod +x /opt/bun/bin/bun; \
    rm -rf /tmp/bun.zip /tmp/bun-unpack; \
    bun --version

# Install pinned MoonBit toolchain + core library
RUN set -eux; \
    case "${TARGETARCH}" in \
      arm64) mb_arch=aarch64; sha="${MOONBIT_ARM64_SHA256}" ;; \
      amd64) mb_arch=x86_64; sha="${MOONBIT_X64_SHA256}" ;; \
      *) echo "Unsupported TARGETARCH: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    encoded="$(printf '%s' "${MOONBIT_ARCHIVE_VERSION}" | sed 's/+/%2B/g')"; \
    curl -fsSL "https://cli.moonbitlang.com/binaries/${encoded}/moonbit-linux-${mb_arch}.tar.gz" -o /tmp/moonbit.tar.gz; \
    echo "${sha}  /tmp/moonbit.tar.gz" | sha256sum -c -; \
    mkdir -p "${MOON_HOME}"; \
    tar -xzf /tmp/moonbit.tar.gz -C "${MOON_HOME}"; \
    ln -sfn moon "${MOON_HOME}/bin/moonx"; \
    chmod +x "${MOON_HOME}/bin/"*; \
    if [ -f "${MOON_HOME}/bin/internal/tcc" ]; then chmod +x "${MOON_HOME}/bin/internal/tcc"; fi; \
    rm /tmp/moonbit.tar.gz; \
    curl -fsSL "https://cli.moonbitlang.com/cores/core-${encoded}.tar.gz" -o /tmp/core.tar.gz; \
    mkdir -p "${MOON_HOME}/lib"; \
    tar -xzf /tmp/core.tar.gz -C "${MOON_HOME}/lib"; \
    rm /tmp/core.tar.gz; \
    if [ -d "${MOON_HOME}/lib/core" ]; then \
      moon -C "${MOON_HOME}/lib/core" bundle --warn-list -a --all; \
      moon -C "${MOON_HOME}/lib/core" bundle --warn-list -a --target wasm-gc --quiet; \
    fi; \
    moon version --all

# Install ONLYOFFICE DocumentBuilder (contains x2t + docbuilder)
RUN set -eux; \
    case "${TARGETARCH}" in \
      arm64) oo_arch=aarch64 ;; \
      amd64) oo_arch=x86_64 ;; \
      *) echo "Unsupported TARGETARCH: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    mkdir -p /tmp/oo-unpack /opt/onlyoffice; \
    curl -fsSL "https://github.com/ONLYOFFICE/DocumentBuilder/releases/download/v${ONLYOFFICE_BUILDER_VERSION}/onlyoffice-documentbuilder-linux-${oo_arch}.tar.xz" -o /tmp/oo.tar.xz; \
    tar -xJf /tmp/oo.tar.xz -C /tmp/oo-unpack; \
    x2t_path="$(find /tmp/oo-unpack -maxdepth 4 -type f -name x2t | head -n 1)"; \
    test -n "${x2t_path}"; \
    mv "$(dirname "${x2t_path}")" /opt/onlyoffice/documentbuilder; \
    rm -rf /tmp/oo.tar.xz /tmp/oo-unpack; \
    test -x /opt/onlyoffice/documentbuilder/x2t; \
    test -x /opt/onlyoffice/documentbuilder/docbuilder

# Pre-install Playwright Chromium matching test-lab's pinned @playwright/test version
RUN set -eux; \
    mkdir -p "${PLAYWRIGHT_BROWSERS_PATH}"; \
    bun x "playwright@${PLAYWRIGHT_VERSION}" install --with-deps chromium; \
    rm -rf /var/lib/apt/lists/*

# Install Python 3 for PDF preparation unit tests (separate layer keeps prior layers cached)
RUN apt-get update && apt-get install --no-install-recommends -y python3 \
    && rm -rf /var/lib/apt/lists/*

# Build pinned qpdf 12.4.1 to match compatibility.json oracle (separate layer keeps prior layers cached)
ARG QPDF_VERSION=12.4.1
ARG QPDF_SHA256=f045aa277be2356ff53a89a8622945958291177d2483afc20ede7c8a8cd3873c
RUN set -eux; \
    apt-get update && apt-get install --no-install-recommends -y \
      cmake \
      libjpeg-turbo8-dev \
      zlib1g-dev \
      libssl-dev; \
    apt-get remove -y qpdf; \
    curl -fsSL --retry 3 "https://github.com/qpdf/qpdf/releases/download/v${QPDF_VERSION}/qpdf-${QPDF_VERSION}.tar.gz" -o /tmp/qpdf.tar.gz; \
    echo "${QPDF_SHA256}  /tmp/qpdf.tar.gz" | sha256sum -c -; \
    mkdir -p /tmp/qpdf-src; \
    tar -xzf /tmp/qpdf.tar.gz -C /tmp/qpdf-src --strip-components=1; \
    cmake -S /tmp/qpdf-src -B /tmp/qpdf-build \
      -DCMAKE_BUILD_TYPE=Release \
      -DBUILD_DOC=OFF \
      -DBUILD_TESTING=OFF \
      -DCMAKE_INSTALL_PREFIX=/usr/local; \
    cmake --build /tmp/qpdf-build -j"$(nproc)"; \
    cmake --install /tmp/qpdf-build; \
    ldconfig; \
    rm -rf /tmp/qpdf.tar.gz /tmp/qpdf-src /tmp/qpdf-build; \
    apt-get purge -y --auto-remove cmake libjpeg-turbo8-dev zlib1g-dev libssl-dev; \
    rm -rf /var/lib/apt/lists/*; \
    qpdf --version | head -n 1 | grep -F "qpdf version ${QPDF_VERSION}"

# Install ffmpeg for PPTX external media clip crash-replay tests (separate layer keeps prior layers cached)
RUN apt-get update && apt-get install --no-install-recommends -y ffmpeg \
    && rm -rf /var/lib/apt/lists/* \
    && ffmpeg -version | head -n 1

# Install pinned Rust toolchain for native CLI and P38 raster parity builds (separate layer keeps prior layers cached)
ARG RUST_VERSION=1.98.0
ENV RUSTUP_HOME=/opt/rustup \
    CARGO_HOME=/opt/cargo \
    PATH="/opt/cargo/bin:${PATH}"
RUN set -eux; \
    curl --proto '=https' --tlsv1.2 -fsSL --retry 3 https://sh.rustup.rs -o /tmp/rustup-init.sh; \
    sh /tmp/rustup-init.sh -y --profile minimal --default-toolchain "${RUST_VERSION}" --no-modify-path; \
    rm -f /tmp/rustup-init.sh; \
    rm -rf "${CARGO_HOME}/registry/cache" "${CARGO_HOME}/registry/src"; \
    rustc --version; \
    cargo --version

WORKDIR /workspace
