import { fileURLToPath } from "node:url";
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react-swc";
import tailwindcss from "@tailwindcss/vite";
const path = (relative: string) =>
  fileURLToPath(new URL(relative, import.meta.url));
const domains = ["docx", "xlsx", "pptx", "pdf"];
export default defineConfig({
  root: path("./"),
  publicDir: path("../web-sdk/dist"),
  plugins: [react(), tailwindcss()],
  optimizeDeps: {
    include: [
      "@wasmoffice/ui > @base-ui/react/context-menu",
      "@wasmoffice/ui > @base-ui/react/popover",
    ],
  },
  resolve: {
    dedupe: [
      "react",
      "react-dom",
      "@wasmoffice/wasm",
      "@wasmoffice/web-core",
      "@wasmoffice/ui",
    ],
    alias: [
      {
        find: "@wasmoffice/wasm/engine-source",
        replacement: path("../../packages/wasm/dist/engine-source.js"),
      },
      {
        find: "@wasmoffice/wasm/assets.manifest",
        replacement: path("../../packages/wasm/dist/assets.manifest.js"),
      },
      ...domains.flatMap((domain) => [
        {
          find: new RegExp(`^@wasmoffice/react/${domain}$`),
          replacement: path(`../../packages/react/src/${domain}/index.tsx`),
        },
        {
          find: new RegExp(`^@wasmoffice/${domain}/core$`),
          replacement: path(`../../packages/${domain}/src/core/index.ts`),
        },
        {
          find: new RegExp(`^@wasmoffice/${domain}/web$`),
          replacement: path(`../../packages/${domain}/src/web/index.ts`),
        },
        {
          find: new RegExp(`^@wasmoffice/${domain}/headless$`),
          replacement: path(`../../packages/${domain}/src/headless.ts`),
        },
        {
          find: `@wasmoffice/${domain}/`,
          replacement: `${path(`../../packages/${domain}/src/`)}`,
        },
      ]),
      ...["fonts", "ui", "wasm", "web-core", "ai-review", "devtools"].flatMap(
        (name) => [
          {
            find: new RegExp(`^@wasmoffice/${name}$`),
            replacement: path(`../../packages/${name}/src/index.ts`),
          },
          {
            find: `@wasmoffice/${name}/`,
            replacement: `${path(`../../packages/${name}/src/`)}`,
          },
        ],
      ),
      {
        find: /^\.\.\/dist\/styles\.js$/,
        replacement: `${path("../../packages/ui/src/styles/ui.css")}?inline`,
      },
    ],
  },
  server: {
    host: "127.0.0.1",
    port: 4173,
    strictPort: true,
    fs: {
      allow: [
        path("../../packages"),
        path("../../examples"),
        path("../../node_modules"),
      ],
    },
  },
  build: { outDir: "dist" },
});
