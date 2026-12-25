/** A canvas cannot use CSS variables, so a drawing asks for the theme and is drawn again when it changes. */
export const darkTheme = () => document.documentElement.dataset.spotterTheme === "dark";

export function onThemeChange(draw: () => void) {
  const observer = new MutationObserver(draw);
  observer.observe(document.documentElement, { attributes: true, attributeFilter: ["data-spotter-theme"] });
  return () => observer.disconnect();
}
