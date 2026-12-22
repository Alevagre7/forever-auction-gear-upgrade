![Forever Auction Upgrades](assets/banner.png)

# Forever Auction Upgrades

[![CI](https://github.com/Alevagre7/forever-auction-gear-upgrade/actions/workflows/ci.yml/badge.svg)](https://github.com/Alevagre7/forever-auction-gear-upgrade/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![WoW: Forever](https://img.shields.io/badge/WoW%3A%20Forever-1.60.1%20(16001)-blue.svg)](https://github.com/Alevagre7/forever-auction-gear-upgrade)

An Auction House upgrade scanner and companion panel for **World of Warcraft: Forever** (Patch `1.60.1`, `Interface: 16001`), powered at runtime by the public **Forever Leveling BiS** Lua API (`ForeverLevelingBiS_API`).

Find the cheapest, best-value, or biggest leveling gear upgrades currently listed on the Auction House—without leaving the Auction House window or copying stat weights by hand.

---

## Requirements

- **Client:** World of Warcraft: Forever (`_forever_/Interface/AddOns/ForeverAuctionUpgrades`, `## Interface: 16001`, modern `C_AuctionHouse` API).
- **Required Addon:** [**Forever Leveling BiS**](https://www.curseforge.com/wow/addons/forever-leveling-bis) (`ForeverLevelingBiS_API` **v4+**, **v8 recommended** from `ForeverLevelingBiS` v1.19.0+):
  - **CurseForge Project ID:** `1719370`
  - **GitHub Releases:** https://github.com/thunder426/ForeverLevelingBiS-releases
  - **Public API Docs:** https://github.com/thunder426/ForeverLevelingBiS-API

---

## Screenshots

| Side-Docked Beside the Auction House | Compact Everyday View & Upgrade Basket |
| :---: | :---: |
| ![Side-docked beside AuctionHouseFrame](assets/screenshots/ah-docked.jpg) | ![Compact 2-row toolbar with Upgrade Basket and Can Afford](assets/screenshots/panel-compact.jpg) |

| Expanded `More +` Drawer & Auctionator Export | Docked `Upgrades` Reopen Button |
| :---: | :---: |
| ![Expanded filters drawer with Scan Mode, Depth, Presets, and Send to Auctionator](assets/screenshots/panel-advanced.jpg) | ![Compact Upgrades reopen button beside AuctionHouseFrame](assets/screenshots/ah-reopen-button.jpg) |

---

## Features

- **Side-Docked AH Companion Panel, Reopen Button & Minimap Icon:** Docks cleanly beside Blizzard's `AuctionHouseFrame` (avoiding fragile native AH tab injection that conflicts with Auctionator or TSM). Closing the panel (`X`) at the AH reveals a compact docked **`Upgrades`** reopen button right beside `AuctionHouseFrame`. Also registers a standard **`LibDataBroker-1.1` + `LibDBIcon-1.0` Minimap Button** (automatically grouped inside **EllesmereUI** and other minimap button collectors; Left-click toggles the panel, Right-click scans at the AH, `/fau minimap` toggles visibility) plus the WoW **Minimap Addon Compartment** icon and `/fau` command.
- **High-Speed Two-Stage Throttled `C_AuctionHouse` Scanner:**
  - **Unified Scan Modes (`Mode`):** Choose cleanly between **Balanced** (fast browse estimates + Stage 2 for uncached random suffixes), **Fast** (browse + cached suffixes only, ~1–2s, zero Stage 2 queries), and **Exact** (full Stage 2 exact buyout & `auctionID` lookup for all surviving items).
  - **Uncapped Scan Depth (`Depth`):** Defaults to **All** (no hidden 80-item cutoff; optional `200` / `80` caps available) with live cache & cap telemetry in the status bar and `/fau debug`.
  - **Server-Side Slot Filtering & Stage 1 Budget/Wallet Early-Stop:** Selecting a specific slot passes exact `Enum.InventoryType` class/subclass/slot filters to `SendBrowseQuery`, and Stage 1 stops paginating as soon as price-sorted listings exceed your **Max Gold** budget (or wallet when **Can Afford** is enabled).
  - **FLB Pre-Pruning, Downgrade/Ignore Skipping & Parallel Prefetch:** Skips non-gear, unwearable, ignored, and (in `Exact` mode) non-suffix or cached-suffix downgrade items before Stage 2 while keeping uncached wearable random-suffix items. Prefetches Stage 1 item metadata in parallel, warms `SuffixCache` from passive replicate snapshots, emits the first upgrade immediately, and uses faster `0.25s` throttle recovery.
  - **Persistent Random-Suffix Cache:** Resolved Classic-style random-suffix links (`itemSuffix ~= 0`) are stored persistently in `ForeverAuctionUpgradesDB.suffixCache` across `/reload` and logins (up to 3,000 entries; clear anytime with `/fau clearcache`) so repeat scans score them instantly with zero extra server requests.
  - **Progressive Streaming Results:** Upgrades render immediately after Stage 1 completes and stream into the table live while Stage 2 inspects remaining suffixes.
  - **Wish List Scan:** Dedicated scan mode using `FLB.GetWishList()` (API v6+) to check only items on your Forever Leveling BiS wish list.
- **Clickable Dropdown List Filters (Native Arrow Controls):**
  - **2-Column Slot Dropdown List:** Pick any of the 18 equipment/weapon slots in one click from a compact 2-column popup list.
  - **Spec Line, Quality, Look-Ahead, Mode & Depth Menus:** Switch between Main & Off-Spec lines (`FLB.GetSpecLines()`), Minimum Quality (Uncommon / Rare / Epic), Look-Ahead (`+0 / +3 / +5 / +10` levels via `later = true`), Scan Mode, and Depth from clean dropdown menus.
- **Smart Filtering & Deduplication:** Filter by **Max Gold** budget, **Auto-Level** range, **Minimum Upgrade Gain**, weapon/armor toggles, and per-item deduplication.
- **Three Ranking Modes:**
  - **Cheapest (`PRICE`):** Lowest buyout price first.
  - **Best Value (`VALUE`):** Lowest gold per upgrade point (`costPerGain` / *GR más barato*).
  - **Biggest Gain (`GAIN`):** Highest raw upgrade score increase first.
- **Vendor-Cheaper Warnings & Wish List Starring:** Flags auctions priced higher than an NPC vendor (`FLB.GetSources()`) with an orange `!` badge and tooltip warning, and highlights Wish List items with a gold `*` badge.
- **Safe, Confirmation-Gated Purchasing:** Clicking a row focuses it in the Auction House (ascending Buyout/Price sort) and resolves exact buyout/auction details if estimated. Purchasing **always** requires an explicit click on Blizzard's confirmation dialog (`StaticPopupDialogs`) before `PurchaseFlow.lua` calls `C_AuctionHouse.PlaceBid`—never automated.
- **Live Re-Scoring & Header Telemetry:** Subscribes to `FLB.OnChanged` and `FLB.OnWishListChanged` via `ItemIntel.lua` to re-evaluate cached scan results immediately without rescanning, and displays cached `% BiS` / Hit / Expertise / Defense telemetry in the header.
- **Simplified Everyday-First Toolbar & Collapsible Drawer (`UI.lua`):** Shows a compact 2-row toolbar (`Slot`, `Max Gold`, `Ahead`, `Spec`, `Scan Upgrades`, `Wish List`, `Cancel`, `Can Afford`) above a dedicated status strip by default, freeing ~86px for extra result rows. Click **`More +`** / **`Less -`** to toggle the advanced drawer (`Auto Lvl`, `Min`/`Max`, `Quality`, `Dedupe`, `Mode`, `Depth`, `Min Gain`, `Multi-Spec`, `Presets`, `Sort`, `Send to Auctionator`); `Spec` and `Multi-Spec` auto-hide on single-spec characters.
- **Upgrade Basket, Quick Presets & Ignore/Snooze:** Greedy multi-slot budget planner (`B` marker + `/fau basket`), Quick Filter Presets (`default`, `cheap`, `bis5`, `weapons`, `armor`), per-character ignore (`Right-Click`) / session snooze (`Shift+Right-Click`), wallet affordability dimming + `Can Afford` toggle, `Multi-Spec` breakdown, clickable column headers (active sort highlighted in gold) with visible `Lvl` column, `Shift-Click` chat link / `Ctrl-Click` dress-up, rich source/rep-safe tooltips, stale-filter hints, and session price deltas.
- **Optional Auctionator Soft Integration:** When Auctionator is installed (`Auctionator.API.v1`), displays `vs Market` deal deltas/age in tooltips, opportunistically reads fresh full-scan replicate snapshots (never triggering `ReplicateItems()` cooldowns), and enables a `Send to Auctionator` Shopping export button. Zero hard dependency.

---

## Installation

1. Install **Forever Leveling BiS** first (CurseForge Project ID `1719370`, or from [GitHub Releases](https://github.com/thunder426/ForeverLevelingBiS-releases)) into `_forever_/Interface/AddOns/ForeverLevelingBiS`.
2. Install **Forever Auction Upgrades** using one of these methods:
   - **CurseForge App:** Search for `Forever Auction Upgrades` (under the WoW: Forever flavor) and click Install.
   - **WowUp:** Click **Install from URL** and paste:
     ```text
     https://github.com/Alevagre7/forever-auction-gear-upgrade
     ```
     (Powered by GitHub Releases + `release.json`.)
   - **Manual:** Download the latest release `.zip` from [GitHub Releases](https://github.com/Alevagre7/forever-auction-gear-upgrade/releases) and extract the `ForeverAuctionUpgrades` folder into:
     ```text
     <World of Warcraft>/_forever_/Interface/AddOns/ForeverAuctionUpgrades
     ```
     Verify that `ForeverAuctionUpgrades.toc` sits directly inside that folder (`_forever_/Interface/AddOns/ForeverAuctionUpgrades/ForeverAuctionUpgrades.toc`).

---

## Slash Commands

Both `/fau` and `/foreverah` are supported:

| Command | Description |
| :--- | :--- |
| `/fau` or `/fau toggle` | Show or hide the Forever Auction Upgrades panel |
| `/fau scan` | Start an Auction House upgrade scan (requires the AH to be open) |
| `/fau wishlist` | Scan only items on your Forever Leveling BiS wish list (API v6+) |
| `/fau minimap` | Show or hide the minimap launcher icon (`LibDBIcon-1.0`) |
| `/fau clearcache` | Clear the persistent random-suffix link cache (`ForeverAuctionUpgradesDB.suffixCache`) |
| `/fau clearignore [session]` | Clear per-character ignored items (or session-only snoozed items with `session`) |
| `/fau basket` | Print the current Upgrade Basket plan (top non-conflicting picks within budget) |
| `/fau presets [key]` | List Quick Filter Presets or apply one (`default`, `cheap`, `bis5`, `weapons`, `armor`) |
| `/fau reset` | Reset all filter and sort options back to defaults |
| `/fau debug` | Print diagnostic info (addon version, FLB API version, spec, `scanMode`, `detailLimit`, and latest scan telemetry) |
| `/fau help` | Display available slash commands in chat |

---

## Local Development & Testing

See [CONTRIBUTING.md](CONTRIBUTING.md) for full contributor guidelines and coding standards.

### 1. Prerequisites
Ensure `ForeverLevelingBiS` (v1.19.0+ / API v8 recommended) is installed in `<WoW>/_forever_/Interface/AddOns/ForeverLevelingBiS`.

### 2. Link the Addon Locally

**Linux / macOS / WSL (symlink):**
```bash
./scripts/install-local.sh "/path/to/World of Warcraft"
# Or set WOW_PATH and omit the argument:
WOW_PATH="/path/to/World of Warcraft" ./scripts/install-local.sh
# Uninstall the symlink later:
./scripts/install-local.sh --uninstall "/path/to/World of Warcraft"
```

**Windows PowerShell (directory junction, no Administrator required):**
```powershell
.\scripts\install-local.ps1 -WowPath "C:\Program Files (x86)\World of Warcraft"
# Or let the script auto-detect common Windows install paths:
.\scripts\install-local.ps1
# Uninstall the junction later:
.\scripts\install-local.ps1 -Uninstall
```

### 3. In-Game Debugging Workflow
- Enable Lua error display:
  ```text
  /console scriptErrors 1
  ```
- Install **BugGrabber** + **BugSack** to capture full stack traces cleanly without missing load-time errors.
- Reload UI after editing `.lua` files (no client restart needed unless adding new files to `.toc`):
  ```text
  /reload
  ```
- Inspect frame anchors/layering and Blizzard AH events live:
  ```text
  /fstack
  /etrace
  ```
- **SavedVariables Paths:**
  - Account-wide (`ForeverAuctionUpgradesDB`):
    ```text
    <WoW>/_forever_/WTF/Account/<ACCOUNT>/SavedVariables/ForeverAuctionUpgrades.lua
    ```
  - Per-character (`ForeverAuctionUpgradesCharDB`):
    ```text
    <WoW>/_forever_/WTF/Account/<ACCOUNT>/<REALM>/<CHARACTER>/SavedVariables/ForeverAuctionUpgrades.lua
    ```

### 4. Quick In-Game `ForeverLevelingBiS_API` Verification
Run this in chat to verify that `ForeverLevelingBiS_API` is loaded and inspect your active spec lines and wish list:
```lua
/run local f=ForeverLevelingBiS_API; if not f then print("FLB API missing!") else local s,u,c=f.GetSpec(); print("FLB v"..tostring(f.version), c, s, u, "lines="..#(f.GetSpecLines() or {}), "wl="..(f.GetWishList and #(f.GetWishList() or {}) or "n/a")) end
```

### 5. Automated Tests
Run the headless Lua 5.1 static, contract, asset, and behavioral test suite (Python 3 only, zero pip dependencies):
```bash
PYTHONDONTWRITEBYTECODE=1 python3 tests/test_addon.py
```

---

## CI & Publishing Workflow (GitHub Actions, CurseForge & WowUp)

### Continuous Integration (`.github/workflows/ci.yml`)
Every push to `main` and every pull request automatically runs `PYTHONDONTWRITEBYTECODE=1 python3 tests/test_addon.py` on `ubuntu-latest` to validate Lua 5.1 syntax, zero stray globals, cross-module contracts, safe purchase invariants, `.tga`/`.png` artwork headers, and all behavioral tests.

### Automated Releases (`.github/workflows/release.yml` + `.pkgmeta`)
Packaging and publishing are automated via `.pkgmeta` and `.github/workflows/release.yml` using [`BigWigsMods/packager@v2`](https://github.com/BigWigsMods/packager). Every `v*` tag runs the full pre-release test suite before building or publishing so broken tags can never ship.

#### 1. One-Time CurseForge Onboarding
1. Sign in to the [CurseForge Authors Console](https://authors.curseforge.com/) and create a new **World of Warcraft** addon project for **Forever Auction Upgrades**.
2. Upload [`assets/curseforge-logo.png`](assets/curseforge-logo.png) (`400x400`) as the CurseForge project logo (and optionally [`assets/banner.png`](assets/banner.png) in your project description).
3. In your CurseForge project's **Relations / Dependencies** settings, link **Forever Leveling BiS** (CurseForge Project ID **`1719370`**) as a required dependency.
4. Copy your new CurseForge Project ID into `ForeverAuctionUpgrades/ForeverAuctionUpgrades.toc` (already configured as `1882999` for the official project):
   ```ini
   ## X-Curse-Project-ID: 1882999
   ```
5. Generate a CurseForge API token in your CurseForge author settings and add it to your GitHub repository:
   - **GitHub Repo → Settings → Secrets and variables → Actions → New repository secret**
   - Name: `CF_API_KEY`
   - Value: your CurseForge API token

*(If `CF_API_KEY` is not yet configured, pushing a `v*` tag still publishes a full GitHub Release with the `.zip` archive and `release.json` for WowUp.)*

#### 2. How Packaging Works (`.pkgmeta`)
Because the addon source lives inside the `ForeverAuctionUpgrades/` subdirectory of this repository, `.pkgmeta` sets:
- `package-as: ForeverAuctionUpgrades`
- `move-folders:` mapping `ForeverAuctionUpgrades/ForeverAuctionUpgrades: ForeverAuctionUpgrades`
- `ignore:` excluding `README.md`, `CHANGELOG.md`, `CONTRIBUTING.md`, `GLOSSARY.md`, `docs`, `assets`, `scripts`, `tests`, `.github`, and `.gitignore` (while packaging `ForeverAuctionUpgrades/Libs/`, `ForeverAuctionUpgrades/Media/*.tga`, `Minimap.lua`, and copying `LICENSE` into the release zip)

This guarantees the published `.zip` archive extracts cleanly as `ForeverAuctionUpgrades/ForeverAuctionUpgrades.toc` at the zip root with no development files included.

#### 3. Cutting a Release
Push a version tag matching `v*`:
```bash
git tag v0.1.0
git push origin v0.1.0
```
GitHub Actions (`.github/workflows/release.yml`) will automatically:
1. Checkout full git history (`fetch-depth: 0`) for changelog generation.
2. Run `PYTHONDONTWRITEBYTECODE=1 python3 tests/test_addon.py` as a pre-release gate.
3. Build the release `.zip` with `BigWigsMods/packager@v2`.
4. Create a GitHub Release containing the `.zip` and a `release.json` metadata manifest (enabling WowUp **Install from URL**).
5. Upload the release package to CurseForge when `CF_API_KEY` and `## X-Curse-Project-ID:` are configured.

---

## Forever Leveling BiS API Attribution & License Notice

- **This addon (`ForeverAuctionUpgrades`)** is open-source software licensed under the **MIT License** — see [`LICENSE`](LICENSE) (`Copyright (c) 2026 Alevagre7`).
- **Forever Leveling BiS** is © Thunder (*All Rights Reserved*) and is an independent required addon distributed separately:
  - Public API documentation: [`thunder426/ForeverLevelingBiS-API`](https://github.com/thunder426/ForeverLevelingBiS-API)
  - Official releases: [`thunder426/ForeverLevelingBiS-releases`](https://github.com/thunder426/ForeverLevelingBiS-releases)
  - CurseForge: [Project #1719370](https://www.curseforge.com/wow/addons/forever-leveling-bis)
- `ForeverAuctionUpgrades` integrates strictly at runtime through the documented public global table `ForeverLevelingBiS_API` (v4–v8), calling only:
  - `GetSpec`
  - `GetSpecLines`
  - `GetGain`
  - `ScoreItem`
  - `GetSources`
  - `GetWishList`
  - `OnChanged`
  - `OnWishListChanged`
  - `UPGRADE_GAIN`
- **Zero** stat weights, scoring formulas, item databases, or source code from Forever Leveling BiS are copied or bundled in this repository.
- Standard open-source / public-domain World of Warcraft libraries (`LibStub`, `CallbackHandler-1.0`, `LibDataBroker-1.1`, `LibDBIcon-1.0`) are vendored from their official upstream repositories under `ForeverAuctionUpgrades/Libs/` solely to provide standard minimap button integration (including **EllesmereUI** compatibility).

---

## Project Structure

```text
.
├── .github/workflows/
│   ├── ci.yml                      # Automated test suite on pushes to main & PRs
│   └── release.yml                 # Pre-release tests + BigWigsMods/packager@v2 release pipeline
├── .gitignore
├── .pkgmeta                        # CurseForge / packager layout & ignore rules
├── CHANGELOG.md                    # Release history
├── CONTRIBUTING.md                 # Local dev setup, coding standards & PR guide
├── GLOSSARY.md                     # Domain & design vocabulary (excluded from release zip)
├── LICENSE                         # MIT License (Copyright (c) 2026 Alevagre7)
├── README.md
├── docs/adr/                       # Architecture decision records (excluded from release zip)
│   ├── 0001-confirmation-gated-purchasing.md
│   ├── 0002-runtime-only-flb-api.md
│   └── 0003-side-docked-panel.md
├── assets/                         # GitHub / CurseForge branding & screenshots (excluded from release zip)
│   ├── banner.png                  # 1280x720 hero banner
│   ├── curseforge-logo.png         # 400x400 CurseForge project logo
│   ├── emblem.png                  # 256x256 compact emblem
│   └── screenshots/                # In-game UI screenshots for README & CurseForge gallery
│       ├── ah-docked.jpg
│       ├── panel-compact.jpg
│       ├── panel-advanced.jpg
│       └── ah-reopen-button.jpg
├── scripts/
│   ├── install-local.sh            # Linux/macOS/WSL symlink helper
│   └── install-local.ps1           # Windows directory junction helper
├── ForeverAuctionUpgrades/
│   ├── Libs/                       # Vendored standard WoW minimap/broker libraries
│   │   ├── LibStub/LibStub.lua
│   │   ├── CallbackHandler-1.0/CallbackHandler-1.0.lua
│   │   ├── LibDataBroker-1.1/LibDataBroker-1.1.lua
│   │   └── LibDBIcon-1.0/LibDBIcon-1.0.lua
│   ├── Media/
│   │   ├── Icon.tga                # 128x128 uncompressed 32-bit RGBA in-game icon
│   │   └── Emblem.tga              # 64x64 uncompressed 32-bit RGBA compact emblem
│   ├── ForeverAuctionUpgrades.toc  # Interface: 16001, OptionalDeps: ForeverLevelingBiS
│   ├── Core.lua                    # Options, SavedVariables, presets, ignore/snapshots, /fau
│   ├── SuffixCache.lua             # Persistent LRU random-suffix link cache (injected table)
│   ├── ItemIntel.lua               # Runtime-only ForeverLevelingBiS_API v4–v8 adapter & caches
│   ├── Character.lua               # Class armor/weapon/slot rules & server-side filters
│   ├── Evaluator.lua               # Scoring, epoch memoization, Upgrade Basket, market deltas
│   ├── PurchaseFlow.lua            # Exact-listing resolution, AH focus, popup-gated PlaceBid
│   ├── Scanner.lua                 # 2-stage throttled scanner, replicate reuse, WL summary
│   ├── Session.lua                 # Headless scan/eval session state, alerts, Auctionator export
│   ├── Minimap.lua                 # Pure LibDataBroker-1.1 + LibDBIcon-1.0 adapter
│   └── UI.lua                      # Side-docked panel, FilterMenu, smart docking, rich tooltips
└── tests/                          # Automated Lua 5.1 static, asset & behavioral test suite
```
