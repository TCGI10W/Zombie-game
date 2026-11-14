class_name MapData
extends Resource
## Tactical briefing data for one arena, consumed by MapBriefingController.
## One .tres per map lives in res://resources/maps/.

@export var map_id: String = ""
@export var map_name: String = "" # e.g. "SUBSTATION // 05"
@export_file("*.tscn") var scene_path: String = ""
@export var location_coords: String = "" # e.g. "35.1258° N, 33.9417° E // SECTOR 7"
@export var weather_time: String = "" # e.g. "04:40 HRS // OVERCAST DRIZZLE"
@export var minimap_blueprint: Texture2D
@export var holo_mesh: Mesh # miniature blockout, ~2.4 x 2.0 m footprint, Y up
@export var engagement_profile: Vector3 = Vector3(34, 33, 33) # x=CQB% y=Mid% z=Long%
## Local coordinates on holo_mesh: [A, B, C, SPAWN N, SPAWN S].
@export var objective_points: Array[Vector3] = []
@export_multiline var lore: String = ""