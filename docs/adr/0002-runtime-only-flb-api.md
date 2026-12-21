# Runtime-Only `ForeverLevelingBiS_API` Integration

`ForeverAuctionUpgrades` consumes `ForeverLevelingBiS_API` (v4–v8) strictly at runtime and contains zero copied stat weights, scoring formulas, item databases, or source code from Forever Leveling BiS. When evaluating Auction House listings, `FLB.GetGain` must never be called with `carried = true`.

Forever Leveling BiS is an independent, All-Rights-Reserved addon distributed separately, and players expect scoring to stay automatically aligned with its current release without duplicating or drifting its logic. Passing `carried = true` tells FLB to treat an item as already owned by the player, which produces wrong comparison semantics for unowned Auction House listings.

## Considered Options

- **Bundle or mirror stat weights / scoring formulas**: Would remove the runtime dependency, but violates upstream licensing, duplicates non-trivial game rules, and goes stale on every FLB update.
- **Runtime-only public global integration (chosen)**: Calls only the documented public surface (`GetSpec`, `GetSpecLines`, `GetGain`, `ScoreItem`, `GetSources`, `GetWishList`, `OnChanged`, `OnWishListChanged`, `UPGRADE_GAIN`) and keeps `ForeverLevelingBiS` as a separate required addon.

## Consequences

- If `ForeverLevelingBiS_API` is missing or below v4, the addon degrades gracefully instead of falling back to local scoring rules.
- Automated static checks in `tests/test_addon.py` forbid `carried =` in `Evaluator.lua` and `Scanner.lua` to prevent regression.
