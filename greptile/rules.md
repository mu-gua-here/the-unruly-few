# The Unruly Few — Code Review Standards

This is **The Unruly Few**, a Godot 4.8 low-poly 3D society simulator (Forward+ native + Compatibility web export) written in GDScript, with GD-Sync multiplayer.

Focus on genuine bugs, desyncs, exploits, and gameplay-breaking problems.

## Godot 4.8 & GDScript Checks

1. Check `is_instance_valid()` before accessing nodes cached across frames, `await`s, or spatial snapshots (`citizens_near`, `corpse_snapshot`, `prop_snapshot`, `stumps_near`), and after `queue_free()`.
2. Check signal connections for missing disconnections, duplicate connections, or callbacks firing after scene change / node exit.
3. Check `_ready()`, `_exit_tree()`, and `await` lifecycle ordering (e.g., `NodeInstantiator` setting `global_position` after `add_child()`, `get_tree()` returning `null` during scene teardown).
4. Check `NavigationServer3D` and `NavigationAgent3D` usage: guard against queries before `map_get_iteration_id(map_rid) != 0`, off-navmesh states, and repeated `map_get_path()` calls across disconnected islands.
5. Check physics operations (`move_and_slide()`, `RigidBody3D` `ResourceProp` carrying/piling, `GridMap` cell writes, collision layers/masks) for frame-order issues or runaway velocities.
6. Check GDScript types, `has_meta()` / `get_meta()` usage (avoid null-default errors), `res://` resource paths, and web-export compatibility (Compatibility renderer, `OS.has_feature("web")`, IndexedDB `user://`).
7. Identify long-session memory leaks and unbounded growth in dictionaries/arrays (e.g., `_seen_corpses`, `_ignored_props`, `_unreachable_targets`, `_cell_piles`, `_rolled_yields`, `_cell_on_main`, `WorldSync` event logs).

## Multiplayer & Authority (GD-Sync)

1. Verify host-authoritative boundaries: `Globals.hosting_world` vs. `Globals.online_client`. Citizen AI, construction, resource spawning/consumption, stockpiles, and corpse handling must run on the host only; client puppets (`Citizen.is_puppet`, `NetPlayer`, `ResourceProp.is_puppet`) must not mutate authoritative state.
2. Check every `GDSync.expose_func()` for proper `ENUMS.EXPOSE_PERMISSION.HOST` or `GDSync.is_host()` checks, `GDSync.get_sender_id()` ownership verification, rate limiting, and input validation (`is_finite()`, coordinate/distance bounds, string length, `NameFilter`).
3. Check late-joiner and host-migration consistency across `Network` (`apply_roster`), `WorldSync` (snapshots and event replay), and `PropertySynchronizer` (`net_*` fields).
4. Check `CloudAccount` and `user://profile.cfg` persistence so half-loaded sessions cannot overwrite saved cloud profiles and auth/network failures degrade cleanly.

## Gameplay & Simulation Logic

1. **Citizen AI (`citizen.gd`, `carrier.gd`)**: check state-flag conflicts and transitions (`is_gathering`, `is_building`, `is_pushing`, `is_hauling`, `is_eating`, `is_foraging`, `is_burying`, `is_clearing_stump`, `is_reading_board`, `is_resting`, `is_in_hut`, `collapsed`, `is_corpse`, `manual_task`), ensuring carried props are always released/dropped on state change or death.
2. **Settlement, Zones & Stockpiles (`builder.gd`, `zone_map.gd`, `resource_prop.gd`)**: check physical stockpile counting, pile slot pruning, construction resource commitment, regrowth (`_stumps`, `FruitBush`), and hut/obstacle avoidance.
3. **Policies, Notices & Feedback (`policy_engine.gd`, `policy_editor.gd`, `notice_board.gd`, `feedback_board.gd`, `feedback_window.gd`)**: check rule evaluation, `board_version` / `known_policy_version` propagation, and feedback reporting.
4. **Save/Load (`save_manager.gd`, `save_data.gd`)**: verify world, zones, structures, props, citizens, policies, and discoveries are saved/restored by stable names rather than volatile indices, without dropping runtime state.
5. **Input & UI**: check `Globals.is_gameplay_input_blocked()` guards, pause handling (`get_tree().paused`), and desktop/mobile (`mobile_hud.gd`) parity. Pressing `E` (`KEY_E` without modifiers) inside any menu or modal must close it and consume the event (`set_input_as_handled()`), except when typing in a `LineEdit`/`TextEdit` or listening for a keybind.

## Review Requirements

- Prioritise reproducible bugs, desyncs, and security/authority holes.
- Explain the exact conditions that trigger each issue.
- Identify affected files and line numbers.
- Suggest practical, minimal fixes.
- Avoid cosmetic or style-only nitpicks.
- Do not report hypothetical issues as confirmed bugs.
- Do not automatically rewrite code.
