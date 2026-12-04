class_name TreeInstanceData
extends Resource

## Per-tree gameplay state (source of truth for chopping and respawn).
## Visual transforms live in the MultiMesh.

@export var transform: Transform3D
@export var variant_path: String
@export_range(1, 3) var wood_amount: int = 1
@export var chopped: bool = false
