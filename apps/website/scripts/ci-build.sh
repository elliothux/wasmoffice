#!/usr/bin/env bash
set -euo pipefail

# Cloudflare Workers Builds script (root_directory: apps/website).
# Builds the pinned MoonBit + WasmGC SDK packages, stages verified assets and
# English samples, and builds the Astro + Starlight site + Worker bundle.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"

BUN_VERSION="1.5.0"
MOONBIT_ARCHIVE_VERSION="1.0.0-rc3+cb8f75789-nightly"
MOONBIT_X64_SHA256="6f3acaea7242fc1fd508705ffed9fa1a47b8e6026319e272da90ddce1f759ee5"
MOONBIT_ARM64_SHA256="10f4a50b21a6fa7bfabf3580c8d09413797dd6a5b47c657e2ca2933d8679f476"

export MOON_HOME="${MOON_HOME:-${HOME}/.moon}"
export PATH="${MOON_HOME}/bin:${HOME}/.bun/bin:${PATH}"

detect_arch() {
  case "$(uname -m)" in
    x86_64|amd64) echo "x64" ;;
    aarch64|arm64) echo "arm64" ;;
    *) echo "Unsupported CPU architecture: $(uname -m)" >&2; exit 1 ;;
  esac
}

ARCH="$(detect_arch)"

ensure_bun() {
  if command -v bun >/dev/null 2>&1 && [[ "$(bun --version)" == "${BUN_VERSION}" ]]; then
    echo "Using pinned Bun ${BUN_VERSION}"
    return
  fi
  echo "Installing pinned Bun ${BUN_VERSION} ..."
  curl -fsSL https://bun.sh/install | bash -s "bun-v${BUN_VERSION}"
  export PATH="${HOME}/.bun/bin:${PATH}"
  bun --version
}

ensure_moonbit() {
  if command -v moon >/dev/null 2>&1; then
    echo "Using existing MoonBit: $(moon version)"
    return
  fi

  local mb_arch sha encoded tmp_dir
  if [[ "${ARCH}" == "arm64" ]]; then
    mb_arch="aarch64"
    sha="${MOONBIT_ARM64_SHA256}"
  else
    mb_arch="x86_64"
    sha="${MOONBIT_X64_SHA256}"
  fi

  encoded="$(printf '%s' "${MOONBIT_ARCHIVE_VERSION}" | sed 's/+/%2B/g')"
  tmp_dir="$(mktemp -d)"
  trap 'rm -rf "${tmp_dir}"' RETURN

  echo "Installing pinned MoonBit ${MOONBIT_ARCHIVE_VERSION} (${mb_arch}) ..."
  curl -fsSL "https://cli.moonbitlang.com/binaries/${encoded}/moonbit-linux-${mb_arch}.tar.gz" -o "${tmp_dir}/moonbit.tar.gz"
  echo "${sha}  ${tmp_dir}/moonbit.tar.gz" | sha256sum -c -
  mkdir -p "${MOON_HOME}"
  tar -xzf "${tmp_dir}/moonbit.tar.gz" -C "${MOON_HOME}"
  ln -sfn moon "${MOON_HOME}/bin/moonx"
  chmod +x "${MOON_HOME}/bin/"*
  if [[ -f "${MOON_HOME}/bin/internal/tcc" ]]; then
    chmod +x "${MOON_HOME}/bin/internal/tcc"
  fi

  curl -fsSL "https://cli.moonbitlang.com/cores/core-${encoded}.tar.gz" -o "${tmp_dir}/core.tar.gz"
  mkdir -p "${MOON_HOME}/lib"
  tar -xzf "${tmp_dir}/core.tar.gz" -C "${MOON_HOME}/lib"
  if [[ -d "${MOON_HOME}/lib/core" ]]; then
    moon -C "${MOON_HOME}/lib/core" bundle --warn-list -a --all
    moon -C "${MOON_HOME}/lib/core" bundle --warn-list -a --target wasm-gc --quiet
  fi
  moon version --all
}

ensure_bun
ensure_moonbit

cd "${REPO_ROOT}"

if [[ ! -d "${MOON_HOME}/registry/index" ]]; then
  echo "Fetching MoonBit registry index ..."
  moon update
fi

echo "Installing workspace dependencies ..."
bun install --frozen-lockfile --ignore-scripts

echo "Building SDK packages and WasmGC engines ..."
bun run build

echo "Staging verified WasmGC assets and English sample files ..."
bun run website:prepare

echo "Building website and Cloudflare Worker bundle ..."
bun run website:build
