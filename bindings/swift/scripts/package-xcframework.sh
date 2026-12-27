#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 3 ]]; then
  echo "Usage: $0 <version> <static-lib-path> <out-dir>" >&2
  exit 1
fi

VERSION="$1"
STATIC_LIB="$2"
mkdir -p "$3"
OUT_DIR="$(cd "$3" && pwd)"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
HEADERS_SRC="${REPO_ROOT}/modules/ffi-native/include/wasmoffice.h"

test -f "${STATIC_LIB}"
test -f "${HEADERS_SRC}"

STAGE="$(mktemp -d)"
trap 'rm -rf "${STAGE}"' EXIT

HEADERS_DIR="${STAGE}/headers"
mkdir -p "${HEADERS_DIR}"
cp "${HEADERS_SRC}" "${HEADERS_DIR}/wasmoffice.h"
cat > "${HEADERS_DIR}/module.modulemap" <<'EOF'
module CWasmOffice [system] {
  header "wasmoffice.h"
  export *
}
EOF

XC_PATH="${STAGE}/CWasmOffice.xcframework"
xcodebuild -create-xcframework \
  -library "${STATIC_LIB}" \
  -headers "${HEADERS_DIR}" \
  -output "${XC_PATH}"

ZIP_PATH="${OUT_DIR}/WasmOffice.xcframework.zip"
rm -f "${ZIP_PATH}"
(cd "${STAGE}" && ditto -c -k --sequesterRsrc --keepParent "CWasmOffice.xcframework" "${ZIP_PATH}")

if command -v swift >/dev/null 2>&1; then
  CHECKSUM="$(swift package compute-checksum "${ZIP_PATH}")"
else
  CHECKSUM="$(shasum -a 256 "${ZIP_PATH}" | awk '{print $1}')"
fi
echo "${CHECKSUM}  WasmOffice.xcframework.zip" > "${OUT_DIR}/WasmOffice.xcframework.zip.sha256"

cat > "${OUT_DIR}/Package.swift" <<EOF
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "WasmOffice",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .library(
            name: "WasmOffice",
            targets: ["WasmOffice"]
        ),
    ],
    targets: [
        .binaryTarget(
            name: "CWasmOffice",
            url: "https://github.com/elliothux/wasmoffice/releases/download/v${VERSION}/WasmOffice.xcframework.zip",
            checksum: "${CHECKSUM}"
        ),
        .target(
            name: "WasmOffice",
            dependencies: ["CWasmOffice"],
            linkerSettings: [
                .linkedLibrary("m"),
            ]
        ),
    ]
)
EOF

echo "Packaged ${ZIP_PATH} (sha256=${CHECKSUM})"
