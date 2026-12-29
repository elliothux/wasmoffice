# syntax=docker/dockerfile:1.7
FROM ubuntu:24.04

ARG TARGETARCH
ARG NODE_VERSION=26.15.1
ARG NODE_ARM64_SHA256=47740c479c839dec174bfffccda8207540211c4d33031759fa168472f2fa6420
ARG NODE_X64_SHA256=382e7f8a496c242fcfa2063d23d7904cb5b0629a6cb059e26548f047511e41ae
ARG BUN_VERSION=1.5.0
ARG MOONBIT_ARCHIVE_VERSION=1.0.0-rc3+c15c49a0e-nightly
ARG MOONBIT_ARM64_SHA256=3f0db4d4e65556f32028145426c6383225b2b2da856605da253b04af69fbc379
ARG MOONBIT_X64_SHA256=06b1e589d317a6e80491ef459875df3f2041d0c63112aba45edee4d39e7e3ead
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

# Pre-install Playwright Chromium and Firefox matching internal/test-lab's pinned @playwright/test version
RUN set -eux; \
    mkdir -p "${PLAYWRIGHT_BROWSERS_PATH}"; \
    bun x "playwright@${PLAYWRIGHT_VERSION}" install --with-deps chromium firefox; \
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

# Install P54 multi-language release/CI toolchains (OpenJDK 25 LTS, Maven, Ruby, OTP 27.3.4.9, Elixir 1.18.6, nfpm v2.49.2)
ARG JDK25_URL_AMD64="https://github.com/adoptium/temurin25-binaries/releases/download/jdk-25.0.5.1%2B2/OpenJDK25U-jdk_x64_linux_hotspot_25.0.5.1_2.tar.gz"
ARG JDK25_SHA256_AMD64=760f91b22c3efc9bd1b64ff950598231be82928cc807e30691a0e7a2995a62c0
ARG JDK25_URL_ARM64="https://github.com/adoptium/temurin25-binaries/releases/download/jdk-25.0.5.1%2B2/OpenJDK25U-jdk_aarch64_linux_hotspot_25.0.5.1_2.tar.gz"
ARG JDK25_SHA256_ARM64=c37879e0d08eeb1baa69fcbb7758cd455b7b1c0ceab1e2a136ccb1713c530984
ARG OTP_VERSION=27.3.4.9
ARG OTP_SHA256_AMD64=a9864f486e575e5e1c8e507641168bc31dbb43d7cfa8e124d5e8b67a6f6248d2
ARG OTP_SHA256_ARM64=9d87af3fd492640e2e2d8eb29ad2947bdc35b00a2f08fc194778a85dd739e5cd
ARG ELIXIR_VERSION=v1.18.6-otp-27
ARG ELIXIR_SHA256=a116bc251166815787fd9023b28533bae4059bb668cff767830506a211191e08
ARG NFPM_VERSION=2.49.2
ARG NFPM_SHA256_AMD64=494554fc9105c0bcea5c5e8e6cb9b4ac155ff5b22f27501c9e9e8d8803ca1c15
ARG NFPM_SHA256_ARM64=c8fbda66464c76d0dff238ac6edbca5d818c14b333a10611f7dd9a492b7cefde
ENV JAVA_HOME=/opt/jdk-25 \
    PATH="/opt/jdk-25/bin:/opt/erlang/bin:/opt/elixir/bin:${PATH}"
RUN set -eux; \
    apt-get update && apt-get install --no-install-recommends -y \
      librsvg2-bin \
      python3-venv \
      python3-pip \
      maven \
      ruby \
      ruby-dev \
      gnupg \
      libncurses6 \
      libtinfo6 \
      libssl3t64 \
      zlib1g \
      libsctp1; \
    case "${TARGETARCH}" in \
      arm64) \
        jdk_url="${JDK25_URL_ARM64}"; jdk_sha="${JDK25_SHA256_ARM64}"; \
        otp_arch=arm64; otp_sha="${OTP_SHA256_ARM64}"; \
        nfpm_arch=arm64; nfpm_sha="${NFPM_SHA256_ARM64}" ;; \
      amd64) \
        jdk_url="${JDK25_URL_AMD64}"; jdk_sha="${JDK25_SHA256_AMD64}"; \
        otp_arch=amd64; otp_sha="${OTP_SHA256_AMD64}"; \
        nfpm_arch=x86_64; nfpm_sha="${NFPM_SHA256_AMD64}" ;; \
      *) echo "Unsupported TARGETARCH: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    curl -fsSL --retry 3 "${jdk_url}" -o /tmp/jdk25.tar.gz; \
    echo "${jdk_sha}  /tmp/jdk25.tar.gz" | sha256sum -c -; \
    mkdir -p /opt/jdk-25; \
    tar -xzf /tmp/jdk25.tar.gz -C /opt/jdk-25 --strip-components=1; \
    rm /tmp/jdk25.tar.gz; \
    curl -fsSL --retry 3 "https://builds.hex.pm/builds/otp/${otp_arch}/ubuntu-24.04/OTP-${OTP_VERSION}.tar.gz" -o /tmp/otp.tar.gz; \
    echo "${otp_sha}  /tmp/otp.tar.gz" | sha256sum -c -; \
    mkdir -p /opt/erlang; \
    tar -xzf /tmp/otp.tar.gz -C /opt/erlang --strip-components=1; \
    /opt/erlang/Install -minimal /opt/erlang; \
    rm /tmp/otp.tar.gz; \
    curl -fsSL --retry 3 "https://builds.hex.pm/builds/elixir/${ELIXIR_VERSION}.zip" -o /tmp/elixir.zip; \
    echo "${ELIXIR_SHA256}  /tmp/elixir.zip" | sha256sum -c -; \
    mkdir -p /opt/elixir; \
    unzip -q /tmp/elixir.zip -d /opt/elixir; \
    rm /tmp/elixir.zip; \
    curl -fsSL --retry 3 "https://github.com/goreleaser/nfpm/releases/download/v${NFPM_VERSION}/nfpm_${NFPM_VERSION}_Linux_${nfpm_arch}.tar.gz" -o /tmp/nfpm.tar.gz; \
    echo "${nfpm_sha}  /tmp/nfpm.tar.gz" | sha256sum -c -; \
    mkdir -p /tmp/nfpm; \
    tar -xzf /tmp/nfpm.tar.gz -C /tmp/nfpm; \
    install -m 0755 /tmp/nfpm/nfpm /usr/local/bin/nfpm; \
    rm -rf /tmp/nfpm /tmp/nfpm.tar.gz /var/lib/apt/lists/*; \
    java -version; \
    mvn -version; \
    ruby --version; \
    elixir --version; \
    nfpm --version

# Install jq and pinned GitHub CLI for release validation inside the CI image (separate layer keeps prior layers cached)
ARG GH_VERSION=2.108.0
ARG GH_SHA256_AMD64=09e70fd99387e52be0194131aafbac111d3404970ccc0a936f77654bba5f691e
ARG GH_SHA256_ARM64=46bb1b078dc84ce817b6a14dc1eeb3e1d7c7e6c16f61a84b73ed8a2f4466df02
RUN set -eux; \
    apt-get update && apt-get install --no-install-recommends -y jq; \
    case "${TARGETARCH}" in \
      arm64) gh_arch=arm64; gh_sha="${GH_SHA256_ARM64}" ;; \
      amd64) gh_arch=amd64; gh_sha="${GH_SHA256_AMD64}" ;; \
      *) echo "Unsupported TARGETARCH: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    curl -fsSL --retry 3 "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_linux_${gh_arch}.tar.gz" -o /tmp/gh.tar.gz; \
    echo "${gh_sha}  /tmp/gh.tar.gz" | sha256sum -c -; \
    mkdir -p /tmp/gh; \
    tar -xzf /tmp/gh.tar.gz -C /tmp/gh --strip-components=1; \
    install -m 0755 /tmp/gh/bin/gh /usr/local/bin/gh; \
    rm -rf /tmp/gh /tmp/gh.tar.gz /var/lib/apt/lists/*; \
    jq --version; \
    gh --version

# Pre-populate MoonBit registry index so standalone .mbtx scripts resolve dependencies without a cold moon update
RUN set -eux; \
    moon update; \
    test -d "${MOON_HOME}/registry/index"

# Install pinned Node.js 24.0.0 floor runtime for dual-version Layer 1 verification
ARG NODE24_VERSION=24.0.0
ARG NODE24_ARM64_SHA256=d40ec7ffe0b82b02dce94208c84351424099bd70fa3a42b65c46d95322305040
ARG NODE24_X64_SHA256=59b8af617dccd7f9f68cc8451b2aee1e86d6bd5cb92cd51dd6216a31b707efd7
ENV WASMOFFICE_NODE24_BIN=/opt/node24/bin/node
RUN set -eux; \
    case "${TARGETARCH}" in \
      arm64) node_arch=arm64; sha="${NODE24_ARM64_SHA256}" ;; \
      amd64) node_arch=x64; sha="${NODE24_X64_SHA256}" ;; \
      *) echo "Unsupported TARGETARCH: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    curl -fsSL --retry 3 "https://nodejs.org/dist/v${NODE24_VERSION}/node-v${NODE24_VERSION}-linux-${node_arch}.tar.xz" -o /tmp/node24.tar.xz; \
    echo "${sha}  /tmp/node24.tar.xz" | sha256sum -c -; \
    mkdir -p /opt/node24; \
    tar -xJf /tmp/node24.tar.xz -C /opt/node24 --strip-components=1; \
    rm /tmp/node24.tar.xz; \
    "${WASMOFFICE_NODE24_BIN}" --version | grep -Fx "v${NODE24_VERSION}"

WORKDIR /workspace
