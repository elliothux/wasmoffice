#!/usr/bin/env bash
set -euo pipefail

# Pinned GHCR digest shared with .github/workflows/ci.yml (override with WASMOFFICE_CI_IMAGE).
DEFAULT_CI_IMAGE="ghcr.io/elliothux/wasmoffice-ci@sha256:eac372c037d9b105c3784edf23d5e6237b0074cdf9a3f889d9495a8c61e1872c" # CI_IMAGE_DIGEST
IMAGE="${WASMOFFICE_CI_IMAGE:-${DEFAULT_CI_IMAGE}}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODE="${1:-full}"

case "${MODE}" in
  build-image|fast|full|browser-all) ;;
  *)
    echo "Usage: $0 [build-image|fast|full|browser-all]" >&2
    exit 2
    ;;
esac

if [[ "${MODE}" == "build-image" || "${BUILD_IMAGE:-0}" == "1" ]]; then
  BUILD_TAG="${IMAGE}"
  if [[ "${BUILD_TAG}" == *@sha256:* ]]; then
    BUILD_TAG="wasmoffice-ci:local"
  fi
  docker build -f "${REPO_ROOT}/docker/ci.Dockerfile" -t "${BUILD_TAG}" "${REPO_ROOT}"
  if [[ "${MODE}" == "build-image" ]]; then
    exit 0
  fi
  IMAGE="${BUILD_TAG}"
fi

PR_HEAD_SHA="$(git -C "${REPO_ROOT}" rev-parse HEAD)"

docker run --rm \
  --shm-size=2g \
  -e CI=1 \
  -e WASMOFFICE_PDFTOTEXT=pdftotext \
  -e MODE="${MODE}" \
  -e WASMOFFICE_PR_HEAD_SHA="${PR_HEAD_SHA}" \
  -e WASMOFFICE_PW_WORKERS="${WASMOFFICE_PW_WORKERS:-4}" \
  -v "${REPO_ROOT}:/src:ro" \
  -v wasmoffice-ci-bun-cache:/root/.bun/install/cache \
  -v wasmoffice-ci-moon-registry:/opt/moon/registry \
  -v wasmoffice-ci-moon-cache:/opt/moon/cache \
  -v wasmoffice-ci-cargo-registry:/opt/cargo/registry \
  -v wasmoffice-ci-cargo-git:/opt/cargo/git \
  "${IMAGE}" \
  bash -euo pipefail -c '
    write_pw_receipt() {
      local report_json="$1"
      local consumer="$2"
      local profile="$3"
      local out_path="$4"
      shift 4
      local manifest_args=()
      for m in "$@"; do
        manifest_args+=(--manifest "${m}")
      done
      local counts
      counts="$(bun -e "
        import { readFileSync } from \"node:fs\";
        const r = JSON.parse(readFileSync(process.argv[1], \"utf8\"));
        let selected = 0, passed = 0, failed = 0, skipped = 0, firstAttemptFailures = 0;
        const walk = (suite) => {
          for (const spec of suite.specs ?? []) {
            for (const test of spec.tests ?? []) {
              selected += 1;
              const results = test.results ?? [];
              const last = results[results.length - 1];
              if (results[0] && results[0].status !== \"passed\") firstAttemptFailures += 1;
              if (!last || last.status === \"skipped\") skipped += 1;
              else if (last.status === \"passed\") passed += 1;
              else failed += 1;
            }
          }
          for (const child of suite.suites ?? []) walk(child);
        };
        walk(r);
        if (selected === 0) throw new Error(\"Zero Playwright tests selected for \" + process.argv[1]);
        console.log([selected, passed, failed, skipped, firstAttemptFailures].join(\" \"));
      " "${report_json}")"
      read -r selected passed failed skipped first_fail <<< "${counts}"
      local status="passed"
      if [[ "${failed}" -gt 0 || "${skipped}" -gt 0 || "${passed}" -ne "${selected}" ]]; then
        status="failed"
      fi
      (cd /workspace/internal/test-lab && bun tools/freeze-plan.ts verify-inputs \
        --plan "${WASMOFFICE_PLAN_PATH}" \
        --expected-plan-hash "${WASMOFFICE_PLAN_HASH}" \
        "${manifest_args[@]}" \
        --artifact-root /workspace \
        --receipt "${out_path}" \
        --consumer "${consumer}" \
        --runtime-profile "${profile}" \
        --status "${status}" \
        --selected "${selected}" \
        --executed "${selected}" \
        --passed "${passed}" \
        --failed "${failed}" \
        --skipped "${skipped}" \
        --duplicates 0 \
        --first-attempt-failures "${first_fail}" \
        --retry-masked 0)
      if [[ "${status}" != "passed" ]]; then
        echo "ERROR: ${consumer} failed (selected=${selected} passed=${passed} failed=${failed} skipped=${skipped})" >&2
        exit 1
      fi
    }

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
    if [[ -n "${WASMOFFICE_NODE24_BIN:-}" && -x "${WASMOFFICE_NODE24_BIN}" ]]; then
      "${WASMOFFICE_NODE24_BIN}" --version
    fi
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

    echo "=== Freeze base execution plan from /src (Decision 1 & 2) ==="
    mkdir -p /workspace/.temp/plan /workspace/.temp/manifests /workspace/.temp/receipts /workspace/.temp/qualification
    if [[ "${MODE}" == "fast" ]]; then
      PLAN_MODE="fast"
      EXPECTED_PRODUCERS="build-sdk-wasm,build-website,native-linux-x64,layer2-headless-visual"
      EXPECTED_CONSUMERS="layer1-node-integration,web-consumers,layer2-headless-visual,layer3-parity-linux-chromium,layer3-parity-linux-firefox,layer4-chromium-smoke"
    elif [[ "${MODE}" == "browser-all" ]]; then
      PLAN_MODE="full"
      EXPECTED_PRODUCERS="build-sdk-wasm,build-website,native-linux-x64,layer2-headless-visual"
      EXPECTED_CONSUMERS="layer2-headless-visual,layer3-parity-linux-chromium,layer3-parity-linux-firefox,layer4-cross-engine-linux-firefox,layer4-chromium-merged,layer4-chromium-only"
    else
      PLAN_MODE="full"
      EXPECTED_PRODUCERS="build-sdk-wasm,build-website,native-linux-x64,layer2-headless-visual"
      EXPECTED_CONSUMERS="layer1-node-integration,web-consumers,layer2-headless-visual,layer3-parity-linux-chromium,layer3-parity-linux-firefox,layer4-cross-engine-linux-firefox,layer4-chromium-merged,layer4-chromium-only"
    fi

    (cd internal/test-lab && bun tools/freeze-plan.ts freeze \
      --mode "${PLAN_MODE}" \
      --repo /src \
      --pr-head-sha "${WASMOFFICE_PR_HEAD_SHA}" \
      --out /workspace/.temp/plan/plan.json \
      --profiles chromium,firefox \
      --no-discover-browser \
      --expected-producers "${EXPECTED_PRODUCERS}" \
      --expected-consumers "${EXPECTED_CONSUMERS}")
    export WASMOFFICE_PLAN_PATH=/workspace/.temp/plan/plan.json
    export WASMOFFICE_PLAN_HASH="$(tr -d "[:space:]" < /workspace/.temp/plan/plan.json.sha256)"

    echo "=== Root build, freeze-browser-plan, check, pack:sdk (20 packages), examples, and website ==="
    bun run build
    WASMOFFICE_PW_EXCLUDE_LAYER3=1 bun internal/test-lab/tools/freeze-plan.ts freeze-browser-plan \
      --plan "${WASMOFFICE_PLAN_PATH}" \
      --out /workspace/.temp/plan/browser-plan.json \
      --profiles chromium,chromium-only,firefox
    BROWSER_PLAN_PATH=/workspace/.temp/plan/browser-plan.json
    BROWSER_PLAN_HASH="$(tr -d "[:space:]" < /workspace/.temp/plan/browser-plan.json.sha256)"
    bun run check
    bun run pack:sdk
    (cd examples/node-sdk && bun x tsc --noEmit)
    (cd examples/react-sdk && bun x tsc --noEmit)
    (cd examples/client-adapters/web-element && bun run typecheck && bun run build)
    test -f examples/client-adapters/web-element/dist/vanilla-demo.js
    bun test apps/website/tests/worker.test.ts
    bun run apps/website/scripts/check-docs.ts
    bun run website:prepare
    bun run website:build
    test -f apps/website/.cloudflare/output/v1/workers/default/bundle/index.js

    echo "=== Build internal/test-lab prep bundles and PDF probe ==="
    mkdir -p /workspace/internal/test-lab/.temp/ci-prep/artifacts /workspace/internal/test-lab/.temp/ci-prep/library
    bun -e "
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
    "
    (cd /workspace/internal/test-lab/.temp/ci-prep/library && bun install --ignore-scripts)
    (cd internal/test-lab && \
      bun build tests/support/docx-operations.ts --target=browser --outfile=.temp/ci-prep/artifacts/shared-docx.js && \
      bun build tests/support/editing-operations.ts --target=browser --outfile=.temp/ci-prep/artifacts/editing-operations.js && \
      bun build tests/support/real-protection-operations.ts --target=browser --outfile=.temp/ci-prep/artifacts/real-protection-operations.js && \
      bun build tests/performance/measure.ts --target=browser --outfile=.temp/ci-prep/artifacts/performance.js && \
      bun build tests/library/editing.ts --target=node --external "@wasmoffice/*" --outfile=.temp/ci-prep/library/editing.mjs && \
      bun build tests/library/control-wrap-selections.ts --target=node --external "@wasmoffice/*" --outfile=.temp/ci-prep/library/control-wrap-selections.mjs && \
      bun build tests/library/contract.ts --target=node --external "@wasmoffice/*" --outfile=.temp/ci-prep/library/contract.mjs && \
      bun build tests/performance/node.ts --target=node --external "@wasmoffice/*" --outfile=.temp/ci-prep/library/performance.mjs)
    (cd internal/test-lab/tests/probes/pdf && moon build --target wasm-gc --release --deny-warn)
    (cd internal/test-lab && \
      bun -e "import { makePlan } from \"./tools/run-report\"; import { writeJson } from \"./tools/run-model\"; writeJson(\".temp/ci-prep/plan.json\", makePlan());" && \
      WASMOFFICE_SNAPSHOT_LAB=/workspace/internal/test-lab \
      WASMOFFICE_RUN_DIR=/workspace/internal/test-lab/.temp/ci-prep \
      node .temp/ci-prep/library/contract.mjs && \
      WASMOFFICE_SNAPSHOT_LAB=/workspace/internal/test-lab \
      WASMOFFICE_RUN_DIR=/workspace/internal/test-lab/.temp/ci-prep \
      bun test tests/integration/editing.test.ts tests/integration/control-wrap-selections.test.ts tests/integration/performance.test.ts)

    echo "=== Record producer manifests (build-sdk-wasm, build-website) ==="
    mkdir -p /workspace/.temp/manifests
    find \
      packages/*/dist \
      examples/web-sdk/dist \
      examples/client-adapters/web-element/dist \
      _build/wasm-gc/release/build/wasmoffice/ffi-wasm/probe/probe.wasm \
      internal/test-lab/tests/probes/pdf/_build/wasm-gc/release/build/pdf_probe.wasm \
      .temp/p24/tarballs \
      .temp/p24/tarballs-manifest.json \
      internal/test-lab/.temp/ci-prep/artifacts \
      internal/test-lab/.temp/ci-prep/*-node.json \
      -type f | LC_ALL=C sort > /workspace/.temp/manifests/sdk-files.list
    (cd internal/test-lab && bun tools/freeze-plan.ts record-producer \
      --plan "${WASMOFFICE_PLAN_PATH}" \
      --expected-plan-hash "${WASMOFFICE_PLAN_HASH}" \
      --producer build-sdk-wasm \
      --out /workspace/.temp/manifests/sdk-artifacts.json \
      --base-dir /workspace \
      --files-from /workspace/.temp/manifests/sdk-files.list)

    find apps/website/.cloudflare/output/v1/workers/default/bundle -type f | LC_ALL=C sort > /workspace/.temp/manifests/website-files.list
    (cd internal/test-lab && bun tools/freeze-plan.ts record-producer \
      --plan "${WASMOFFICE_PLAN_PATH}" \
      --expected-plan-hash "${WASMOFFICE_PLAN_HASH}" \
      --producer build-website \
      --out /workspace/.temp/manifests/website-artifacts.json \
      --base-dir /workspace \
      --files-from /workspace/.temp/manifests/website-files.list)

    echo "=== Build native linux-x64 library and CLI ==="
    moon run tools/build-native.mbtx
    cargo build --release --locked --manifest-path native/Cargo.toml
    test -x native/target/release/wasmoffice
    NATIVE_FILES="modules/ffi-native/_build/native/release/libwasmoffice_native.a,modules/ffi-native/_build/native/release/libwasmoffice_native.so,modules/ffi-native/_build/native/release/wasmoffice_native.pc,native/target/release/wasmoffice"
    (cd internal/test-lab && bun tools/freeze-plan.ts record-producer \
      --plan "${WASMOFFICE_PLAN_PATH}" \
      --expected-plan-hash "${WASMOFFICE_PLAN_HASH}" \
      --producer native-linux-x64 \
      --out /workspace/.temp/manifests/native-linux-x64-artifacts.json \
      --base-dir /workspace \
      --files "${NATIVE_FILES}")

    if [[ "${MODE}" == "fast" || "${MODE}" == "full" ]]; then
      echo "=== Layer 1: discover, MoonBit public 32 dirs, unit, node-engine, p16-core, integration, dual-Node ==="
      (cd internal/test-lab && bun tools/discover-and-classify.ts --verify)
      mapfile -t WASM_PKGS < <(jq -r ".publicMoon[] | select(.target == \"wasm-gc\") | \"-p\", .package" internal/test-lab/cases/test-inventory.json)
      mapfile -t NATIVE_PKGS < <(jq -r ".publicMoon[] | select(.target == \"native\" or (.extraTargets | index(\"native\"))) | \"-p\", .package" internal/test-lab/cases/test-inventory.json)
      moon run tools/prepare-dependencies.mbtx
      moon test --target wasm-gc --deny-warn "${WASM_PKGS[@]}"
      moon test --target native --deny-warn "${NATIVE_PKGS[@]}"
      (cd internal/test-lab && bun run test:unit)
      (cd internal/test-lab && bun run test:node-engine)
      (cd internal/test-lab && bun run test:p16-core)
      (cd internal/test-lab && \
        WASMOFFICE_SNAPSHOT_LAB=/workspace/internal/test-lab \
        WASMOFFICE_RUN_DIR=/workspace/internal/test-lab/.temp/ci-prep \
        bun tools/discover-and-classify.ts --execute --bucket integration-node-wasm)
      (cd internal/test-lab && bun test tests/integration/p52-collaboration-service.test.ts)
      (cd internal/test-lab && bun tools/run-layer.ts layer1 --mode "${PLAN_MODE}" --node-smoke-only)
      if [[ "${MODE}" == "full" ]]; then
        (cd internal/test-lab && PATH="/opt/node24/bin:${PATH}" bun run test:node-engine)
      fi
      (cd internal/test-lab && bun tools/freeze-plan.ts verify-inputs \
        --plan "${WASMOFFICE_PLAN_PATH}" \
        --expected-plan-hash "${WASMOFFICE_PLAN_HASH}" \
        --manifest /workspace/.temp/manifests/sdk-artifacts.json \
        --artifact-root /workspace \
        --receipt /workspace/.temp/receipts/layer1-node-integration.json \
        --consumer layer1-node-integration \
        --runtime-profile "node-$(node -p "process.versions.node")" \
        --status passed \
        --selected 1 --executed 1 --passed 1 --failed 0 --skipped 0 \
        --duplicates 0 --first-attempt-failures 0 --retry-masked 0)

      echo "=== Web consumers (website + examples + p54 vue/svelte/solid/web-element) ==="
      (cd internal/test-lab && \
        WASMOFFICE_BROWSER_ENGINES=chromium,firefox \
        xvfb-run --auto-servernum --server-args="-screen 0 1920x1080x24" \
        bun test tests/integration/p54-web-element-frameworks.test.ts)
      (cd internal/test-lab && bun tools/freeze-plan.ts verify-inputs \
        --plan "${WASMOFFICE_PLAN_PATH}" \
        --expected-plan-hash "${WASMOFFICE_PLAN_HASH}" \
        --manifest /workspace/.temp/manifests/sdk-artifacts.json \
        --manifest /workspace/.temp/manifests/website-artifacts.json \
        --artifact-root /workspace \
        --receipt /workspace/.temp/receipts/web-consumers.json \
        --consumer web-consumers \
        --runtime-profile "chromium+firefox" \
        --status passed \
        --selected 1 --executed 1 --passed 1 --failed 0 --skipped 0 \
        --duplicates 0 --first-attempt-failures 0 --retry-masked 0)
    fi

    echo "=== Layer 2: headless visual (P38 tiny-skia, visual-diff, chaos-edit) ==="
    (cd internal/test-lab && bun tools/run-layer.ts layer2 --mode "${PLAN_MODE}")
    test -f .temp/p38/parity/manifest.json
    mkdir -p /workspace/.temp/manifests
    find .temp/p38/parity -type f | LC_ALL=C sort > /workspace/.temp/manifests/l2-files.list
    (cd internal/test-lab && bun tools/freeze-plan.ts record-producer \
      --plan "${WASMOFFICE_PLAN_PATH}" \
      --expected-plan-hash "${WASMOFFICE_PLAN_HASH}" \
      --producer layer2-headless-visual \
      --upstream /workspace/.temp/manifests/sdk-artifacts.json \
      --upstream /workspace/.temp/manifests/native-linux-x64-artifacts.json \
      --out /workspace/.temp/manifests/l2-baseline-artifacts.json \
      --base-dir /workspace \
      --files-from /workspace/.temp/manifests/l2-files.list)
    (cd internal/test-lab && bun tools/freeze-plan.ts verify-inputs \
      --plan "${WASMOFFICE_PLAN_PATH}" \
      --expected-plan-hash "${WASMOFFICE_PLAN_HASH}" \
      --manifest /workspace/.temp/manifests/sdk-artifacts.json \
      --manifest /workspace/.temp/manifests/native-linux-x64-artifacts.json \
      --artifact-root /workspace \
      --receipt /workspace/.temp/receipts/layer2-headless-visual.json \
      --consumer layer2-headless-visual \
      --runtime-profile "headless-linux-x64" \
      --status passed \
      --selected 1 --executed 1 --passed 1 --failed 0 --skipped 0 \
      --duplicates 0 --first-attempt-failures 0 --retry-masked 0)

    echo "=== Layer 3: ODC2 & real-file parity (chromium, firefox; from test-inventory.json) ==="
    L3_SPECS=()
    while IFS= read -r spec; do
      [[ -n "${spec}" ]] && L3_SPECS+=("${spec}")
    done < <(jq -r ".crossEngineBrowserSpecs.layer3[] | sub(\"^internal/test-lab/\"; \"\")" internal/test-lab/cases/test-inventory.json)
    test "${#L3_SPECS[@]}" -gt 0
    for engine in chromium firefox; do
      report_path="/workspace/.temp/receipts/l3-${engine}.json"
      (cd internal/test-lab && \
        WASMOFFICE_P24_DIR=/workspace/.temp/p24 \
        WASMOFFICE_RUN_DIR="/workspace/internal/test-lab/.temp/l3-${engine}" \
        PLAYWRIGHT_JSON_OUTPUT_NAME="${report_path}" \
        xvfb-run --auto-servernum --server-args="-screen 0 1920x1080x24" \
        bun x playwright test --project="${engine}" --reporter=list,json "${L3_SPECS[@]}")
      write_pw_receipt "${report_path}" "layer3-parity-linux-${engine}" "${engine}" \
        "/workspace/.temp/receipts/layer3-parity-linux-${engine}.json" \
        /workspace/.temp/manifests/sdk-artifacts.json \
        /workspace/.temp/manifests/l2-baseline-artifacts.json
    done

    RECEIPT_ARGS=()
    for f in /workspace/.temp/receipts/*.json; do
      case "$(basename "${f}")" in
        l3-*.json|l4-*.json) continue ;;
      esac
      RECEIPT_ARGS+=(--receipt "${f}")
    done

    if [[ "${MODE}" == "fast" ]]; then
      echo "=== Layer 4 (fast): curated Chromium smoke ==="
      report_path="/workspace/.temp/receipts/l4-chromium-smoke.json"
      (cd internal/test-lab && \
        WASMOFFICE_P24_DIR=/workspace/.temp/p24 \
        WASMOFFICE_RUN_DIR=/workspace/internal/test-lab/.temp/l4-smoke \
        PLAYWRIGHT_JSON_OUTPUT_NAME="${report_path}" \
        xvfb-run --auto-servernum --server-args="-screen 0 1920x1080x24" \
        bun x playwright test --project=chromium --reporter=list,json \
        tests/browser/layer4-runtime-lifecycle.spec.ts \
        tests/browser/layer4-save-degradation.spec.ts \
        tests/browser/layer4-offscreen-fallback.spec.ts \
        tests/browser/layer4-web-platform.spec.ts \
        tests/browser/layer4-framework-wrappers.spec.ts)
      write_pw_receipt "${report_path}" "layer4-chromium-smoke" "chromium" \
        "/workspace/.temp/receipts/layer4-chromium-smoke.json" \
        /workspace/.temp/manifests/sdk-artifacts.json
      RECEIPT_ARGS+=(--receipt /workspace/.temp/receipts/layer4-chromium-smoke.json)
    else
      echo "=== Layer 4 (${MODE}): Firefox cross-engine (32 specs) ==="
      L4_CE_SPECS=()
      while IFS= read -r spec; do
        [[ -n "${spec}" ]] && L4_CE_SPECS+=("${spec}")
      done < <(jq -r ".crossEngineBrowserSpecs.layer4CrossEngine[] | sub(\"^internal/test-lab/\"; \"\")" internal/test-lab/cases/test-inventory.json)
      test "${#L4_CE_SPECS[@]}" -gt 0
      ff_report="/workspace/.temp/receipts/l4-firefox.json"
      (cd internal/test-lab && \
        WASMOFFICE_P24_DIR=/workspace/.temp/p24 \
        WASMOFFICE_RUN_DIR=/workspace/internal/test-lab/.temp/l4-firefox \
        PLAYWRIGHT_JSON_OUTPUT_NAME="${ff_report}" \
        xvfb-run --auto-servernum --server-args="-screen 0 1920x1080x24" \
        bun x playwright test --project=firefox --reporter=list,json "${L4_CE_SPECS[@]}")
      write_pw_receipt "${ff_report}" "layer4-cross-engine-linux-firefox" "firefox" \
        "/workspace/.temp/receipts/layer4-cross-engine-linux-firefox.json" \
        /workspace/.temp/manifests/sdk-artifacts.json
      RECEIPT_ARGS+=(--receipt /workspace/.temp/receipts/layer4-cross-engine-linux-firefox.json)

      echo "=== Layer 4 (${MODE}): sharded Chromium (4 shards) + merge-shards + chromium-only ==="
      SHARD_DIRS=()
      for s in 1 2 3 4; do
        sdir="/workspace/internal/test-lab/.temp/shard-${s}"
        mkdir -p "${sdir}/artifacts"
        cp -r /workspace/internal/test-lab/.temp/ci-prep/artifacts/* "${sdir}/artifacts/"
        cp /workspace/internal/test-lab/.temp/ci-prep/*-node.json "${sdir}/"
        (cd internal/test-lab && \
          WASMOFFICE_PW_EXCLUDE_LAYER3=1 \
          WASMOFFICE_PLAN_PATH="${BROWSER_PLAN_PATH}" \
          WASMOFFICE_PLAN_HASH="${BROWSER_PLAN_HASH}" \
          WASMOFFICE_PW_SHARD_MODE=1 \
          WASMOFFICE_PW_SHARD_INDEX="${s}" \
          WASMOFFICE_PW_SHARD_TOTAL=4 \
          WASMOFFICE_PW_WORKERS="${WASMOFFICE_PW_WORKERS}" \
          WASMOFFICE_P24_DIR=/workspace/.temp/p24 \
          WASMOFFICE_RUN_DIR="${sdir}" \
          xvfb-run --auto-servernum --server-args="-screen 0 1920x1080x24" \
          bun x playwright test --project=chromium --shard="${s}/4" --workers="${WASMOFFICE_PW_WORKERS}")
        SHARD_DIRS+=("${sdir}")
      done
      (cd internal/test-lab && bun tools/merge-shards.ts \
        --plan "${BROWSER_PLAN_PATH}" \
        --expected-plan-hash "${BROWSER_PLAN_HASH}" \
        --surface browser \
        --profile chromium \
        --expected-shards 4 \
        .temp/merged-browser "${SHARD_DIRS[@]}")
      merged_counts="$(bun -e "
        import { readFileSync } from \"node:fs\";
        const m = JSON.parse(readFileSync(\"/workspace/internal/test-lab/.temp/merged-browser/merged-browser-summary.json\", \"utf8\"));
        console.log([m.status, m.planned, m.merged, m.skippedCount, m.duplicateExecutions, m.firstAttemptFailureCount, m.retryMaskedCoreContractCount].join(\" \"));
      ")"
      read -r m_status m_planned m_merged m_skip m_dup m_first m_retry <<< "${merged_counts}"
      (cd internal/test-lab && bun tools/freeze-plan.ts verify-inputs \
        --plan "${WASMOFFICE_PLAN_PATH}" \
        --expected-plan-hash "${WASMOFFICE_PLAN_HASH}" \
        --manifest /workspace/.temp/manifests/sdk-artifacts.json \
        --artifact-root /workspace \
        --receipt /workspace/.temp/receipts/layer4-chromium-merged.json \
        --consumer layer4-chromium-merged \
        --runtime-profile chromium \
        --status "${m_status}" \
        --selected "${m_planned}" \
        --executed "${m_merged}" \
        --passed "${m_merged}" \
        --failed "$((m_planned - m_merged))" \
        --skipped "${m_skip}" \
        --duplicates "${m_dup}" \
        --first-attempt-failures "${m_first}" \
        --retry-masked "${m_retry}" \
        --results /workspace/internal/test-lab/.temp/merged-browser/results.jsonl)
      RECEIPT_ARGS+=(--receipt /workspace/.temp/receipts/layer4-chromium-merged.json)

      report_path="/workspace/.temp/receipts/l4-chromium-only.json"
      (cd internal/test-lab && \
        WASMOFFICE_PLAN_PATH="${BROWSER_PLAN_PATH}" \
        WASMOFFICE_PLAN_HASH="${BROWSER_PLAN_HASH}" \
        WASMOFFICE_P24_DIR=/workspace/.temp/p24 \
        WASMOFFICE_RUN_DIR=/workspace/internal/test-lab/.temp/l4-chromium-only \
        PLAYWRIGHT_JSON_OUTPUT_NAME="${report_path}" \
        xvfb-run --auto-servernum --server-args="-screen 0 1920x1080x24" \
        bun x playwright test --project=chromium-only --reporter=list,json)
      write_pw_receipt "${report_path}" "layer4-chromium-only" "chromium-only" \
        "/workspace/.temp/receipts/layer4-chromium-only.json" \
        /workspace/.temp/manifests/sdk-artifacts.json
      RECEIPT_ARGS+=(--receipt /workspace/.temp/receipts/layer4-chromium-only.json)

      echo "=== Safari smoke receipt (honest unverified on Linux) ==="
      (cd internal/test-lab && bun tools/safari-smoke.ts --output /workspace/.temp/qualification/safari-smoke-receipt.json)
    fi

    if [[ "${MODE}" == "fast" || "${MODE}" == "full" ]]; then
      echo "=== Layer 5 (container subset): P37 CLI ==="
      (cd internal/test-lab && bun test tests/integration/p37-native-cli.test.ts)
      echo "Note: full 9-language / 31-combination verify-layer5-artifacts runs in CI native-linux-x64 and native-other-3."
    fi

    echo "=== Qualify and merge frozen plan + producer manifests + receipts ==="
    PRODUCER_ARGS=(
      --producer-manifest /workspace/.temp/manifests/sdk-artifacts.json
      --producer-manifest /workspace/.temp/manifests/website-artifacts.json
      --producer-manifest /workspace/.temp/manifests/native-linux-x64-artifacts.json
      --producer-manifest /workspace/.temp/manifests/l2-baseline-artifacts.json
    )
    cp /workspace/.temp/plan/plan.json /workspace/.temp/plan/plan.json.sha256 \
      /workspace/.temp/plan/browser-plan.json /workspace/.temp/plan/browser-plan.json.sha256 \
      /workspace/.temp/qualification/
    (cd internal/test-lab && bun tools/freeze-plan.ts qualify-and-merge \
      --plan "${WASMOFFICE_PLAN_PATH}" \
      --expected-plan-hash "${WASMOFFICE_PLAN_HASH}" \
      --browser-plan "${BROWSER_PLAN_PATH}" \
      --out /workspace/.temp/qualification/artifacts.json \
      "${PRODUCER_ARGS[@]}" \
      "${RECEIPT_ARGS[@]}")
  '
