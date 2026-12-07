# **BUCKET_LIST.md**

## **@mu-gua-here**

A list of outstanding tasks ranked by importance for this project
Used to keep track of what needs to be done

## IMPLEMENTATIONS

Major things that have yet to be added to the game

### HIGH PRIORITY

1. More structures (straw shelter, gov buildings, storage facilities, research centres etc.)

### MID PRIORITY

1. Gather some wind, ocean ambient tracks that play based on proximity to ocean, land etc

### LOW PRIORITY

1. Set up the GD-Sync side before pushing to itch (project key, lobby limits); no rented server needed any more
2. Hotbar fade when inactive (the bar itself is done: 10 rounded slots, scenes/ui/inventory_bar.tscn)
3. "Back to main menu" button in the pause menu (leaving a server currently means closing the game)

## BUGS

Major unexpected errors when completing certain tasks

### HIGH PRIORITY

1. Other players' avatars and the citizens never reach joining clients after the GD-Sync migration: `Network/Spawner` and `Network/CitizenSpawner` (NodeInstantiators) have no scene or target set and nothing calls `instantiate_node()`; `Network._add_avatar`, `Builder.spawn_citizens` and `Builder.try_birth` still just `add_child()` locally (the old MultiplayerSpawner way). Also `NetPlayer` takes its owner from its node name (peer id), but NodeInstantiator names nodes with a random id
2. The host is a player now but is not represented: `NetPlayer` never reports the host's own position, so clients can't see the host, and on the host its own avatar sits at the world origin (`_process` returns early so it is never hidden)

### MID PRIORITY

1.

### LOW PRIORITY

1.

## ISSUES

Structural problems that prevent dev from adding new features

### HIGH PRIORITY

1.

### MID PRIORITY

1. Clean up leftovers from the old Godot multiplayer / dedicated server design: comments mentioning MultiplayerSpawner / MultiplayerSynchronizer / "dedicated server" (builder.gd spawn_citizens + try_birth, citizen.gd header, network.gd docs), unused `SceneReplicationConfig` sub-resources in citizen.tscn and net_player.tscn, `[dotnet] project/assembly_name` still "Birth of Civilisation", itch uploader URL (`the-unruly-few`) vs the itch page name used elsewhere
2. Check the pause menu tutorial cards: card 2 still describes Z zone painting and brushes 1-7, but the hotbar owns the number keys now

### LOW PRIORITY

1.

## PERFORMANCE

Performance issues that hinder players from enjoying the game smoothly

### HIGH PRIORITY

1.

### MID PRIORITY

1.

### LOW PRIORITY

1.

## IMPROVEMENTS

Quality-of-life additions, gameplay, minor issues and aesthetic improvements

### HIGH PRIORITY

1. Stylise the sun/moon, water, sky etc

### MID PRIORITY

1. Policy awareness polish: marker over citizens who haven't heard the latest rules, an "Informed" column in the Data Hub, citizens visibly read the board when they arrive
2. Tune the assembly: EMERGENCY only costs lost work for now (consider a happiness/approval cost), plus `NoticeBoard.hearing_radius` and the 90 s assembly length

### LOW PRIORITY

1.

## OTHERS

### HIGH PRIORITY

1. Design a proper logo for the game: Circular shape, player w/ citizens in foreground and dramatised sunrise in background

### MID PRIORITY

1.

### LOW PRIORITY

1.
