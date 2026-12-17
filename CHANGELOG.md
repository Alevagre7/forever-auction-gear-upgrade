# Changelog

All notable changes to **Forever Auction Upgrades** are documented in this file.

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
