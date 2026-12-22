# Forever Auction Upgrades

An Auction House companion addon for World of Warcraft: Forever that evaluates live listings as potential gear upgrades at runtime via Forever Leveling BiS.

## Domain Language

**Upgrade Candidate**:
An Auction House gear listing evaluated against a **Spec Line** as a potential improvement over the player's equipped item. It carries a buyout price, upgrade gain, gold-per-gain value, and optional status flags such as vendor-cheaper or **Wish List** membership.
_Avoid_: Result row, auction hit, deal

**Spec Line**:
One of the character's role or build tracks (such as a main spec or off-spec) provided by Forever Leveling BiS, against which every **Upgrade Candidate** is scored.
_Avoid_: Spec preset, talent profile, build

**Look-Ahead**:
A level offset (`+0`, `+3`, `+5`, or `+10`) that evaluates an **Upgrade Candidate** as if the character could equip it at that future level.
_Avoid_: Level buffer, future mode

**Scan Mode**:
The speed-versus-exactness policy controlling whether a scan stops at browse estimates (`Fast`), resolves only uncached random-suffix listings (`Balanced`), or resolves exact buyouts and auction identifiers for every surviving item (`Exact`).
_Avoid_: Scan profile, query tier

**Scan Depth**:
The upper bound (`All`, `200`, or `80`) on how many surviving items advance to Stage 2 detail inspection during a single scan.
_Avoid_: Result cap, page limit

**Suffix Cache**:
The persistent lookup table of resolved Classic-style random-suffix item links retained across reloads and logins so repeat scans avoid redundant Auction House queries.
_Avoid_: Item cache, link table

**Wish List**:
The player's tracked set of desired items supplied by Forever Leveling BiS, which can be starred in results or scanned directly on its own.
_Avoid_: Watchlist, favorites

**Upgrade Basket**:
A player-curated set of **Upgrade Candidates** across distinct equipment slots used to plan purchases and total gold spend within a budget.
_Avoid_: Cart, shopping queue, bundle

**Panel Visibility**:
The persisted state governing whether the companion panel is shown or hidden beside the Auction House across the docked reopen button, minimap icon, Addon Compartment, and slash commands.
_Avoid_: Open flag, window state

## Design Vocabulary

Shared terms from the codebase-design discipline. Use these exact words rather than substituting *component*, *service*, *unit*, *API*, *signature*, *boundary*, or *wrapper*.

**Module**:
Anything with an **interface** and an **implementation**—deliberately scale-agnostic (a function, file, package, or slice).
_Avoid_: Unit, component, service

**Interface**:
Everything a caller must know to use a **module** correctly: type signature, invariants, ordering constraints, error modes, required configuration, and performance characteristics.
_Avoid_: API, signature

**Implementation**:
What lives inside a **module**—its body of code. Distinct from **adapter** (use *adapter* when the **seam** is the topic).

**Depth**:
**Leverage** at the **interface**: the amount of behavior a caller or test can exercise per unit of **interface** it must learn.

**Deep**:
A **module** whose small **interface** hides substantial behavior.

**Shallow**:
A **module** whose **interface** is nearly as complex as its **implementation**.

**Seam**:
A place where behavior can vary without editing at that place; the location at which a **module**'s **interface** lives.
_Avoid_: Boundary

**Adapter**:
A concrete thing that sits at a **seam** and satisfies its **interface**—describes role, not substance.

**Leverage**:
What callers gain from **depth**: more capability per unit of **interface** learned, paying back across call sites and tests.

**Locality**:
What maintainers gain from **depth**: change, bugs, knowledge, and verification concentrate in one place rather than spreading across callers.
