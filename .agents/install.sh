#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

NODE_VERSION="26.15.1"
NODE_ARM64_SHA256="47740c479c839dec174bfffccda8207540211c4d33031759fa168472f2fa6420"
NODE_X64_SHA256="382e7f8a496c242fcfa2063d23d7904cb5b0629a6cb059e26548f047511e41ae"
BUN_VERSION="1.5.0"
MOONBIT_ARCHIVE_VERSION="1.0.0-rc3+c15c49a0e-nightly"
MOONBIT_ARM64_SHA256="3f0db4d4e65556f32028145426c6383225b2b2da856605da253b04af69fbc379"
MOONBIT_X64_SHA256="06b1e589d317a6e80491ef459875df3f2041d0c63112aba45edee4d39e7e3ead"
QPDF_VERSION="12.4.1"
QPDF_SHA256="f045aa277be2356ff53a89a8622945958291177d2483afc20ede7c8a8cd3873c"

case "$(uname -m)" in
  aarch64 | arm64)
    node_arch="arm64"
    node_sha="${NODE_ARM64_SHA256}"
    bun_arch="aarch64"
    mb_arch="aarch64"
    mb_sha="${MOONBIT_ARM64_SHA256}"
    ;;
  x86_64 | amd64)
    node_arch="x64"
    node_sha="${NODE_X64_SHA256}"
    bun_arch="x64"
    mb_arch="x86_64"
    mb_sha="${MOONBIT_X64_SHA256}"
    ;;
  *)
    echo "Unsupported architecture: $(uname -m)" >&2
    exit 1
    ;;
esac

tmpdir="$(mktemp -d)"
trap 'rm -rf "${tmpdir}"' EXIT

touch "${HOME}/.bashrc"

mkdir -p "${HOME}/.local"

if [ "$("${HOME}/.local/node/bin/node" --version 2>/dev/null || true)" != "v${NODE_VERSION}" ]; then
  echo "Installing Node.js ${NODE_VERSION} (${node_arch})..."
  curl -fsSL --retry 3 "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-${node_arch}.tar.xz" -o "${tmpdir}/node.tar.xz"
  echo "${node_sha}  ${tmpdir}/node.tar.xz" | sha256sum -c -
  mkdir -p "${tmpdir}/node"
  tar -xJf "${tmpdir}/node.tar.xz" -C "${tmpdir}/node" --strip-components=1
  rm -rf "${HOME}/.local/node"
  mv "${tmpdir}/node" "${HOME}/.local/node"
fi

if [ "$("${HOME}/.local/bun/bin/bun" --version 2>/dev/null || true)" != "${BUN_VERSION}" ]; then
  echo "Installing Bun ${BUN_VERSION} (${bun_arch})..."
  curl -fsSL --retry 3 "https://github.com/oven-sh/bun/releases/download/bun-v${BUN_VERSION}/bun-linux-${bun_arch}.zip" -o "${tmpdir}/bun.zip"
  mkdir -p "${tmpdir}/bun-unpack" "${HOME}/.local/bun/bin"
  unzip -q "${tmpdir}/bun.zip" -d "${tmpdir}/bun-unpack"
  mv "${tmpdir}/bun-unpack/bun-linux-${bun_arch}/bun" "${HOME}/.local/bun/bin/bun"
  chmod +x "${HOME}/.local/bun/bin/bun"
  ln -sfn bun "${HOME}/.local/bun/bin/bunx"
fi

export MOON_HOME="${HOME}/.moon"
if [ "$(cat "${MOON_HOME}/.wasmoffice-toolchain-version" 2>/dev/null || true)" != "${MOONBIT_ARCHIVE_VERSION}" ] \
  || [ ! -x "${MOON_HOME}/bin/moon" ] \
  || [ ! -d "${MOON_HOME}/lib/core/_build" ]; then
  echo "Installing MoonBit ${MOONBIT_ARCHIVE_VERSION} (${mb_arch})..."
  encoded="$(printf '%s' "${MOONBIT_ARCHIVE_VERSION}" | sed 's/+/%2B/g')"
  curl -fsSL --retry 3 "https://cli.moonbitlang.com/binaries/${encoded}/moonbit-linux-${mb_arch}.tar.gz" -o "${tmpdir}/moonbit.tar.gz"
  echo "${mb_sha}  ${tmpdir}/moonbit.tar.gz" | sha256sum -c -
  mkdir -p "${MOON_HOME}"
  tar -xzf "${tmpdir}/moonbit.tar.gz" -C "${MOON_HOME}"
  ln -sfn moon "${MOON_HOME}/bin/moonx"
  chmod +x "${MOON_HOME}/bin/"*
  if [ -f "${MOON_HOME}/bin/internal/tcc" ]; then
    chmod +x "${MOON_HOME}/bin/internal/tcc"
  fi
  curl -fsSL --retry 3 "https://cli.moonbitlang.com/cores/core-${encoded}.tar.gz" -o "${tmpdir}/core.tar.gz"
  rm -rf "${MOON_HOME}/lib/core"
  mkdir -p "${MOON_HOME}/lib"
  tar -xzf "${tmpdir}/core.tar.gz" -C "${MOON_HOME}/lib"
  if [ -d "${MOON_HOME}/lib/core" ]; then
    PATH="${MOON_HOME}/bin:${PATH}" moon -C "${MOON_HOME}/lib/core" bundle --warn-list -a --all
    PATH="${MOON_HOME}/bin:${PATH}" moon -C "${MOON_HOME}/lib/core" bundle --warn-list -a --target wasm-gc --quiet
  fi
  printf '%s\n' "${MOONBIT_ARCHIVE_VERSION}" > "${MOON_HOME}/.wasmoffice-toolchain-version"
fi

mkdir -p "${HOME}/.local/bin"

need_qpdf=1
if [ "$("${HOME}/.local/qpdf/bin/qpdf" --version 2>/dev/null | head -n 1 || true)" = "qpdf version ${QPDF_VERSION}" ]; then
  need_qpdf=0
fi

if command -v apt-get >/dev/null 2>&1; then
  apt_prefix=()
  can_apt=0
  if [ "$(id -u)" -eq 0 ]; then
    can_apt=1
  elif command -v sudo >/dev/null 2>&1 && sudo -n apt-get --version >/dev/null 2>&1; then
    apt_prefix=(sudo)
    can_apt=1
  fi
  if [ "${can_apt}" -eq 1 ]; then
    required_pkgs=(
      ca-certificates
      curl
      git
      unzip
      zip
      poppler-utils
      poppler-data
      imagemagick
      libxml2-utils
      libfribidi-bin
      libharfbuzz-bin
      fontconfig
      fonts-liberation
      fonts-dejavu-core
      libreoffice-core
      libreoffice-writer
      libreoffice-calc
      libreoffice-impress
    )
    if [ "${need_qpdf}" -eq 1 ]; then
      required_pkgs+=(
        build-essential
        cmake
        libjpeg-turbo8-dev
        zlib1g-dev
        libssl-dev
      )
    fi
    missing_pkgs=()
    for pkg in "${required_pkgs[@]}"; do
      if ! dpkg -s "${pkg}" >/dev/null 2>&1; then
        missing_pkgs+=("${pkg}")
      fi
    done
    if [ "${#missing_pkgs[@]}" -gt 0 ]; then
      echo "Installing system packages: ${missing_pkgs[*]}..."
      "${apt_prefix[@]}" env DEBIAN_FRONTEND=noninteractive apt-get update
      "${apt_prefix[@]}" env DEBIAN_FRONTEND=noninteractive apt-get install --no-install-recommends -y "${missing_pkgs[@]}"
    fi
  else
    echo "Warning: skipping apt-get install (no root or passwordless sudo)" >&2
  fi
fi

if ! command -v magick >/dev/null 2>&1 && [ -x /usr/bin/convert ]; then
  printf '#!/bin/sh\nexec /usr/bin/convert "$@"\n' > "${HOME}/.local/bin/magick"
  chmod +x "${HOME}/.local/bin/magick"
fi

if [ "${need_qpdf}" -eq 1 ]; then
  echo "Building pinned qpdf ${QPDF_VERSION} into ${HOME}/.local/qpdf..."
  curl -fsSL --retry 3 "https://github.com/qpdf/qpdf/releases/download/v${QPDF_VERSION}/qpdf-${QPDF_VERSION}.tar.gz" -o "${tmpdir}/qpdf.tar.gz"
  echo "${QPDF_SHA256}  ${tmpdir}/qpdf.tar.gz" | sha256sum -c -
  mkdir -p "${tmpdir}/qpdf-src"
  tar -xzf "${tmpdir}/qpdf.tar.gz" -C "${tmpdir}/qpdf-src" --strip-components=1
  cmake -S "${tmpdir}/qpdf-src" -B "${tmpdir}/qpdf-build" \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_DOC=OFF \
    -DBUILD_TESTING=OFF \
    -DCMAKE_INSTALL_PREFIX="${HOME}/.local/qpdf" \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DCMAKE_INSTALL_RPATH="${HOME}/.local/qpdf/lib" \
    -DCMAKE_INSTALL_RPATH_USE_LINK_PATH=ON
  cmake --build "${tmpdir}/qpdf-build" -j"$(nproc 2>/dev/null || echo 2)"
  rm -rf "${HOME}/.local/qpdf"
  cmake --install "${tmpdir}/qpdf-build"
  "${HOME}/.local/qpdf/bin/qpdf" --version | head -n 1 | grep -Fq "qpdf version ${QPDF_VERSION}"
fi

# Strip Ubuntu's non-interactive early-return guard so non-interactive shells load PATH exports.
sed -i '/^case \$- in$/,/^esac$/d' "${HOME}/.bashrc" 2>/dev/null || true

# Replace the project-delimited toolchain block idempotently without duplicating entries.
sed -i '/^# >>> wasmoffice toolchain >>>$/,/^# <<< wasmoffice toolchain <<<$/d' "${HOME}/.bashrc" 2>/dev/null || true
cat <<'EOF' >> "${HOME}/.bashrc"
# >>> wasmoffice toolchain >>>
export MOON_HOME="$HOME/.moon"
export PATH="$HOME/.local/qpdf/bin:$HOME/.local/bin:$HOME/.moon/bin:$HOME/.local/bun/bin:$HOME/.local/node/bin:$PATH"
[ -d "/opt/cargo/bin" ] && export PATH="/opt/cargo/bin:$PATH"
# <<< wasmoffice toolchain <<<
EOF

export PATH="${HOME}/.local/qpdf/bin:${HOME}/.local/bin:${MOON_HOME}/bin:${HOME}/.local/bun/bin:${HOME}/.local/node/bin:${PATH}"
if [ -d "/opt/cargo/bin" ]; then
  export PATH="/opt/cargo/bin:${PATH}"
fi

if [ ! -d "${MOON_HOME}/registry/index" ]; then
  moon update
fi

if [ -f "${REPO_ROOT}/.gitmodules" ] && git -C "${REPO_ROOT}" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  if command -v gh >/dev/null 2>&1; then
    gh auth status >/dev/null 2>&1 || true
  fi
  echo "Syncing and initializing git submodules..."
  git -C "${REPO_ROOT}" submodule sync --recursive
  if ! git -C "${REPO_ROOT}" submodule update --init --recursive; then
    echo "Warning: git submodule update --init --recursive failed (private submodule access may be unavailable); continuing without uninitialized submodules." >&2
  fi
fi

(cd "${REPO_ROOT}" && bun install --frozen-lockfile --ignore-scripts)
(cd "${REPO_ROOT}" && moon run tools/prepare-dependencies.mbtx)
if [ -f "${REPO_ROOT}/internal/test-lab/package.json" ]; then
  (cd "${REPO_ROOT}/internal/test-lab" && bun install --frozen-lockfile --ignore-scripts)
fi
