/// Has this player been placed on the skill ladder yet? (2026-12-06,
/// developer: a brand-new account with 0 battles showed "Global rank #5",
/// because every signup starts at rating 1200, above anyone who has lost a
/// few.) The server sets `placed: true` at a player's first settled ranked
/// battle (functions/matchFinalization.js) and it is never cleared, not
/// even by a season reset. Home, profiles and the Ranks board only rank
/// placed players, so their numbers agree.
bool isPlaced(Map<String, dynamic>? user) => user?['placed'] == true;
