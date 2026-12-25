#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

NODE_VERSION="26.15.1"
NODE_ARM64_SHA256="47740c479c839dec174bfffccda8207540211c4d33031759fa168472f2fa6420"
NODE_X64_SHA256="382e7f8a496c242fcfa2063d23d7904cb5b0629a6cb059e26548f047511e41ae"
BUN_VERSION="1.5.0"
MOONBIT_ARCHIVE_VERSION="1.0.0-rc3+cb8f75789-nightly"
MOONBIT_ARM64_SHA256="10f4a50b21a6fa7bfabf3580c8d09413797dd6a5b47c657e2ca933d8679f476"
MOONBIT_X64_SHA256="6f3acaea7242fc1fd508705ffed9fa1a47b8e6026319e272da90ddce1f759ee5"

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

# Append idempotent project-delimited exports without modifying existing ~/.bashrc content.
if ! grep -qxF '# >>> wasmoffice toolchain >>>' "${HOME}/.bashrc"; then
  missing_moon=0
  missing_path=0
  grep -qxF 'export MOON_HOME="$HOME/.moon"' "${HOME}/.bashrc" || missing_moon=1
  grep -qxF 'export PATH="$HOME/.moon/bin:$HOME/.local/bun/bin:$HOME/.local/node/bin:$PATH"' "${HOME}/.bashrc" || missing_path=1
  if [ "${missing_moon}" -eq 1 ] || [ "${missing_path}" -eq 1 ]; then
    {
      echo '# >>> wasmoffice toolchain >>>'
      [ "${missing_moon}" -eq 1 ] && echo 'export MOON_HOME="$HOME/.moon"'
      [ "${missing_path}" -eq 1 ] && echo 'export PATH="$HOME/.moon/bin:$HOME/.local/bun/bin:$HOME/.local/node/bin:$PATH"'
      echo '# <<< wasmoffice toolchain <<<'
    } >> "${HOME}/.bashrc"
  fi
fi

export PATH="${MOON_HOME}/bin:${HOME}/.local/bun/bin:${HOME}/.local/node/bin:${PATH}"

if [ ! -d "${MOON_HOME}/registry/index" ]; then
  moon update
fi

(cd "${REPO_ROOT}" && bun install --frozen-lockfile --ignore-scripts)
(cd "${REPO_ROOT}" && moon run tools/prepare-dependencies.mbtx)
