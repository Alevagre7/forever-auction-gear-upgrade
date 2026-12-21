# Side-Docked Companion Panel

The main window docks beside Blizzard's `AuctionHouseFrame` (with smart viewport clamping and a compact docked reopen button when closed at the Auction House) rather than injecting a native tab into the Auction House tab bar. Native AH tab injection is fragile across client updates and frequently collides with Auctionator, TSM, and other Auction House replacement addons.

## Considered Options

- **Native AH tab injection**: Feels integrated on a vanilla UI, but competes for tab space, risks taint or layout breakage alongside Auctionator/TSM, and hides the Blizzard Buy/Browse pane while browsing upgrades.
- **Side-docked panel + reopen button (chosen)**: Keeps the Blizzard Auction House visible for focusing and confirming purchases, coexists cleanly with Auctionator and TSM, and remains reachable via the docked reopen button, minimap icon, Addon Compartment, and `/fau`.

## Consequences

- Panel layout must account for viewport bounds and `AuctionHouseFrame` height/width so the panel stays on-screen on smaller displays.
- Integrating `LibAHTab-1.0` remains a future option to revisit if narrow-screen users specifically ask for a tabbed layout.
