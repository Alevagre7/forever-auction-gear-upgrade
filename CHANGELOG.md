# Changelog

All notable changes to **Forever Auction Upgrades** are documented in this file.

## [v0.1.1] - 2026-12-18

Bug fixes and major AH scanning accuracy/UX improvements for **World of Warcraft: Forever** (`16001`).

### Added
- **Docked Auction House Reopen Button (`UI.lua`):** Closing the panel (`X`) while the Auction House is open now reveals a compact **`Upgrades`** button docked to the right edge of `AuctionHouseFrame` (plus a one-time-per-session chat tip) so you can reopen the panel in one click.
- **Minimap Button & EllesmereUI Support (`Minimap.lua`, `Libs/`):** Vendored standard open-source WoW libraries (`LibStub`, `CallbackHandler-1.0`, `LibDataBroker-1.1`, `LibDBIcon-1.0`) and registered a `LibDBIcon` launcher button (`ForeverAuctionUpgradesDB.minimap`) that integrates cleanly with **EllesmereUI** and other minimap button collectors. Left-click toggles the panel, Right-click starts a scan at the AH, and `/fau minimap` toggles the button.
- **Unified Scan Mode & Depth Dropdowns (`Core.lua`, `Scanner.lua`, `UI.lua`):** Replaced the conflicting `Fast` and `Exact Buyouts` checkboxes with a single **Mode** selector (`Balanced` / `Fast` / `Exact`) and **Depth** selector (`All` / `200` / `80`), with automatic SavedVariables migration from `v0.1.0`.
- **FLB Base-Item Pre-Pruning (`Scanner.lua`):** Checks `FLB.GetGain` on base items before queueing Stage 2 detail queries to skip non-gear/unwearable/excluded items immediately while keeping all wearable random-suffix items.
- **Persistent Suffix-Link Cache & Telemetry (`Scanner.lua`, `Core.lua`):** Random-suffix item links now persist across `/reload` and logins in `ForeverAuctionUpgradesDB.suffixCache` (capped at 3,000 entries, clearable via `/fau clearcache`), with live cache/cap counts shown in the status bar and `/fau debug`.

### Fixed
- **Removed Hidden 80-Item Detail Cutoff (`Scanner.lua`):** Stage 2 detail inspection is now uncapped by default (`Depth: All`, safety ceiling `1000`), fixing missing upgrades when scanning broad searches or using `Exact` mode.
- **Crisp Native WoW Dropdown Arrows (`UI.lua`):** Replaced literal `" v"` characters on all dropdown trigger buttons (`Spec`, `Slot`, `Quality`, `Look-Ahead`, `Mode`, `Depth`) with Blizzard's native down-arrow texture (`UI-ChatIcon-ScrollDown-Up`).

## [v0.1.0] - 2026-12-17

Initial release for **World of Warcraft: Forever** (Patch `1.60.1`, `## Interface: 16001`).

### Added
- **Two-Stage Throttled `C_AuctionHouse` Scanner (`Scanner.lua`):**
  - Stage 1 browse queries with server-side slot filtering (`Enum.InventoryType` class/subclass/slot filters) and Stage 1 budget early-stop when browsing sorted by price.
  - Stage 2 detail queries for Classic-style random-suffix items (`itemSuffix ~= 0`) and optional Exact Buyouts mode, with cheapest-first prioritization and 1-page detail fetches when deduplicating.
  - Session suffix-link cache (120-second TTL) so repeated scans resolve previously seen random-suffix items instantaneously with zero extra server queries.
  - **`Fast` scan toggle** (`fastScan`) to skip uncached Stage 2 suffix queries for near-instant scans while still scoring cached suffixes and all non-suffix items.
  - **Progressive streaming results** so upgrades render immediately after Stage 1 and stream in live as Stage 2 inspects random suffixes.
  - Dedicated **Wish List** scan powered by `ForeverLevelingBiS_API.GetWishList()` (API v6+).
- **`ForeverLevelingBiS_API` v4–v8 Integration (`Character.lua`, `Evaluator.lua`):**
  - Runtime-only scoring via `GetSpec`, `GetSpecLines`, `GetGain`, `ScoreItem`, `GetSources`, `GetWishList`, `OnChanged`, `OnWishListChanged`, and `UPGRADE_GAIN` (zero stat weights or item databases copied).
  - Support for Main & Off-Spec lines, Auto-Level + Look-Ahead (`later = true`), vendor-cheaper warnings (`!`), Wish List starring (`*`), synchronous `GetItemInfoInstant` pre-filtering, per-pass score memoization, and Cheapest (`PRICE`) / Best Value (`VALUE`, cost per gain) / Biggest Gain (`GAIN`) ranking.
- **Side-Docked Auction House UI & Custom Warcraft Artwork (`UI.lua`, `Media/`):**
  - Side-docked companion panel beside `AuctionHouseFrame` (draggable when undocked via `/fau`).
  - Clickable **2-column Slot dropdown list** plus dropdown menus for Spec Line, Minimum Quality, and Look-Ahead.
  - Custom Warcraft-style uncompressed 32-bit RGBA `.tga` textures (`Icon.tga`, `Emblem.tga`), header icon, and **Minimap Addon Compartment** toggle.
  - **Safe confirmation-gated purchasing:** `C_AuctionHouse.PlaceBid` is only ever called from Blizzard's `StaticPopupDialogs` confirmation button.
- **Automation, Tooling & Packaging:**
  - Local dev symlink/junction scripts (`scripts/install-local.sh` and `scripts/install-local.ps1`).
  - Headless Lua 5.1 static + behavioral test suite (`tests/test_addon.py`, `tests/run_tests.lua`).
  - GitHub Actions CI (`.github/workflows/ci.yml`) and `BigWigsMods/packager@v2` release workflow (`.github/workflows/release.yml` + `.pkgmeta`) for GitHub Releases (`release.json` / WowUp) and CurseForge.
