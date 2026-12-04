# First-Stone — Code Review Standards

This is a Godot 4.7 3D civilisation-building game.
The primary scripting language is GDScript.

Focus on genuine bugs and gameplay-breaking problems.

## Godot-specific checks

1. Detect invalid node references and null instances.
2. Check incorrect signal connections and missing disconnections.
3. Check scene and resource loading paths.
4. Detect incorrect node lifecycle handling.
5. Check unsafe use of queue_free().
6. Identify physics operations performed at inappropriate times.
7. Check incorrect use of _process() and _physics_process().
8. Detect incorrect GDScript types and invalid method calls.
9. Check resource references and scene dependencies.
10. Identify memory leaks and unnecessary node creation.

## Gameplay logic

1. Check civilisation simulation calculations.
2. Detect incorrect resource consumption or production.
3. Check building placement and construction logic.
4. Detect incorrect state transitions.
5. Check save/load consistency.
6. Identify bugs that could break gameplay after long sessions.

## Review requirements

- Prioritise reproducible bugs.
- Explain the conditions that trigger each bug.
- Identify affected files and lines.
- Suggest practical fixes.
- Avoid cosmetic suggestions.
- Do not report hypothetical issues as confirmed bugs.
- Do not automatically rewrite code.
