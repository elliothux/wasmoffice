import type { APIRoute } from "astro";

export const GET: APIRoute = ({ url }) => {
  const path = url.pathname.replace(/\/+$/, "");
  if (path === "/api/github-stars") {
    return Response.json({ stars: null });
  }
  if (path === "/api/releases") {
    return Response.json({ releases: [] });
  }
  return Response.json({ error: "Not found" }, { status: 404 });
};
