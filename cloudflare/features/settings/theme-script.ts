/** Runs before the first paint so a saved dark theme does not flash white. useDisplayPreferences keeps it up to date afterwards. */
export const themeScript = `try {
  const theme = JSON.parse(localStorage.getItem("spotter:display") || "{}").theme;
  if (theme === "dark" || theme === "system" && matchMedia("(prefers-color-scheme: dark)").matches) document.documentElement.dataset.spotterTheme = "dark";
} catch {}`;
