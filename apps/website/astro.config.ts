import react from "@astrojs/react";
import starlight from "@astrojs/starlight";
import type { StarlightPlugin } from "@astrojs/starlight/types";
import tailwindcss from "@tailwindcss/vite";
import type { AstroIntegration } from "astro";
import { sdkVersion } from "@wasmoffice/wasm/engine-source";
import { defineConfig } from "astro/config";
import type { Connect, Plugin } from "vite";
import starlightLinksValidator from "starlight-links-validator";
import starlightSidebarTopics from "starlight-sidebar-topics";
import starlightThemeBlack from "starlight-theme-black";
import UnoCSS from "unocss/astro";
import { docsSidebarTopicOptions, docsSidebarTopics } from "./src/docs-topics";
import { activeLocales } from "./src/i18n/config";

function docsSidebarComposition(): StarlightPlugin {
  return {
    name: "wasmoffice-docs-sidebar",
    hooks: {
      "config:setup": ({ config, updateConfig }) => {
        updateConfig({
          components: {
            ...config.components,
            Sidebar: "./src/components/docs-sidebar.astro",
            SiteTitle: "./src/components/docs-site-title.astro",
            ThemeProvider: "./src/components/docs-theme-provider.astro",
          },
        });
      },
    },
  };
}

function githubApiDevServer(): AstroIntegration {
  return {
    name: "github-api-dev-server",
    hooks: {
      "astro:config:setup": ({ command, injectRoute }) => {
        if (command !== "dev") return;
        for (const pattern of ["/api/github-stars", "/api/releases"]) {
          injectRoute({
            entrypoint: "./src/dev-api-route.ts",
            pattern,
            prerender: false,
          });
        }
      },
    },
  };
}

function wasmofficeAssetMiddleware(): Plugin {
  const versionPrefix = `/wasmoffice/${sdkVersion}/`;
  const middleware: Connect.NextHandleFunction = (req, res, next) => {
    const rawUrl = req.url;
    if (!rawUrl || (req.method !== "GET" && req.method !== "HEAD")) {
      next();
      return;
    }
    const qIndex = rawUrl.indexOf("?");
    const pathname = qIndex === -1 ? rawUrl : rawUrl.slice(0, qIndex);
    const search = qIndex === -1 ? "" : rawUrl.slice(qIndex);

    let cacheControl: string | undefined;
    if (pathname.startsWith(versionPrefix)) {
      const rest = pathname.slice(versionPrefix.length);
      if (
        rest.length === 0 ||
        rest.includes("..") ||
        rest.includes("\\") ||
        rest.includes("\0")
      ) {
        res.statusCode = 404;
        res.setHeader("Cache-Control", "no-store");
        res.end("Not found");
        return;
      }
      req.url = `/wasmoffice/${rest}${search}`;
      cacheControl =
        rest === "asset-manifest.json"
          ? "no-cache"
          : "public, max-age=31536000, immutable";
    } else if (pathname === "/wasmoffice/asset-manifest.json") {
      cacheControl = "no-cache";
    } else if (
      pathname.startsWith("/wasmoffice/fonts/") ||
      /^\/wasmoffice\/[^/]+-worker\.js$/.test(pathname) ||
      pathname.endsWith(".wasm") ||
      pathname.startsWith("/samples/")
    ) {
      cacheControl = "public, max-age=3600";
    } else if (pathname.startsWith("/videos/") || pathname.startsWith("/images/")) {
      cacheControl = "public, max-age=86400";
    } else if (pathname.startsWith("/fonts/")) {
      cacheControl = "public, max-age=31536000, immutable";
    }

    if (cacheControl) {
      res.setHeader("Cache-Control", cacheControl);
    }
    next();
  };
  return {
    name: "wasmoffice-versioned-assets",
    configureServer(server) {
      server.middlewares.use(middleware);
    },
    configurePreviewServer(server) {
      server.middlewares.use(middleware);
    },
  };
}

export default defineConfig({
  site: "https://wasmoffice.dev",
  output: "static",
  trailingSlash: "always",
  integrations: [
    UnoCSS(),
    react(),
    githubApiDevServer(),
    starlight({
      title: "wasmoffice",
      description:
        "Zero-dependency, high-performance, embeddable Office SDK for DOCX, XLSX, PPTX, and PDF.",
      defaultLocale: "en",
      locales: {
        en: {
          label: "English",
          lang: "en",
        },
        zh: {
          label: "简体中文",
          lang: "zh-CN",
        },
      },
      favicon: "/favicon.svg",
      head: [
        { tag: "link", attrs: { rel: "icon", href: "/favicon.ico", sizes: "any" } },
        { tag: "link", attrs: { rel: "apple-touch-icon", href: "/apple-touch-icon.png" } },
        { tag: "link", attrs: { rel: "manifest", href: "/site.webmanifest" } },
        { tag: "meta", attrs: { name: "theme-color", content: "#010907" } },
      ],
      logo: {
        dark: "./public/brand/logo-text-white.svg",
        light: "./public/brand/logo-text-black.svg",
        alt: "wasmoffice",
        replacesTitle: true,
      },
      customCss: ["./src/docs-brand.css"],
      disable404Route: true,
      editLink: {
        baseUrl:
          "https://github.com/elliothux/wasmoffice/edit/main/apps/website/",
      },
      lastUpdated: true,
      pagefind: true,
      plugins: [
        starlightThemeBlack({}),
        starlightSidebarTopics(docsSidebarTopics, docsSidebarTopicOptions),
        docsSidebarComposition(),
        starlightLinksValidator({
          exclude: activeLocales.flatMap((loc) => [
            `/${loc}/`,
            `/${loc}/examples/**`,
            `/${loc}/playground/**`,
          ]),
        }),
      ],
      routeMiddleware: "./src/starlight-route.ts",
      social: [
        {
          icon: "github",
          label: "GitHub",
          href: "https://github.com/elliothux/wasmoffice",
        },
      ],
    }),
  ],
  vite: {
    plugins: [tailwindcss(), wasmofficeAssetMiddleware()],
    build: {
      rollupOptions: {
        external: ["satteri"],
      },
    },
    server: {
      headers: {
        "Cross-Origin-Opener-Policy": "same-origin",
        "Cross-Origin-Embedder-Policy": "credentialless",
      },
    },
    envPrefix: "PUBLIC_",
  },
});
