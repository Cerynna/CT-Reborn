# CT-Reborn

Floating combat text for **World of Warcraft: Mists of Pandaria Classic** (5.5.x).
A spiritual successor to xCT+, rewritten from scratch with **no external
dependencies** — no Ace3, no embedded libraries.

## Commands

| Command | Effect |
| --- | --- |
| `/ctr` | open the options panel |
| `/ctr lock` | lock / unlock the frames (drag to move, corner grip to resize) |
| `/ctr test` | send sample text to every frame |
| `/ctr cvars` | restore Blizzard's own floating combat text |
| `/ctr reset` | restore all settings to their defaults |

While unlocked, each frame shows its outline and name, and sample text scrolls
every two seconds so you can see what you are aiming at. Frames always start
locked when you log in — an unlocked frame captures the mouse, and a forgotten
one would silently swallow clicks over a third of the screen.

## The six frames

| Frame | Content |
| --- | --- |
| **Outgoing** | your non-critical damage and healing |
| **Critical hits** | your crits, in a larger font |
| **Incoming** | damage taken, healing received, misses, absorbs |
| **Resources** | mana / rage / energy / combo points, and spell procs |
| **General** | buffs and debuffs, interrupts, dispels, killing blows, combat state, low health, XP, reputation, honor |
| **Loot** | items picked up, money, currencies |

Disable the **Critical hits** frame and crits fall back into **Outgoing**,
wrapped in the crit format (`*1234*` by default).

## Notable settings

- **Merge repeated hits** — hits from the same spell inside a window (0.4 s by
  default) are summed and shown as `12.3K x3`. This is what keeps multi-target
  spells and DoT ticks from drowning everything else.
- **Abbreviation** — above 10,000, numbers render as `12.3K` / `1.2M` / `3.4G`.
- **Color by spell school** — fire orange, frost cyan, shadow purple, and so on.
- **Thresholds** — hide damage or healing below a value.
- **Hide Blizzard's floating combat text** — turns off the `floatingCombatText*`
  CVars at login. Your original values are saved and written back when you log
  out, so uninstalling CT-Reborn leaves your client exactly as it was. `/ctr cvars`
  restores them at any time.

Buffs and debuffs are **off by default** in the General frame: in a 25-man raid
they bury every other line.

## Languages

The interface is English, with French included. Every user-facing string goes
through a key lookup:

```lua
local L = setmetatable({}, { __index = function(_, k) return k end })
```

Keys are the English text itself, so an untranslated key degrades to English
rather than to a blank line. To add a language, copy the `frFR` block in
`Locale.lua` and translate the right-hand side. Pull requests welcome.

## Files

```
Core.lua      namespace, defaults, localization, formatting, event bus, /ctr
Locale.lua    translations (frFR)
Frames.lua    ScrollingMessageFrame creation, positioning, locking
Combat.lua    COMBAT_LOG_EVENT_UNFILTERED: damage, healing, misses, resources, auras
Events.lua    loot, money, XP, reputation, honor, combat state, procs
Options.lua   configuration panel (hand-rolled widgets)
```

## Building

Releases are produced by [BigWigsMods/packager](https://github.com/BigWigsMods/packager):
push a tag and GitHub Actions builds the zip and uploads it to Wago Addons.
`.pkgmeta` describes the build, `.github/workflows/release.yml` runs it.

## License

MIT — see [LICENSE](LICENSE).
