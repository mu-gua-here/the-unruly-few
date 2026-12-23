class_name CitizenData
extends Node

@export var id: String = "%06d" % randi_range(0, 999999)
@export var citizen_name: String = NameGenerator.generate_name()
@export var age: int = randi_range(2, 60)
@export var job: String = ""
@export var job_task: int = Structure.JobTask.NONE # what the job makes them do automatically, see Structure.JobTask
@export var workplace_id: String = "" # Builder.placed_structures id of the workplace employing them
@export var job_satisfaction: float = 50.0
@export var happiness: float = 60.0 # how they feel right now (0-100); eases towards a target worked out in Citizen._update_mood
@export var grief: float = 0.0 # recent shocks (a neighbour dying, being attacked) dragging happiness down; fades on its own
@export_range(0.01, 1.0) var mood_recovery: float = 1.0 # permanence coefficient (0.01 = 1% recovery speed for happiness, approval, and grief after witnessing a death)
@export_range(0.0, 1.0) var shock_numbing: float = 1.0 # sensitivity to new shocks; decreases with every shock witnessed
@export_range(0.0, 1.0) var compassion: float = randf_range(0.2, 1.0) # how much other people's wellbeing and suffering rubs off on them
@export_range(0.0, 0.4) var stubbornness: float = randf_range(0.0, 0.35) # how likely they are to refuse orders on their own
@export_range(0.0, 1.0) var resilience: float = randf_range(0.0, 1.0) # how well they absorb shocks (deaths, assaults): 0 = takes them hard, 1 = shrugs them off
@export_range(0.0, 1.0) var temper: float = randf_range(0.0, 1.0) # how short their fuse is: raises the happiness at which they turn on the player (see revolt_happiness() in citizen.gd)
@export var housing_satisfaction: float = 50.0 # 50 = neutral (no home assigned yet); a home raises it towards 100
@export var is_diseased: bool = false # caught from overcrowded shelters; reduces health over time
@export var approval: float = 50.0 # what they think of whoever runs the settlement (0-100); follows happiness slowly
@export var known_policy_version: int = 0 # the newest version of the rule book they have heard of (see PolicyEngine.announce); learned at the notice board
