/** Replies are shown as plain text. This drops marks the model may still add, but not the signs in 4*8*60 or 8~12. */
export function plainReply(text: string) {
  return text.replace(/(?<![\d*])\*\*(?=[^\s*])([^*\n]*[^\s*])\*\*(?![\d*])/gu, "$1")
    .replace(/^[ \t]*#{1,6}[ \t]+/gmu, "")
    .replace(/^([ \t]*)[-*•][ \t]+(?=\S)/gmu, "$1");
}
