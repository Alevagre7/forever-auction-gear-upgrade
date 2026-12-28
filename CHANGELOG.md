# Changelog

All notable changes to **Forever Auction Upgrades** are documented in this file.

## [v0.2.1] - 2026-12-28

### Changed
- **Removed Row Right-Click Ignore/Snooze (`UI.lua`):** Right-clicking an upgrade row no longer ignores or snoozes items (preventing accidental hiding of upgrades); rows now register left-clicks only (`Shift-Click` to link in chat, `Ctrl-Click` to dress up), and the tooltip hint was updated accordingly.

## [v0.2.0] - 2026-12-21

Major architecture deepening, bug-fix, player-feature, and safety/CI release for **World of Warcraft: Forever** (`16001`).

### Architecture & Safety (`C1`–`C9`)
- **Deep Modular Architecture (10 addon modules):** Added `SuffixCache.lua` (C4), `ItemIntel.lua` (C5), `PurchaseFlow.lua` (C3), and `Session.lua` (C6) alongside `Core.lua` (C1), `Character.lua`, `Evaluator.lua` (C7), `Scanner.lua` (C2), `Minimap.lua` (C9), and `UI.lua` (C8/C9).
- **Documentation & ADRs:** Added `GLOSSARY.md` and `docs/adr/0001..0003` (confirmation-gated purchasing, runtime-only `ForeverLevelingBiS_API`, side-docked panel). Excluded `GLOSSARY.md` and `docs` from release zips in `.pkgmeta`.
- **Unified Options, Visibility & Filter Controls:** Centralized `NS.VERSION`, `NS.NormalizeScanMode`, `NS.ComputeAutoLevelRange`, `NS.ResolveScanOptions`/`ResolveEvalOptions`, and `NS.GetMinimapDB()` fallback in `Core.lua`; unified `UI:IsAuctionHouseOpen()`/`SetPanelOpen()`/`RequestScanFromLauncher()` and made `Minimap.lua` a pure `LibDBIcon-1.0` adapter; replaced per-filter UI boilerplate and dead `Cycle*` helpers with data-driven `FILTER_DEFS` (`UpdateAllFilterButtons`/`SelectFilterValue`/`OpenFilterDropdown`).
- **AST Safety & Dual-Runtime CI:** Upgraded `tests/test_addon.py` safety checks from regex slicing to full Lua 5.1 AST traversal (`PlaceBid` strictly inside `PurchaseFlow.lua` `OnAccept`, zero `carried=` assignments, zero automatic `ReplicateItems()` calls), added version-parity and `.pkgmeta` dry-run checks, and enabled both native `lua5.1` and `FAU_FORCE_PYTHON_VM=1` runs in CI.

### Added
- **Rich `ForeverLevelingBiS_API` v6/v8 Integration (`ItemIntel.lua`, `Evaluator.lua`, `UI.lua`):** Rep-gated vendor warnings (suppressing false `!` alerts when faction standing is insufficient), alternative drop/quest/crafted sources in tooltips, multi-list & Account `GetWishLists()` support preserving random-suffix `itemString` and alt tags, and cached header telemetry (`% BiS`, Hit, Expertise, Defense).
- **Upgrade Basket & Multi-Spec Comparison (`Evaluator.lua`, `Session.lua`, `UI.lua`):** Greedy best-gain-per-copper non-conflicting multi-slot budget planner (respecting dual Ring/Trinket caps and 2H vs MH/OH conflicts) with `B` row markers and `/fau basket`, plus optional `Multi-Spec` toggle showing per-spec gains and slot-winner stars.
- **Quick Filter Presets & Ignore/Snooze (`Core.lua`, `Evaluator.lua`, `UI.lua`):** Built-in presets (`default`, `cheap`, `bis5`, `weapons`, `armor`) via toolbar dropdown and `/fau presets [key]`; per-character ignore (`Right-Click`) and session snooze (`Shift+Right-Click`) with `/fau clearignore [session]`.
- **Market Context, Alerts & UX Polish (`Core.lua`, `Scanner.lua`, `Evaluator.lua`, `Session.lua`, `UI.lua`):**
  - Passive `TryReadReplicateSnapshot` reuse (zero extra queries when an Auctionator/RXPGuides full scan is already loaded; never calls `ReplicateItems()`).
  - Optional soft `Auctionator.API.v1` market-price deal badge (`vs Market`, age) and `Send to Auctionator` Shopping export button.
  - Session price snapshots (2,000-entry capped) with `Last Scan` price deltas and session-deduped bargain/wish-list chat & sound alerts.
  - Wallet-aware affordability dimming + `Can Afford` toggle, clickable column headers (active sort highlighted in gold), visible `Lvl` column, `Shift-Click` chat link / `Ctrl-Click` dress-up modifiers, stale-filter rescan hint strip, smart narrow-screen docking (auto-scale / LEFT / EDGE), and draggable reopen button.
  - Simplified everyday-first 2-row toolbar (`Slot`, `Max Gold`, `Ahead`, `Spec`, `Scan Upgrades`, `Wish List`, `Cancel`, `Can Afford`) with a dedicated status strip and collapsible `More +` / `Less -` advanced drawer (`Auto Lvl`, `Min`/`Max`, `Quality`, `Dedupe`, `Mode`, `Depth`, `Min Gain`, `Multi-Spec`, `Presets`, `Sort`, `Send to Auctionator`); single-spec characters automatically hide `Spec` and `Multi-Spec` controls.
  - Scan speedups: `Exact` mode Stage 1 non-suffix and cached-suffix downgrade pruning, `Can Afford` wallet budget early-stop, pre-Stage-2 ignore pruning, parallel Stage 1 `RequestLoadItemData` prefetching, passive replicate `SuffixCache` warming, immediate first-result streaming emit, and faster `0.25s` throttle recovery.

### Fixed
- **`FLB.UPGRADE_GAIN` Dead-Code Override:** Defaulted `minGain` to `nil` so `Evaluator.lua` inherits `FLB.UPGRADE_GAIN` through `UI:BuildEvalOptions()`.
- **0-Based `C_AuctionHouse` Replicate Indexing:** Fixed `TryReadReplicateSnapshot` loop to iterate `0 .. numItems - 1`.
- **True LRU Suffix Cache & Exact Key Matching:** `SuffixCache.lua` refreshes recency on hits, sorts deterministically for eviction past 3,000 entries, and eliminates colliding `itemID:0:suffix` fallback lookups.
- **Dedupe, Wish List & Resolution Fixes:** Normalized dedupe keys to `itemID:itemLevel:suffix`; Wish List scans preserve random suffixes, default to bypassing stale browse filters, and report `WL: X listed, Y over budget, Z not on AH`; `PurchaseFlow:ResolveRow` reports `over_budget` honestly and preserves alternate listings when `dedupeByItem == false`; purchasing prunes `rawListings` to prevent double-buy prompts.
- **Class/Level Filtering & Numeric Inputs:** Excluded 1H/OH weapons from `OFFHAND` for non-dual-wield classes, excluded Mail/Plate below level 40, enabled decimal `maxGold` input (e.g. `0.5g`), clamped manual `Min <= Max` levels within `[1, 60]`, wrapped `FLB` event subscriptions in `pcall`, and fixed redundant telemetry re-fetching on `FLB_CHANGED`.
- **Truncation Telemetry & Pre-Prune Caching:** Exposed `browseTruncated` (50-page cap) and `candidatesDropped` (1,000-candidate cap); cached numeric pre-prune gains across scans (invalidated on `FLB_CHANGED`).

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
