#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 4 ]]; then
  echo "Usage: $0 <version> <classifier> <native-lib-path> <out-dir>" >&2
  exit 1
fi

VERSION="$1"
CLASSIFIER="$2"
NATIVE_LIB="$3"
OUT_DIR="$4"

test -f "${NATIVE_LIB}"
LIB_NAME="$(basename "${NATIVE_LIB}")"
STAGE="$(mktemp -d)"
trap 'rm -rf "${STAGE}"' EXIT

RES_DIR="${STAGE}/META-INF/wasmoffice-native/${CLASSIFIER}"
mkdir -p "${RES_DIR}" "${OUT_DIR}"
cp "${NATIVE_LIB}" "${RES_DIR}/${LIB_NAME}"
if command -v sha256sum >/dev/null 2>&1; then
  sha256sum "${NATIVE_LIB}" | awk '{print $1}' > "${RES_DIR}/${LIB_NAME}.sha256"
else
  shasum -a 256 "${NATIVE_LIB}" | awk '{print $1}' > "${RES_DIR}/${LIB_NAME}.sha256"
fi
cp "$(dirname "$0")/../../../LICENSE" "${STAGE}/META-INF/LICENSE"

OUT_JAR="${OUT_DIR}/wasmoffice-${VERSION}-${CLASSIFIER}.jar"
JAR_OUT="${OUT_JAR}"
JAR_STAGE="${STAGE}"
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*)
    JAR_OUT="$(cygpath -m "${OUT_JAR}")"
    JAR_STAGE="$(cygpath -m "${STAGE}")"
    ;;
esac
jar --create --file "${JAR_OUT}" -C "${JAR_STAGE}" .
echo "Built classifier JAR: ${OUT_JAR}"
