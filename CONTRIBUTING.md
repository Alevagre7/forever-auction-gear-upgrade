# Contributing to Forever Auction Upgrades

Thank you for your interest in contributing to **Forever Auction Upgrades**!

## Local Development Setup

1. **Install Forever Leveling BiS** into `<World of Warcraft>/_forever_/Interface/AddOns/ForeverLevelingBiS` (CurseForge Project ID `1719370`, or [GitHub Releases](https://github.com/thunder426/ForeverLevelingBiS-releases)).
2. **Fork and clone** this repository:
   ```bash
   git clone https://github.com/Alevagre7/forever-auction-gear-upgrade.git
   cd forever-auction-gear-upgrade
   ```
3. **Link the addon into your WoW: Forever client:**
   - **Linux / macOS / WSL (symlink):**
     ```bash
     ./scripts/install-local.sh "/path/to/World of Warcraft"
     ```
   - **Windows PowerShell (directory junction, no Administrator required):**
     ```powershell
     .\scripts\install-local.ps1 -WowPath "C:\Program Files (x86)\World of Warcraft"
     ```
4. **Test in-game:**
   - Run `/console scriptErrors 1` and consider installing `BugGrabber` + `BugSack`.
   - After editing `.lua` files, run `/reload` in-game to pick up your changes immediately.

## Running Automated Tests

Before opening a pull request, run the full static, contract, asset, and behavioral test suite (requires only Python 3, zero `pip` packages):

```bash
PYTHONDONTWRITEBYTECODE=1 python3 tests/test_addon.py
```

If you have native Lua 5.1 / LuaJIT installed, you can also run `tests/run_tests.lua` directly.

## Coding Standards & Safety Rules

- **Strict Lua 5.1 compatibility:** World of Warcraft runs a Lua 5.1-based runtime. Avoid Lua 5.2+ syntax (e.g., `goto`, bitwise operators, `table.unpack` without fallback, `_ENV`).
- **Zero stray globals:** Keep all helpers, tables, and variables `local`, sharing cross-file state through the addon namespace (`local _, NS = ...`). Only intentional WoW globals (`ForeverAuctionUpgradesDB`, `ForeverAuctionUpgradesCharDB`, `SLASH_FOREVERAUCTIONUPGRADES1/2`, `ForeverAuctionUpgrades_OnAddonCompartmentClick`) are allowed—enforced automatically by `tests/test_addon.py`.
- **Safe purchasing invariant:** Never automate Auction House purchases. `C_AuctionHouse.PlaceBid` must **only** be called inside a Blizzard `StaticPopupDialogs` confirmation `OnAccept` handler triggered by a direct user hardware click.
- **No copied Forever Leveling BiS data:** Never copy stat weights, scoring formulas, item tables, or source code from `ForeverLevelingBiS` (which is *All Rights Reserved*). Only call its documented public runtime API (`ForeverLevelingBiS_API`).
- **Never pass `carried = true` for auctions:** `FLB.GetGain` for Auction House items must never set `carried = true`.

## Submitting a Pull Request

1. Create a feature branch from `main`:
   ```bash
   git checkout -b feat/my-improvement
   ```
2. Make focused changes and add or update tests in `tests/run_tests.lua` / `tests/test_addon.py` as appropriate.
3. Verify `PYTHONDONTWRITEBYTECODE=1 python3 tests/test_addon.py` passes with zero errors and no stray bytecode/temp files.
4. Open a pull request against `main` describing what changed, why, and how you tested it (both headless tests and in-game if applicable). GitHub Actions CI will automatically run the test suite on your PR.
