import { sdkVersion } from "@wasmoffice/wasm/engine-source";
import { onRequestGet as getGitHubStars } from "../functions/api/github-stars";
import { handleMcpRequest } from "../functions/api/mcp";
import { onRequestGet as getGitHubReleases } from "../functions/api/releases";
import { detectAcceptLanguage, parseLocaleCookie } from "./i18n/negotiate";

type WorkerEnvironment = Cloudflare.Env & {
  GITHUB_TOKEN?: string;
  MCP_AUTH_TOKEN?: string;
  MCP_ALLOWED_ORIGINS?: string;
};

type ApiHandler = (context: { env: WorkerEnvironment }) => Promise<Response>;

const apiRoutes: Readonly<Record<string, ApiHandler>> = {
  "/api/github-stars": getGitHubStars,
  "/api/releases": getGitHubReleases,
};

function methodNotAllowed(): Response {
  return Response.json(
    { error: "Method not allowed" },
    {
      headers: {
        allow: "GET, HEAD",
        "cache-control": "no-store",
      },
      status: 405,
    },
  );
}

export default {
  async fetch(request: Request, env: WorkerEnvironment): Promise<Response> {
    const url = new URL(request.url);

    if (
      url.pathname === "/" &&
      (request.method === "GET" || request.method === "HEAD")
    ) {
      const target =
        parseLocaleCookie(request.headers.get("cookie")) ??
        detectAcceptLanguage(request.headers.get("accept-language"));
      return new Response(null, {
        status: 302,
        headers: {
          location: new URL(`/${target}/${url.search}`, url).toString(),
          vary: "Accept-Language, Cookie",
          "cache-control": "private, no-store",
        },
      });
    }

    const docsFallback = url.pathname.match(/^\/(?:ja|ko|es)\/docs(\/.*)?$/);
    if (docsFallback) {
      const rest = docsFallback[1] ?? "/";
      const target = `/en/docs${rest.startsWith("/") ? rest : `/${rest}`}`;
      return new Response(null, {
        status: 302,
        headers: {
          location: new URL(`${target}${url.search}`, url).toString(),
          "cache-control": "public, max-age=3600",
        },
      });
    }

    const versionedAssets = url.pathname.match(
      /^\/wasmoffice\/(\d+\.\d+\.\d+)\/(.+)$/,
    );
    if (versionedAssets) {
      if (request.method !== "GET" && request.method !== "HEAD") {
        return methodNotAllowed();
      }
      const version = versionedAssets[1];
      const rest = versionedAssets[2];
      if (
        !version ||
        !rest ||
        version !== sdkVersion ||
        rest.includes("..") ||
        rest.includes("\\") ||
        rest.includes("\0")
      ) {
        return new Response("Not found", {
          status: 404,
          headers: { "cache-control": "no-store" },
        });
      }
      const assetUrl = new URL(`/wasmoffice/${rest}${url.search}`, url);
      const assetRes = await env.ASSETS.fetch(new Request(assetUrl, request));
      if (assetRes.status === 200) {
        const headers = new Headers(assetRes.headers);
        headers.set(
          "cache-control",
          rest === "asset-manifest.json"
            ? "public, max-age=3600"
            : "public, max-age=31536000, immutable",
        );
        return new Response(assetRes.body, {
          status: assetRes.status,
          statusText: assetRes.statusText,
          headers,
        });
      }
      return assetRes;
    }

    const pathname = url.pathname.replace(/\/+$/, "");
    if (pathname === "/mcp" || pathname === "/api/mcp") {
      return handleMcpRequest(request, env);
    }

    const handler = apiRoutes[pathname];

    if (!handler) return env.ASSETS.fetch(request);
    if (request.method !== "GET" && request.method !== "HEAD") {
      return methodNotAllowed();
    }

    const response = await handler({ env });
    if (request.method === "HEAD") {
      return new Response(null, {
        headers: response.headers,
        status: response.status,
        statusText: response.statusText,
      });
    }
    return response;
  },
};
