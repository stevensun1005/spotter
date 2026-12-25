import handler from "vinext/server/fetch-handler";
import { keepOnSite } from "@/server/redirects";

export default {
  async fetch(request, env, ctx) {
    return keepOnSite(request, await handler.fetch(request, env, ctx));
  },
} satisfies ExportedHandler;
