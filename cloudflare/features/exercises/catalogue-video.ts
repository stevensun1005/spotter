// Server and tests only. The pages use `catalogueVideo`, which does not carry the list of films.
import spotterDemoAssets from "./spotter-demo-assets.json" with { type: "json" };

const spotterDemos: Record<string, string> = spotterDemoAssets;

export function spotterCatalogueVideo(id: string) {
  return Object.hasOwn(spotterDemos, id) ? spotterDemos[id] : undefined;
}
