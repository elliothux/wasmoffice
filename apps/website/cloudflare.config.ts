import { bindings, defineConfig } from "cf/config";

export default defineConfig({
  worker: {
    name: "wasmoffice-website",
    entrypoint: "./src/worker.ts",
    compatibilityDate: "2026-09-08",
    placement: { mode: "smart" },
    domains: ["wasmoffice.dev"],
    assets: {
      notFoundHandling: "404-page",
      runWorkerFirst: [
        "/",
        "/api/*",
        "/mcp",
        "/mcp/*",
        "/sdk",
        "/sdk/*",
        "/wasmoffice.git",
        "/wasmoffice.git/*",
        "/wasmoffice/*/*",
        "/ja/docs",
        "/ja/docs/*",
        "/ko/docs",
        "/ko/docs/*",
        "/es/docs",
        "/es/docs/*",
      ],
    },
    env: { ASSETS: bindings.assets() },
    cache: { enabled: true },
    observability: { enabled: true },
  },
});
