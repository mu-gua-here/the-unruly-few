class_name WorldScene
extends NavigationRegion3D

@onready var base: GridMap = get_node_or_null("NavigationRegion3D") as GridMap
@onready var structures: GridMap = get_node_or_null("Structures") as GridMap

func get_base() -> GridMap:
	return base

func get_structures() -> GridMap:
	if structures != null:
		return structures
	return get_node_or_null("../Structures") as GridMap

func get_stockpile_sign() -> StockpileSign:
	return get_node_or_null("StockpileSign") as StockpileSign

func get_food_stockpile_sign() -> StockpileSign:
	return get_node_or_null("FoodStockpileSign") as StockpileSign

func get_hay_stockpile_sign() -> StockpileSign:
	return get_node_or_null("HayStockpileSign") as StockpileSign
