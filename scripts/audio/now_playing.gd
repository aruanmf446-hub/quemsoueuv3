extends Control
## Compact lobby music player: cover, title, transport and playback progress.
## Usa a API do autoload MenuMusic (a mesma dos atalhos F6–F8); no celular é o único controle.
## Fica oculto quando nenhuma faixa está liberada no catálogo.
const FONT := preload("res://assets/desert/phase01/interface.ttf")
const GOLD := Color("#f2c76e")
const PROGRESS_INTERVAL := 0.05
const DUEL_NOTICE_SECONDS := 5.0
const DOCK_WIDTH := 360.0
var _music: Node
var _menu: Control
var _menu_index: int
var _cover: TextureRect
var _kicker: Label
var _title: Label
var _category: Label
var _buttons: Array[Button] = []
var _surface: StyleBoxFlat
var _progress_elapsed := 0.0
var _progress_width := 0.0
var _font: FontFile
var _shown_id := ""
var _suppressed := false
## Telas internas: versão mini, com o espaço reservado pelo cabeçalho.
var _mini := false
var _duel_notice := false
var _notice_left := 0.0
var _last_in_room := false
var _slide_tween: Tween

func _ready() -> void:
	name = "NowPlaying"
	mouse_filter = Control.MOUSE_FILTER_STOP
	_surface = StyleBoxFlat.new()
	_surface.bg_color = Color(0.035, 0.05, 0.065, 0.9)
	_surface.set_corner_radius_all(4)
	_font = FONT.duplicate() as FontFile
	_font.multichannel_signed_distance_field = true
	_cover = TextureRect.new()
	_cover.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_cover.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_cover.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_cover)
	_kicker = _make_label(GOLD)
	_kicker.text = "TOCANDO AGORA"
	_title = _make_label(Color.WHITE)
	_category = _make_label(Color("#9fb3cc"))
	for index in range(3):
		var button := Button.new()
		button.focus_mode = Control.FOCUS_ALL
		button.tooltip_text = ["Faixa anterior", "Pausar ou tocar", "Próxima faixa"][index]
		for state in ["normal", "hover", "pressed", "disabled"]:
			var style := StyleBoxFlat.new()
			style.bg_color = Color(1, 1, 1, 0.08) if index != 1 else GOLD
			if state == "hover": style.bg_color = style.bg_color.lightened(0.15)
			if state == "pressed": style.bg_color = style.bg_color.darkened(0.2)
			style.set_corner_radius_all(999)
			style.anti_aliasing = true
			button.add_theme_stylebox_override(state, style)
		button.pressed.connect(_pressed.bind(index))
		button.gui_input.connect(_transport_key.bind(button, index))
		button.draw.connect(_draw_icon.bind(button, index))
		add_child(button)
		_buttons.append(button)
	_music = get_node_or_null("/root/MenuMusic")
	if _music != null:
		_music.state_changed.connect(_refresh)
	_menu = get_parent() as Control
	if _menu != null: _menu.resized.connect(_layout)
	resized.connect(_update_progress)
	_layout()
	_refresh()

func _make_label(color: Color) -> Label:
	var label := Label.new()
	label.add_theme_font_override("font", _font)
	label.add_theme_color_override("font_color", color)
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(label)
	return label

func _pressed(index: int) -> void:
	if not is_instance_valid(_music): return
	match index:
		0: _music.previous_track()
		1:
			if _music.paused: _music.resume()
			else: _music.pause()
		2: _music.next_track()

func _transport_key(event: InputEvent, button: Button, index: int) -> void:
	if event is InputEventKey and event.keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]:
		# Consume both edges so the native release cannot activate a second time.
		button.accept_event()
		if event.pressed and not event.echo: _pressed(index)

func set_suppressed(value: bool) -> void:
	_suppressed = value
	_refresh()

func set_header(header: Container) -> void:
	var target: Node = header if header != null else _menu
	if target == get_parent() or not is_instance_valid(target): return
	if get_parent() == _menu:
		_menu_index = get_index()
	if is_instance_valid(_slide_tween): _slide_tween.kill()
	modulate.a = 1.0
	reparent(target, false)
	if target == _menu: _menu.move_child(self, _menu_index)


## Mini nas rotas internas; no Mata-Mata usa o aviso transitório configurado pela rota.
func set_mini(value: bool) -> void:
	_mini = value
	_layout()
	_refresh()

## No Mata-Mata o player aparece temporariamente ao trocar de faixa.
func set_duel_notice(value: bool) -> void:
	if _duel_notice == value: return
	_duel_notice = value
	_notice_left = 0.0
	if is_instance_valid(_slide_tween): _slide_tween.kill()
	modulate.a = 1.0
	_layout()
	_refresh()


func _in_room() -> bool:
	var services := PlayerServices.current
	return services != null and services.duel != null and services.duel.in_room()

func _refresh() -> void:
	var available: bool = is_instance_valid(_music) and not _music.available_tracks().is_empty()
	if not available:
		hide()
		return
	var track: Dictionary = _music.current_track()
	if _duel_notice and str(track.get("id", "")) != _shown_id: _notice_left = DUEL_NOTICE_SECONDS
	visible = not _suppressed and not (_mini and _in_room()) and (not _duel_notice or _notice_left > 0.0)
	_title.text = str(track.get("title", "Carregando música..."))
	var artist := str(track.get("artist", ""))
	var category := str(track.get("category", "")).to_upper()
	_category.text = category if artist.is_empty() else artist + "  •  " + category
	var cover := str(track.get("cover", ""))
	_cover.texture = load(cover) as Texture2D if not cover.is_empty() and ResourceLoader.exists(cover, "Texture2D") else null
	_buttons[1].queue_redraw()
	# Troca de faixa entra deslizando, como o aviso de música dos jogos de futebol.
	var id := str(track.get("id", ""))
	if id != _shown_id and not id.is_empty():
		_shown_id = id
		if is_instance_valid(_slide_tween): _slide_tween.kill()
		_layout()
		modulate.a = 0.0
		pivot_offset = size * 0.5
		_slide_tween = create_tween().set_parallel(true).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		_slide_tween.tween_property(self, "modulate:a", 1.0, 0.35)
		if get_parent() == _menu:
			var target := position
			position.x += 40.0
			_slide_tween.tween_property(self, "position:x", target.x, 0.35)
	_update_progress()

func _process(delta: float) -> void:
	var in_room := _in_room()
	if _mini and in_room != _last_in_room:
		_last_in_room = in_room
		_refresh()
	if _duel_notice and _notice_left > 0.0:
		_notice_left = maxf(0.0, _notice_left - delta)
		if _notice_left <= 0.0: hide()
		elif _notice_left < 0.25: modulate.a = _notice_left / 0.25
	if not is_visible_in_tree(): return
	_progress_elapsed += delta
	if _progress_elapsed < PROGRESS_INTERVAL: return
	_progress_elapsed = 0.0
	_update_progress()

func _update_progress() -> void:
	var length: float = _music.track_length() if is_instance_valid(_music) else 0.0
	var share := clampf(_music.playback_position() / length, 0.0, 1.0) if length > 0.0 else 0.0
	var width := roundf(share * maxf(0.0, size.x - 40.0))
	if width == _progress_width: return
	_progress_width = width
	queue_redraw()

func _draw() -> void:
	draw_style_box(_surface, Rect2(Vector2.ZERO, size))
	if is_instance_valid(_music):
		var start := Vector2(20.0, size.y - 8.0)
		draw_line(start, Vector2(size.x - 20.0, start.y), Color(1, 1, 1, 0.15), 3.0)
		draw_line(start, start + Vector2(_progress_width, 0.0), GOLD, 3.0)

func _draw_icon(button: Button, index: int) -> void:
	var c := button.size * 0.5
	var r := button.size.y * 0.2
	var color := Color("#101828") if index == 1 else Color.WHITE
	match index:
		0, 2:
			var d := -1.0 if index == 0 else 1.0
			button.draw_colored_polygon(PackedVector2Array([c + Vector2(-r * 0.6 * d, -r), c + Vector2(r * 0.6 * d, 0), c + Vector2(-r * 0.6 * d, r)]), color)
			button.draw_rect(Rect2(c + Vector2(r * 0.6 * d - (r * 0.25 if d > 0 else 0.0), -r), Vector2(r * 0.25, r * 2)), color)
		1:
			if is_instance_valid(_music) and _music.paused:
				button.draw_colored_polygon(PackedVector2Array([c + Vector2(-r * 0.6, -r), c + Vector2(r * 0.9, 0), c + Vector2(-r * 0.6, r)]), color)
			else:
				button.draw_rect(Rect2(c + Vector2(-r * 0.7, -r), Vector2(r * 0.5, r * 2)), color)
				button.draw_rect(Rect2(c + Vector2(r * 0.2, -r), Vector2(r * 0.5, r * 2)), color)

## Medidas da base universal; o Godot faz a única escala para a janela.
func _layout() -> void:
	if not is_instance_valid(_menu): return
	var docked := get_parent() != _menu
	if not docked: set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	z_index = 20 if _mini and not docked else 0
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_kicker.hide()
	_category.hide()
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title.max_lines_visible = 2
	if _mini:
		var transport_start := (DOCK_WIDTH if docked else 420.0) - 208.0
		custom_minimum_size = Vector2(transport_start + 208.0, 76)
		_cover.hide()
		_title.position = Vector2(14, 6)
		_title.size = Vector2(transport_start - 22.0, 64)
		_title.add_theme_font_size_override("font_size", 22)
		for index in range(3):
			_buttons[index].size = Vector2(64, 64)
			_buttons[index].position = Vector2(transport_start + index * 68, 6)
	else:
		# Lobby: uma linha só (capa, título, controles) — bem menor que antes.
		custom_minimum_size = Vector2(440, 100)
		_cover.show()
		_cover.position = Vector2(14, 14)
		_cover.size = Vector2(64, 64)
		_title.position = Vector2(88, 12)
		_title.size = Vector2(140, 70)
		_title.add_theme_font_size_override("font_size", 20)
		for index in range(3):
			_buttons[index].size = Vector2(62, 62)
			_buttons[index].position = Vector2(236 + index * 66, 16)
	if not docked:
		size = custom_minimum_size
		var bottom_right := _menu.size - size - Vector2(24.0, 24.0)
		position = Vector2(bottom_right.x, 16.0) if _mini and not _duel_notice else bottom_right
	_update_progress()
	queue_redraw()
