extends Node
## JSON save file at user://save.json
## Access via SaveManager.data (dictionary)

const SAVE_PATH := "user://save.json"
signal settings_changed

const DEFAULT_SETTINGS := {
	"mouse_sensitivity": 0.003,
	"fov": 90.0,
	"master_volume": 1.0,
	"music_volume": 0.7,
	"sfx_volume": 1.0,
	"fullscreen": true,
	"vsync": true,
}

var data: Dictionary = {
	"version": 1,
	"unlocked_moves": ["run", "jump", "sprint", "slide"],
	"levels": {},   # { "tutorial": {"completed": true, "best_time": 42.1, "best_score": 1200,
														 #  "last_time": 44.0, "last_score": 980, "runs": 3} }
	"settings": DEFAULT_SETTINGS.duplicate(),
	"stats": {
		"total_playtime": 0.0,
		"total_score": 0,
		"total_runs": 0,
		"moves_performed": {},   # { "vault_right": 12, "wallrun": 7, ... }
	},
}

func _ready() -> void:
	print("SaveManager loading from: ", ProjectSettings.globalize_path(SAVE_PATH))
	_load()
	print("SaveManager loaded. Levels in save: ", data.levels.keys())
	_apply_display()

# ---------- Public API ----------
func save() -> void:
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(data, "\t"))
		f.close()

func unlock_move(move_id: String) -> void:
	if move_id not in data.unlocked_moves:
		data.unlocked_moves.append(move_id)
		save()
func set_setting(key: String, value) -> void:
	data.settings[key] = value
	if key == "fullscreen" or key == "vsync":
		_apply_display()
	settings_changed.emit()

func reset_settings() -> void:
	data.settings = DEFAULT_SETTINGS.duplicate()
	_apply_display()
	settings_changed.emit()
	save()

func _apply_display() -> void:
	var s: Dictionary = data.settings
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if s.fullscreen else DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if s.vsync else DisplayServer.VSYNC_DISABLED)
	
func has_move(move_id: String) -> bool:
	return move_id in data.unlocked_moves

func record_run(level_id: String, time: float, score: int) -> Dictionary:
	# Returns {"new_best_time": bool, "new_best_score": bool}
	if time < 2.0:
		return {"new_best_time": false, "new_best_score": false, "rejected": true}
	var lv: Dictionary = data.levels.get(level_id, {
		"completed": false, "best_time": 99999.0, "best_score": 0,
		"last_time": 0.0, "last_score": 0, "runs": 0
	})
	# Backfill newer keys for older saves.
	if not lv.has("last_time"): lv.last_time = 0.0
	if not lv.has("last_score"): lv.last_score = 0
	if not lv.has("runs"): lv.runs = 0

	var new_time = time < lv.best_time
	var new_score = score > lv.best_score
	lv.completed = true
	lv.last_time = time
	lv.last_score = score
	lv.runs = int(lv.runs) + 1
	if new_time: lv.best_time = time
	if new_score: lv.best_score = score
	data.levels[level_id] = lv

	# Lifetime stats.
	data.stats.total_score = int(data.stats.get("total_score", 0)) + score
	data.stats.total_runs = int(data.stats.get("total_runs", 0)) + 1
	data.stats.total_playtime = float(data.stats.get("total_playtime", 0.0)) + time
	save()
	return {"new_best_time": new_time, "new_best_score": new_score}

func get_level_record(level_id: String) -> Dictionary:
	return data.levels.get(level_id, {
		"completed": false, "best_time": 0.0, "best_score": 0,
		"last_time": 0.0, "last_score": 0, "runs": 0
	})

func get_lifetime_stats() -> Dictionary:
	var st: Dictionary = data.stats
	return {
		"total_score": int(st.get("total_score", 0)),
		"total_runs": int(st.get("total_runs", 0)),
		"total_playtime": float(st.get("total_playtime", 0.0)),
	}

func count_move(move_id: String) -> void:
	var m: Dictionary = data.stats.moves_performed
	m[move_id] = int(m.get(move_id, 0)) + 1
	# don't save on every move — too much disk I/O

func reset_progress() -> void:
	DirAccess.remove_absolute(SAVE_PATH)
	_load()

# ---------- Internal ----------
func _load() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		save(); return
	var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if not f: return
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	if typeof(parsed) == TYPE_DICTIONARY:
		_merge(data, parsed)

func _merge(base: Dictionary, other: Dictionary) -> void:
	# Keep new default keys when loading older saves
	for k in other.keys():
		if base.has(k) and typeof(base[k]) == TYPE_DICTIONARY and typeof(other[k]) == TYPE_DICTIONARY:
			_merge(base[k], other[k])
		else:
			base[k] = other[k]
