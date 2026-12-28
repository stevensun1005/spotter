import assert from "node:assert/strict";
import { test } from "node:test";
import { keepOnSite } from "../server/redirects.ts";

const at = (location, status = 302, page = "https://spotter.example/_next/image?url=x") =>
  keepOnSite(new Request(page), new Response(null, { status, headers: location === undefined ? {} : { Location: location } }));

test("a redirect to another website becomes a missing page", async () => {
  for (const location of ["https://evil.example/sign-in", "//evil.example/sign-in", "/\\evil.example/sign-in", "http://evil.example", "https://spotter.example.evil.example/"]) {
    for (const status of [301, 302, 303, 307, 308]) {
      const reply = at(location, status);
      assert.equal(reply.status, 404, location);
      assert.equal(reply.headers.get("Location"), null);
    }
  }
});

test("the app's own redirects and the iPhone sign-in result pass unchanged", () => {
  for (const location of ["/", "/sign-in?returnTo=%2Fapp", "https://spotter.example/api/auth/google", "spotter-auth://oauth/complete?code=1&state=2", undefined]) {
    const reply = at(location, 303);
    assert.equal(reply.status, 303, location);
    assert.equal(reply.headers.get("Location"), location ?? null);
  }
  const page = new Response("ok", { headers: { Location: "https://elsewhere.example/" } });
  assert.equal(keepOnSite(new Request("https://spotter.example/"), page), page, "only redirects are followed by a browser");
});
