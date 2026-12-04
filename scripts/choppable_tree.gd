extends Gatherable
class_name ChoppableTree

## A tree: worked down with a progress bar, drops logs from its Structure as the progress passes, and leaves a
## stump (depleted_scene) that grows a new tree after Builder.tree_regrow_days.
## Put this on the root of a tree scene. Nothing fruit-related lives here (see FruitBush).

func regrows_after_depletion() -> bool:
	return true
