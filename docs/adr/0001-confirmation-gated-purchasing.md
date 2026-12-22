# Confirmation-Gated Purchasing

`C_AuctionHouse.PlaceBid` may only execute inside Blizzard's `StaticPopupDialogs[...].OnAccept` handler (`FOREVER_AUCTION_UPGRADES_CONFIRM_BUY`), never automatically or from row selection, scan completion, or slash commands. Purchasing on the Auction House is irreversible and spends real player gold, so an accidental misclick or stale estimate could cause costly mistakes.

## Considered Options

- **One-click buying from result rows**: Faster, but unsafe when browse estimates are stale or a player misclicks while sorting or scanning.
- **Confirmation popup gating `PlaceBid` (chosen)**: Preserves full control with one explicit Blizzard confirmation click showing item name and exact buyout price.

## Consequences

- Automated static checks in `tests/test_addon.py` enforce that `PlaceBid` only appears inside the confirmation popup's `OnAccept` handler; any future refactor must preserve this invariant.
- Clicking an **Upgrade Candidate** focuses it in the Auction House and resolves exact listing details when needed, leaving the final purchase decision to the player.
