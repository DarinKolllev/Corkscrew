extends Control

const SETTINGS_SCENE := preload("res://settings_menu.tscn")

@export var level_scene: PackedScene   # drag world.tscn here in Inspector

func _ready() -> void:
	print(">>> Script running on node: ", name, " (type: ", get_class(), ")")
	print(">>> Direct children: ", get_children().map(func(c): return c.name))
	var vb := get_node_or_null("VBox")
	if vb:
		print(">>> VBox children: ", vb.get_children().map(func(c): return c.name))
	else:
		print(">>> VBox NOT FOUND")
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	get_tree().paused = false
	_wire("VBox/PlayBtn", _play)
	_wire("VBox/ContinueBtn", _play)
	_wire("VBox/SettingsBtn", _open_settings)
	_wire("VBox/QuitBtn", func(): get_tree().quit())

	var best := get_node_or_null("StatsPanel/StatsVBox/BestLine") as Label
	var last := get_node_or_null("StatsPanel/StatsVBox/LastLine") as Label
	var life := get_node_or_null("StatsPanel/StatsVBox/LifetimeLine") as Label
	var rec: Dictionary = SaveManager.get_level_record("tutorial")
	if best:
		if rec.completed:
			best.text = "Tutorial — best %.2fs  •  high score %d" % [rec.best_time, rec.best_score]
		else:
			best.text = "Tutorial — not completed"
	if last:
		var lt: float = rec.get("last_time", 0.0)
		var ls: int = int(rec.get("last_score", 0))
		if lt > 0.0:
			last.text = "Last run: %.2fs  •  %d pts  (run #%d)" % [lt, ls, int(rec.get("runs", 1))]
		else:
			last.text = "Last run: —"
	if life:
		var st: Dictionary = SaveManager.get_lifetime_stats()
		life.text = "Lifetime: %d pts across %d runs" % [st.total_score, st.total_runs]
	var cont := get_node_or_null("VBox/ContinueBtn") as Button
	if cont: cont.disabled = not rec.completed

func _wire(path: String, cb: Callable) -> void:
	var btn := get_node_or_null(path) as Button
	if btn:
		btn.pressed.connect(cb)
	else:
		push_warning("MainMenu: node not found at " + path)

func _open_settings() -> void:
	var s := SETTINGS_SCENE.instantiate()
	add_child(s)
	$VBox.visible = false
	s.closed.connect(func() -> void:
		$VBox.visible = true
		$VBox/SettingsBtn.grab_focus())
		
func _play() -> void:
	print(">>> Play clicked, loading world.tscn")
	get_tree().change_scene_to_file("res://world.tscn")
