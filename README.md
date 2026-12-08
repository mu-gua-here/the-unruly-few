# The Unruly Few

A low-poly society simulator built in Godot 4. Begin with five fellow tribespeople and guide them as they gather, build, and organise themselves into a civilisation.

Play it in your browser or download it: https://mu-gua-here.itch.io/the-unruly-few

## About

You play a character in the world, not a cursor in the sky. Walk up to trees, cut them down, grab fruit, and work alongside your citizens. Each citizen has their own name, health, energy and happiness, and you can assign them jobs such as cutting trees, gathering fruit, hauling logs and building.

What your people gather goes to the stockpiles. Trees yield logs, and food and hay are stored as physical resources too. Hay patches are harvestable nodes; place instances of [hay_patch.tscn](scenes/hay_patch.tscn) in open fields. Planned construction waits for assigned citizens to carry those resources from the stockpile to the site before building begins.

## Goal

The long-term goal is a society that changes as it grows, with you shaping the rules instead of micromanaging every task.

- **Policy editor** (in design): write laws in a "Legal Mad Libs" style, such as `WHEN [Age] > [12] THEN [Assign] [Forager]`, with a live preview of the population impact and cost. You reach it through a centrepiece in your settlement. It starts as a signboard in a tribal settlement and upgrades as you advance.
- **Fluid progression**: variables like wealth, taxation and ideology unlock as your society researches technologies and builds administrative infrastructure.
- **Saving**: persist your progress across sessions and builds.
- **Online play**: a multiplayer server for the web build.
- **Automation**: later eras bring machines such as bulldozers and trucks.

These are planned and not all of them are in the game yet. See `BUCKET_LIST.md` for the current task list.

## Controls

| Key | Action |
| --- | --- |
| Mouse drag | Orbit the camera |
| Esc | Open / close the game menu |
| Tab | Open the policy editor |
| B | Enter / leave build mode |
| Command+B | Demolish mode (while in build mode) |
| Ctrl | Lock / free the mouse pointer |
| E | Grab fruit and other small items |
| Q | Drop carried items |
| V | Attack citizens or other players |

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
