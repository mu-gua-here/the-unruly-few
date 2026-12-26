# The Unruly Few

A low-poly society simulator built in Godot 4. Begin with five fellow tribespeople and guide them as they gather, build, and organise themselves into a civilisation.

Play it in your browser or download it: https://mu-gua-here.itch.io/the-unruly-few

## About

You play a character in the world, not a cursor in the sky. Walk up to trees, cut them down, grab fruit, and work alongside your citizens. Each citizen has their own name, health, energy and happiness, and you can assign them jobs such as cutting trees, gathering fruit, hauling logs and building.

What your people gather goes to the stockpiles. Trees yield logs, and food and hay are stored as physical resources too. Planned construction waits for assigned citizens to carry those resources from the stockpile to the site before building begins.

## Goal

The long-term goal is a society that changes as it grows, with you shaping the rules instead of micromanaging every task.

- **Policy editor**: write laws in a "Legal Mad Libs" style, such as `WHEN [Age] > [12] THEN [Assign] [Forager]`, with a live preview of the population impact and cost. You reach it through a centrepiece in your settlement or with `Tab`.
- **Research & progression**: unlock new buildings and mechanics as your society gains insight.
- **Saving**: persist your progress across sessions in offline play.
- **Online play**: multiplayer lobbies powered by GD-Sync.

## Default Controls

All actions below can be rebound in **Pause Menu → Settings → Keybinds**. If a key you pick is already used by another action, the two actions swap bindings.

| Key | Action |
| --- | --- |
| `W` `A` `S` `D` | Move |
| `Space` | Jump / swim up |
| `C` | Swim down (in water) / hold to eat carried fruit |
| `Shift` | Run |
| `Left Click` | Grab/pick items, pick fruit, harvest hay, put out fires, help build (hold), clear stumps (hold), or select citizens |
| `Right` / `Middle Drag` / `Arrow Keys` | Orbit camera |
| `Scroll` / `-` `=` | Zoom camera |
| `Ctrl` | Lock / free mouse pointer (shift lock) |
| `V` | Toggle 1st / 3rd person POV |
| `Q` (tap / hold) | Drop carried item / hold to drop all carried items |
| `R` | Attack citizens or other players |
| `F` | Chop, damage, or demolish structures, trees, bushes, and entities |
| `I` (hold) | Light torch near fire / ignite structures, trees, and bushes (also toggles citizen details when a citizen is selected) |
| `H` (hold) | Bury a fallen citizen |
| `U` (hold) | Sleep anywhere (at night, or under 80% energy during the day) |
| `E` | Sleep / wake at a shelter, put out a fire, or read notice/feedback boards |
| `J` | Open / close Build Menu |
| `B` | Quick build mode |
| `Y` | Toggle zone painting |
| `X` | Demolish mode (in build mode) |
| `N` | Rotate building |
| `1`–`9`, `0` | Select hotbar / inventory slot |
| `,` / `.` | Previous / next hotbar page |
| `Tab` | Open Policy Editor |
| `G` | Open Research window |
| `T` | Show / hide clock (dev mode) |
| `[` / `]` / `Backslash` | Game speed slower / faster / normal (offline) |
| `F1` / `F2` | Quick save / quick load (offline) |
| `Esc` / `M` | Open / close Pause Menu |

You can only interact with things within a short reach of your character. Selectable objects are outlined in yellow when you are close enough.

## Platforms

Runs natively (Forward+ renderer) and on the web (Compatibility renderer). Web visuals may look slightly different from their native counterparts due to different renderers.

## Built with

- Godot 4, GDScript
- Art, audio and project structure based on Kenney's City Builder Starter Kit

## Credits

See [CREDITS.md](CREDITS.md) for full attribution of assets, fonts and addons.

## License

See [LICENSE.md](LICENSE.md). The project grew out of Kenney's Starter Kit, whose MIT notice is retained.
