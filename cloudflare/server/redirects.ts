/**
 * Turns a redirect to another website into "not found". The framework's unused image route can be talked into sending visitors
 * anywhere, which would let a link on this address open a copy of the sign-in page. Everything the app itself sends stays here,
 * apart from spotter-auth://, which hands a finished sign-in back to the iPhone app.
 */
export function keepOnSite(request: Request, response: Response) {
  const location = response.status >= 300 && response.status < 400 && response.headers.get("Location");
  if (!location) return response;
  let target: URL | undefined;
  try { target = new URL(location, request.url); } catch { /* Browsers cannot follow it either. */ }
  if (target && (!/^https?:$/.test(target.protocol) || target.host === new URL(request.url).host)) return response;
  return new Response("Not found", { status: 404, headers: { "Cache-Control": "no-store", "Content-Type": "text/plain; charset=utf-8" } });
}
