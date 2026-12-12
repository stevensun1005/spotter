// True when either account has blocked the other. Callers pass SQL expressions for the two account IDs:
// qualified columns (such as `h.owner`) or `?`. Each expression appears twice, so a placeholder is bound twice.
export function blockedBetween(first: string, second: string) {
  return "EXISTS (SELECT 1 FROM social_blocks blocked_pair WHERE blocked_pair.owner IN (" + first + ", " + second + ") " +
    "AND blocked_pair.blocked IN (" + first + ", " + second + "))";
}
