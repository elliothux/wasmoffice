import { onRequestGet as getGitHubStars } from "../functions/api/github-stars";
import { onRequestGet as getGitHubReleases } from "../functions/api/releases";
import { detectAcceptLanguage, parseLocaleCookie } from "./i18n/negotiate";

type WorkerEnvironment = Cloudflare.Env & {
  GITHUB_TOKEN?: string;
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

    const pathname = url.pathname.replace(/\/+$/, "");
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
