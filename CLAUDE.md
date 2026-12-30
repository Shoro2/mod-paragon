# mod-paragon

> **Internal docs live in the vault, not here** (rule since 2026-10-18: this public repo keeps only
> README.md with the general info and installation, this CLAUDE.md, the license and the code).
> Index, data structure, functions, log and todo: share-public `docs/World of Warcraft/module-repos/mod-paragon/`
> (local checkout `C:\Users\Anwender\Documents\GitHub\share-public`). Update them there,
> in a vault worktree, in the same session as the code change.

> Read [`INDEX.md`](https://github.com/Shoro2/share-public/blob/main/docs/World%20of%20Warcraft/module-repos/mod-paragon/00-index.md) first. Mechanics & hooks: [`functions.md`](https://github.com/Shoro2/share-public/blob/main/docs/World%20of%20Warcraft/module-repos/mod-paragon/functions.md). Folder layout: [`data_structure.md`](https://github.com/Shoro2/share-public/blob/main/docs/World%20of%20Warcraft/module-repos/mod-paragon/data_structure.md). Open items: [`todo.md`](https://github.com/Shoro2/share-public/blob/main/docs/World%20of%20Warcraft/module-repos/mod-paragon/todo.md). Commit trail: [`log.md`](https://github.com/Shoro2/share-public/blob/main/docs/World%20of%20Warcraft/module-repos/mod-paragon/log.md).

## What is the module?

AzerothCore module for **WoW 3.3.5a (WotLK)**. Implements a **post-level-80 progression system** ("Paragon"): characters that reached the regular WotLK level cap collect additional experience points from creature kills, quests, and bosses, and receive 5 points per Paragon level to distribute across 17 stats (Strength, Intellect, Agility, Spirit, Stamina, Haste, ArmorPen, SpellPower, Crit, MountSpeed, ManaRegen, Hit, Block, Expertise, Parry, Dodge, **LifeLeech**).

**Account-wide**: level + XP shared across all characters of the account.
**Per character**: the stat distribution — every character picks its own focus.

## Role in the overall project

```
Player Kill / Quest Complete
       │
       ▼ XP gain (mod-paragon)
       │
       ▼ Level-up → 5 unspent_points → Player allocates via UI
       │
       ▼ character_paragon_points → direct core stat modifiers (C++) on player
       │
       ▼ value is read by mod-paragon-itemgen
                 (scales item bonus stats: amount = ceil(level × scaling × quality))
```

mod-paragon is the **foundation** for mod-paragon-itemgen. Without mod-paragon a character has no Paragon level → mod-paragon-itemgen would not apply bonus stats (`MinParagonLevel` check).

## Custom data

| Type | Entry | Note |
|-----|--------|-----------|
| **DB table (acore_characters)** | `character_paragon` | Account level/XP (PK `accountID`, `level`, `xp` counts **down** to 0) |
| | `character_paragon_points` | Per-character stat allocation (`unspent_points` + 17 stat columns) |
| **Custom spells** | 100000 (level marker / "has paragon" flag) | see [`share-public/docs/World of Warcraft/06-custom-ids.md`](https://github.com/Shoro2/share-public/blob/main/docs/World%20of%20Warcraft/06-custom-ids.md) |
| | 100028 (reapply trigger), 100029 (mount-speed aura) | server-side; stats are applied via direct core APIs, not auras |
| | 100001-100027 (legacy) | no longer applied; small spells live in binary `Spell.dbc`, kept reserved |
| **Custom NPC** | `npc_paragon` (entry **900100**) | Gossip menu for info / reset |
| **AIO handler names** | `PARAGON_SERVER` / `PARAGON_CLIENT` (stat window); `PARAGON_NAMES` (both sides: the level behind player names, `Paragon_Names_*.lua`) | Details: [`functions.md`](https://github.com/Shoro2/share-public/blob/main/docs/World%20of%20Warcraft/module-repos/mod-paragon/functions.md#aio-handler) |
| **Slash commands** | `/paragon` (client, AIO) | opens the window; so do NPC 900100 and the FL command hub (`/fl`, whose button holds the ESC menu's top slot since 2026-10-31) |
| **Custom items** | none — Paragon points are a **DB value** (`unspent_points`), not an item |

## XP sources (top level)

| Encounter type | XP |
|---------------|----|
| Regular/dungeon elite | 1 |
| Heroic dungeon elite | 2 |
| Dungeon boss | 3 |
| Heroic dungeon boss | 5 |
| Raid boss | 10 |
| World boss | 20 |
| Daily/weekly quest | 3 |
| Heroic world: creature / elite / rare / world boss / quest | 10 / 40 / 150 / 500 / 500 |

Group kills give XP to all group members on the same map. Level formula: `100 × 1.1^(level-1)` XP, counts **down** to 0.

## Configuration (top level)

`conf/mod_paragon.conf.dist` — ~30 options:

- Master toggle: `Paragon.Enable`
- Level cap: `Paragon.MaxLevel` (default **666**, 0 = unlimited)
- Spell IDs: `Paragon.IdLevel` (level marker), `Paragon.MountSpeedSpellId`
- Max points per stat: `Paragon.MaxStr`, `Paragon.MaxInt`, … (default **666** each, Life Leech **100** = 10 %, 0 = unlimited)
- XP rewards: `Paragon.XPElite`, `Paragon.XPRaidBoss`, …
- LifeLeech %: `Paragon.LifeLeechPct = 0.1` (% healed per point)

Full list with defaults: [`functions.md`](https://github.com/Shoro2/share-public/blob/main/docs/World%20of%20Warcraft/module-repos/mod-paragon/functions.md#configuration).

## What this module does **not** do

- **no** item enchanting → that's the standalone `mod-paragon-itemgen`
- **no** talents / specs → Paragon stats are pure numeric bonuses
- **no** PvP toggle (stats apply in PvP just like in PvE)
- **no** anti-farm protection (see [`todo.md`](https://github.com/Shoro2/share-public/blob/main/docs/World%20of%20Warcraft/module-repos/mod-paragon/todo.md))

## Architecture notes

- **C++ is the single source of truth for stat application.** Each stat is applied **once with its full value** via the core stat APIs — `HandleStatFlatModifier` (primary stats), `ApplyRatingMod` (combat ratings), `ApplySpellPowerBonus`, `ApplyManaRegenBonus`, and a single non-stacking aura for Mount Speed (spell 100029). No stacking auras → the uint8 255 stack ceiling never applies. Effect amounts are `int32`, so 666 × per-point fits trivially.
- **Deterministic reapply.** On login, stats are re-derived from `character_paragon_points` and diffed against a per-player applied snapshot (idempotent). Direct modifiers persist for the whole session (they survive map change, death, item equip, and `.reset stats`), so nothing decays. Lua/AIO only validates input + writes the DB, then casts the hidden reapply-trigger spell (100028) whose C++ SpellScript re-applies the stats.
- **Self-healing reconcile (2026-07-19).** The same DB reconcile also runs on every map change and resurrect (cheap PK SELECT, no-op diff when nothing drifted), and every reconcile first purges the legacy stacking auras. This makes the module immune to snapshot-vs-DB drift — e.g. a stale pre-redesign Lua deployment that stacks legacy auras and never casts 100028 (root cause of the 2026-07 "stats/Life Leech vanish after wipes/teleports" report). **Deploy contract:** `lua_scripts/Paragon_System/` must always match `Paragon_System_LUA/`.
- **All paragon auras are hidden.** The level marker 100000 carries `PASSIVE|DO_NOT_DISPLAY` (patched into server + client Spell.dbc via `ForgottenLand2.0/scripts/35_hide_paragon_marker_dbc.py`); passive auras are never sent to the client, so no paragon buff icon appears. 100028/100029 carry `DO_NOT_DISPLAY` + corrected death-persist bits in `spell_dbc` (`fix_paragon_spell_attributes.sql`).
- **Relog fix**: the old design used non-passive auras, which the core saved to `character_aura` and reloaded with stale/255-capped stacks — that was the root of the relog/decay bug. The new design stores nothing aura-side for stats, so there is nothing to lose.
- **LifeLeech**: heals `Paragon.LifeLeechPct`% of damage dealt per point. The value is read from the in-memory snapshot in `ParagonLifeLeech::OnDamage` (no aura). Works through pets/totems via `Unit::GetCharmerOrOwnerPlayerOrPlayerItself()`.
- **Level > 255**: the marker aura 100000 caps at 255 (uint8). Use `GetParagonLevel(Player*)` for the true level (up to `MaxLevel`); other modules must not read the level via `GetAuraCount(100000)`.

## License

GPL v2.
