#!/usr/bin/env bash
set -euo pipefail

IMAGE="${WASMOFFICE_CI_IMAGE:-wasmoffice-ci:local}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODE="${1:-full}"

if [[ "${MODE}" == "build-image" || "${BUILD_IMAGE:-0}" == "1" ]]; then
  docker build -f "${REPO_ROOT}/docker/ci.Dockerfile" -t "${IMAGE}" "${REPO_ROOT}"
  if [[ "${MODE}" == "build-image" ]]; then
    exit 0
  fi
fi

docker run --rm \
  --shm-size=2g \
  -e CI=1 \
  -e WASMOFFICE_PDFTOTEXT=pdftotext \
  -e MODE="${MODE}" \
  -v "${REPO_ROOT}:/src:ro" \
  -v wasmoffice-ci-bun-cache:/root/.bun/install/cache \
  -v wasmoffice-ci-moon-registry:/opt/moon/registry \
  -v wasmoffice-ci-moon-cache:/opt/moon/cache \
  "${IMAGE}" \
  bash -euo pipefail -c '
    mkdir -p /workspace
    echo "=== Copying workspace into isolated container filesystem ==="
    tar -C /src \
      --exclude=.git \
      --exclude=.temp \
      --exclude=node_modules \
      --exclude=references \
      --exclude=internal/.git \
      --exclude=internal/test-lab/.temp \
      --exclude=internal/test-lab/node_modules \
      --exclude=_build \
      --exclude="packages/*/dist" \
      --exclude="examples/*/dist" \
      -cf - . | tar -C /workspace -xf -
    cd /workspace

    echo "=== Toolchain versions ==="
    moon version --all
    bun --version
    node --version
    libreoffice --version
    pdftoppm -v 2>&1
    qpdf --version
    magick --version | head -n 1

    if [[ ! -d "${MOON_HOME}/registry/index" ]]; then
      echo "=== Updating MoonBit registry ==="
      moon update
    fi

    echo "=== Install dependencies ==="
    bun install --frozen-lockfile --ignore-scripts
    (cd internal/test-lab && bun install --frozen-lockfile --ignore-scripts)

    echo "=== Root build, check, pack:sdk, examples ==="
    bun run build
    bun run check
    bun run pack:sdk
    (cd examples/node-sdk && bun x tsc --noEmit)
    (cd examples/react-sdk && bun x tsc --noEmit)

    echo "=== MoonBit native/wasm-gc/tools tests ==="
    moon check --target native --deny-warn
    moon test --target native --deny-warn -p wasmoffice/ffi-native
    moon test --target wasm-gc --deny-warn -p wasmoffice/protocol/common -p wasmoffice/sdk/docx -p wasmoffice/sdk/xlsx -p wasmoffice/sdk/pptx -p wasmoffice/sdk/pdf
    (cd tools/gen-sdk && moon check --target native --deny-warn)
    (cd tools/pack-sdk && moon test --target native --deny-warn)

    echo "=== internal/test-lab checks, unit, node-engine, p16-core, integration ==="
    moon run tools/prepare-dependencies.mbtx
    cd /workspace/internal/test-lab
    bun run format:check
    bun run typecheck
    bun run lint
    bun run check:lines
    bun run test:node-engine
    bun run test:p16-core
    bun test tests/integration/node-sdk.test.ts tests/integration/node-sdk-regressions.test.ts tests/integration/p24-local-delivery.test.ts
    bun run test:unit

    echo "=== Prepare browser probe artifacts & P4 Node baselines ==="
    mkdir -p /workspace/internal/test-lab/.temp/ci-prep/artifacts /workspace/internal/test-lab/.temp/ci-prep/library
    (cd /workspace && bun -e "
      import { mkdirSync, readFileSync, writeFileSync } from \"node:fs\";
      import { resolve } from \"node:path\";
      const p24 = resolve(\".temp/p24\");
      const manifest = JSON.parse(readFileSync(resolve(p24, \"tarballs-manifest.json\"), \"utf8\"));
      const dependencies = { react: \"19.3.1\", \"react-dom\": \"19.3.1\" };
      const overrides = {};
      for (const entry of manifest.tarballs) {
        const spec = \"file:\" + resolve(p24, entry.tarball);
        dependencies[entry.package] = spec;
        overrides[entry.package] = spec;
      }
      const libraryDir = resolve(\"internal/test-lab/.temp/ci-prep/library\");
      mkdirSync(libraryDir, { recursive: true });
      writeFileSync(
        resolve(libraryDir, \"package.json\"),
        JSON.stringify({ private: true, type: \"module\", dependencies, overrides }, null, 2) + \"\\n\",
      );
    ")
    (cd /workspace/internal/test-lab/.temp/ci-prep/library && bun install --ignore-scripts)
    bun build tests/support/docx-operations.ts --target=browser --outfile=.temp/ci-prep/artifacts/shared-docx.js
    bun build tests/support/editing-operations.ts --target=browser --outfile=.temp/ci-prep/artifacts/editing-operations.js
    bun build tests/support/real-protection-operations.ts --target=browser --outfile=.temp/ci-prep/artifacts/real-protection-operations.js
    bun build tests/performance/measure.ts --target=browser --outfile=.temp/ci-prep/artifacts/performance.js
    bun build tests/library/editing.ts --target=node --external "@wasmoffice/*" --outfile=.temp/ci-prep/library/editing.mjs
    bun build tests/library/control-wrap-selections.ts --target=node --external "@wasmoffice/*" --outfile=.temp/ci-prep/library/control-wrap-selections.mjs
    bun build tests/library/contract.ts --target=node --external "@wasmoffice/*" --outfile=.temp/ci-prep/library/contract.mjs
    bun build tests/performance/node.ts --target=node --external "@wasmoffice/*" --outfile=.temp/ci-prep/library/performance.mjs
    (cd tests/probes/pdf && moon build --target wasm-gc --release --deny-warn)
    bun -e "import { makePlan } from \"./tools/run-report\"; import { writeJson } from \"./tools/run-model\"; writeJson(\".temp/ci-prep/plan.json\", makePlan());"
    WASMOFFICE_SNAPSHOT_LAB=/workspace/internal/test-lab WASMOFFICE_RUN_DIR=/workspace/internal/test-lab/.temp/ci-prep \
      node .temp/ci-prep/library/contract.mjs
    WASMOFFICE_SNAPSHOT_LAB=/workspace/internal/test-lab WASMOFFICE_RUN_DIR=/workspace/internal/test-lab/.temp/ci-prep \
      bun test tests/integration/editing.test.ts tests/integration/performance.test.ts

    echo "=== Ubuntu visual-diff & chaos-edit ==="
    bun run test:visual-diff -- --suite smoke
    bun run test:chaos-edit -- --seed 731731

    if [[ "${MODE}" == "full" ]]; then
      echo "=== Verify full Playwright discovery parity ==="
      bun -e "
        import { execFileSync } from \"node:child_process\";
        import { makePlan } from \"./tools/run-report\";
        import { requireExactSet } from \"./tools/qualification\";
        const out = execFileSync(\"bun\", [\"x\", \"playwright\", \"test\", \"--list\", \"--reporter=list\"], { encoding: \"utf8\" });
        const pat = /^\s*\[chromium\]\s*›\s*[^:]+:\d+:\d+\s*›\s*(.+)$/;
        const discovered = out.split(\"\\n\").flatMap((line) => {
          const m = pat.exec(line);
          return m ? [m[1].split(\" › \").at(-1)] : [];
        });
        const planned = makePlan().executions.filter((e) => e.surface === \"browser\").map((e) => e.title);
        requireExactSet(discovered, planned);
        console.log(\"Playwright discovery matches plan: \" + discovered.length + \"/\" + planned.length);
      "
      echo "=== Sharded Playwright P4 parity + SDK + unfiltered shard 1/12 ==="
      mkdir -p .temp/shard-1/artifacts .temp/shard-2/artifacts .temp/shard-p4/artifacts .temp/shard-1of12/artifacts
      cp -r .temp/ci-prep/artifacts/* .temp/shard-1/artifacts/
      cp -r .temp/ci-prep/artifacts/* .temp/shard-2/artifacts/
      cp -r .temp/ci-prep/artifacts/* .temp/shard-p4/artifacts/
      cp -r .temp/ci-prep/artifacts/* .temp/shard-1of12/artifacts/
      cp .temp/ci-prep/*-node.json .temp/shard-1/
      cp .temp/ci-prep/*-node.json .temp/shard-2/
      cp .temp/ci-prep/*-node.json .temp/shard-p4/
      cp .temp/ci-prep/*-node.json .temp/shard-1of12/
      WASMOFFICE_PW_SHARD_MODE=1 WASMOFFICE_PW_WORKERS=4 WASMOFFICE_P24_DIR=/workspace/.temp/p24 WASMOFFICE_RUN_DIR=/workspace/internal/test-lab/.temp/shard-p4 \
        xvfb-run --auto-servernum --server-args="-screen 0 1920x1080x24" \
        bun x playwright test tests/browser/editing.spec.ts tests/browser/performance.spec.ts
      WASMOFFICE_PW_SHARD_MODE=1 WASMOFFICE_PW_WORKERS=2 WASMOFFICE_P24_DIR=/workspace/.temp/p24 WASMOFFICE_RUN_DIR=/workspace/internal/test-lab/.temp/shard-1of12 \
        xvfb-run --auto-servernum --server-args="-screen 0 1920x1080x24" \
        bun x playwright test --shard=1/12
      WASMOFFICE_PW_SHARD_MODE=1 WASMOFFICE_PW_WORKERS=4 WASMOFFICE_P24_DIR=/workspace/.temp/p24 WASMOFFICE_RUN_DIR=/workspace/internal/test-lab/.temp/shard-1 \
        xvfb-run --auto-servernum --server-args="-screen 0 1920x1080x24" \
        bun x playwright test tests/browser/p23-regressions.spec.ts tests/browser/p23-sdk-lifecycle.spec.ts tests/browser/p24-cross-end-delivery.spec.ts tests/browser/react-sdk.spec.ts tests/browser/sdk-deployment.spec.ts tests/browser/sdk-ranged-files.spec.ts --shard=1/2
      WASMOFFICE_PW_SHARD_MODE=1 WASMOFFICE_PW_WORKERS=4 WASMOFFICE_P24_DIR=/workspace/.temp/p24 WASMOFFICE_RUN_DIR=/workspace/internal/test-lab/.temp/shard-2 \
        xvfb-run --auto-servernum --server-args="-screen 0 1920x1080x24" \
        bun x playwright test tests/browser/p23-regressions.spec.ts tests/browser/p23-sdk-lifecycle.spec.ts tests/browser/p24-cross-end-delivery.spec.ts tests/browser/react-sdk.spec.ts tests/browser/sdk-deployment.spec.ts tests/browser/sdk-ranged-files.spec.ts --shard=2/2
    elif [[ "${MODE}" == "browser-all" ]]; then
      echo "=== Full Playwright sharded run (4 shards x 4 workers) ==="
      for s in 1 2 3 4; do
        mkdir -p ".temp/shard-${s}/artifacts"
        cp -r .temp/ci-prep/artifacts/* ".temp/shard-${s}/artifacts/"
        WASMOFFICE_PW_SHARD_MODE=1 WASMOFFICE_PW_WORKERS=4 WASMOFFICE_P24_DIR=/workspace/.temp/p24 WASMOFFICE_RUN_DIR="/workspace/internal/test-lab/.temp/shard-${s}" \
          bun x playwright test --shard="${s}/4"
      done
      bun tools/merge-shards.ts .temp/merged-browser .temp/shard-1 .temp/shard-2 .temp/shard-3 .temp/shard-4
    fi
  '
