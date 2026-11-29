class_name MenuMusicPlayer
extends Node
## Menu-only transport. No audio is bundled; licensing is an explicit opt-in.
signal track_changed(track: Dictionary)
signal state_changed
signal catalog_error(message: String)

const CATALOG := "res://data/music/catalog.json"
## Arquivo antigo, único por aparelho. É herdado uma vez pelo primeiro dono que abrir o jogo.
const SELECTION_PATH := "user://menu_music_selection.cfg"
const MENU := "res://scenes/menu/main_menu.tscn"
const SILENCE := -60.0
var tracks: Array[Dictionary] = []
## Escolhas do jogador (salvas): ocultas somem da lista; desmarcadas ficam fora da playlist.
var _hidden := {}
var _deselected := {}
var current_id := ""
var paused := false
var _preview_id := ""
var fade_seconds := 0.8
var _players: Array[AudioStreamPlayer] = []
var _active := 0
var _fade: Tween
var _menu: Node
var _position := 0.0
var _inside := false
var _preferences: Node
var _last_volume := 1.0
var _retry_in := 0.0
## Autorização de teste dura só esta sessão do editor; nunca é uma licença de distribuição.
var _local_test_authorized := false
var _web_request: HTTPRequest
var _web_cache := {}
var _web_loading := ""
var _web_wanted := {}
var _queue: Array = []
var _history: Array = []
## Dono das escolhas: "" é o visitante; senão o id da conta GAME (nunca sincronizado).
var _owner := ""

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for i in 2:
		var player := AudioStreamPlayer.new()
		player.bus = &"Music"
		# Web defaults to SAMPLE: play() decodes the entire song to a PCM sample
		# synchronously. Long menu MP3s must use the incremental AudioWorklet stream.
		if OS.has_feature("web"): player.playback_type = AudioServer.PLAYBACK_TYPE_STREAM
		add_child(player)
		player.finished.connect(_finished.bind(i))
		_players.append(player)
	_load_selection()
	reload_catalog()

func reload_catalog(path: String = CATALOG) -> bool:
	if not _players.is_empty() and _players[_active].playing:
		_position = _players[_active].get_playback_position()
	_stop()
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		tracks.clear()
		_stop()
		catalog_error.emit("Catálogo indisponível")
		return false
	var parser := JSON.new()
	var parsed := parser.parse(file.get_as_text())
	var data: Variant = parser.data if parsed == OK else null
	if not data is Dictionary or data.get("version") != 1 or not data.get("tracks") is Array:
		tracks.clear()
		_stop()
		catalog_error.emit("Catálogo inválido")
		return false
	tracks.clear()
	var ids := {}
	for entry: Variant in data.tracks:
		if not entry is Dictionary or not _valid_entry(entry) or ids.has(entry.id):
			continue
		ids[entry.id] = true
		tracks.append(entry.duplicate(true))
	var transition: Variant = data.get("fade_seconds", 0.8)
	if (transition is float or transition is int) and is_finite(float(transition)):
		fade_seconds = clampf(float(transition), 0.05, 5.0)
	if _index(current_id) < 0 or not _available(current_track()):
		_stop()
		current_id = ""
		_position = 0.0
	if _inside and not paused:
		_restore()
	state_changed.emit()
	return true

func _valid_entry(t: Dictionary) -> bool:
	for field: String in ["id", "title", "audio", "cover"]:
		if not t.get(field) is String or str(t[field]).is_empty():
			return false
	# Artista pode ficar vazio enquanto os metadados estão pendentes; a tela não o inventa.
	if not t.get("artist") is String:
		return false
	if not str(t.audio).begins_with("res://assets/music/") or not str(t.cover).begins_with("res://assets/music/"):
		return false
	if ".." in str(t.audio) or ".." in str(t.cover):
		return false
	var license_data: Variant = t.get("license")
	if not license_data is Dictionary:
		return false
	for field: String in ["starts_at", "ends_at"]:
		var value: Variant = license_data.get(field)
		if not (value is int or value is float) or not is_finite(float(value)) or float(value) < 0:
			return false
	return true

func _available(t: Dictionary) -> bool:
	return (licensed(t) or local_test_available(t)) and not is_excluded(str(t.get("id", "")))

func local_test_mode() -> bool:
	return OS.has_feature("editor") and "--local-music-test" in OS.get_cmdline_user_args()

func set_local_test_authorized(value: bool) -> bool:
	if value and not local_test_mode():
		return false
	_local_test_authorized = value
	state_changed.emit()
	return true

func local_test_available(track: Dictionary) -> bool:
	# Capas pendentes não impedem a audição local. O caminho comercial mantém
	# todas as verificações de licença/capa originais em licensed().
	return local_test_mode() and _local_test_authorized and _valid_entry(track) \
		and _audio_exists(str(track.audio))

## Verdadeiro quando a licença e os recursos estão válidos, sem considerar a escolha do jogador.
func licensed(t: Dictionary) -> bool:
	if t.is_empty():
		return false
	var rights: Dictionary = t.license
	var now := Time.get_unix_time_from_system()
	return t.get("enabled", false) == true and rights.get("status") == "approved" \
		and rights.get("scope") == "main_menu" and rights.get("reference", "") is String \
		and not str(rights.get("reference", "")).is_empty() and now >= float(rights.starts_at) \
		and now < float(rights.ends_at) and _audio_exists(str(t.audio)) \
		and ResourceLoader.exists(t.cover, "Texture2D")

func is_excluded(id: String) -> bool:
	return _hidden.has(id) or _deselected.has(id)

## Estado salvo: {"hidden": [ids], "deselected": [ids]}.
func selection() -> Dictionary:
	return {"hidden": _hidden.keys(), "deselected": _deselected.keys()}

## Grava a escolha do dono atual e aplica imediatamente à playlist. Retorna false se não gravar.
func save_selection(hidden: Array, deselected: Array) -> bool:
	var cfg := ConfigFile.new()
	cfg.set_value("menu_music", "hidden", hidden)
	cfg.set_value("menu_music", "deselected", deselected)
	DirAccess.make_dir_recursive_absolute(selection_path().get_base_dir())
	if cfg.save(selection_path()) != OK:
		return false
	_hidden = _as_set(hidden)
	_deselected = _as_set(deselected)
	_queue.clear()
	state_changed.emit()
	_push_remote(hidden, deselected)
	return true

## Troca o dono (login, logout, troca de conta) e recarrega as escolhas dele.
func set_owner_scope(user_id: String) -> void:
	var owner := OwnerStorage.safe(user_id)
	if owner == _owner:
		return
	_owner = owner
	_load_selection()
	_queue.clear()
	state_changed.emit()
	_pull_remote(owner)


## Conta conectada: a playlist do servidor vence; sem registro lá, envia a escolha local.
## Falha de rede não apaga nada: a cópia local continua valendo.
func _pull_remote(owner: String) -> void:
	if owner.is_empty(): return
	var sync := CreatorSync.for_current(DeckDrafts.for_current())
	if sync.client == null or OwnerStorage.safe(sync.user_id) != owner: return
	var result: Dictionary = await sync.pull_music()
	if owner != _owner or not result.ok: return
	var row: Dictionary = result.data
	if row.is_empty():
		var local := selection()
		if not local.hidden.is_empty() or not local.deselected.is_empty(): await sync.push_music(local.hidden, local.deselected)
		return
	var hidden: Array = row.get("hidden_track_ids", []) if row.get("hidden_track_ids") is Array else []
	var deselected: Array = row.get("deselected_track_ids", []) if row.get("deselected_track_ids") is Array else []
	var cfg := ConfigFile.new()
	cfg.set_value("menu_music", "hidden", hidden)
	cfg.set_value("menu_music", "deselected", deselected)
	DirAccess.make_dir_recursive_absolute(selection_path().get_base_dir())
	cfg.save(selection_path())
	_hidden = _as_set(hidden)
	_deselected = _as_set(deselected)
	_queue.clear()
	state_changed.emit()


func _push_remote(hidden: Array, deselected: Array) -> void:
	if _owner.is_empty(): return
	var sync := CreatorSync.for_current(DeckDrafts.for_current())
	if sync.client == null or OwnerStorage.safe(sync.user_id) != _owner: return
	await sync.push_music(hidden, deselected)

func selection_path() -> String:
	return OwnerStorage.folder(_owner) + "/menu_music_selection.cfg"

func _load_selection() -> void:
	_hidden = {}
	_deselected = {}
	var cfg := ConfigFile.new()
	if cfg.load(selection_path()) != OK:
		# Migração: o arquivo antigo do aparelho passa para o primeiro dono que abrir o jogo
		# e é renomeado, para não ser herdado também pelas outras contas.
		if cfg.load(SELECTION_PATH) != OK:
			return
		DirAccess.make_dir_recursive_absolute(selection_path().get_base_dir())
		if cfg.save(selection_path()) == OK:
			DirAccess.rename_absolute(SELECTION_PATH, SELECTION_PATH + ".migrated")
	_hidden = _as_set(cfg.get_value("menu_music", "hidden", []))
	_deselected = _as_set(cfg.get_value("menu_music", "deselected", []))

func _as_set(values: Array) -> Dictionary:
	var result := {}
	for value: Variant in values:
		result[str(value)] = true
	return result

func current_track() -> Dictionary:
	var index := _index(current_id)
	return tracks[index].duplicate(true) if index >= 0 else {}

func available_tracks() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for track in tracks:
		if _available(track): result.append(track.duplicate(true))
	return result

func _index(id: String) -> int:
	for i in tracks.size():
		if tracks[i].id == id: return i
	return -1

func _process(delta: float) -> void:
	_retry_in = maxf(0.0, _retry_in - delta)
	var scene := get_tree().current_scene
	var in_menu := scene is Control and scene.scene_file_path == MENU and (scene as Control).visible
	if in_menu and _menu != scene:
		_menu = scene
		if not _menu.tree_exiting.is_connected(_leave_menu):
			_menu.tree_exiting.connect(_leave_menu, CONNECT_ONE_SHOT)
		var services := scene.get_node_or_null("Services")
		_preferences = services.get("preferences") if services != null else null
		_inside = true
		# Ajustes → Áudio → "Música nos menus" desligada: entra no menu pausado.
		if is_instance_valid(_preferences) and not bool(_preferences.values.get("menu_music", true)):
			paused = true
			state_changed.emit()
		if not paused: _restore()
	elif not in_menu and _inside:
		_leave_menu()
	# Recheck licenses while playing, including both sides of a crossfade.
	if _inside:
		for player in _players:
			var playing_id := str(player.get_meta("track", {}).get("id", ""))
			var catalog_index := _index(playing_id)
			if player.playing and (catalog_index < 0 or not (_available(tracks[catalog_index]) or (_preview_id == playing_id and can_preview(playing_id)))):
				player.stop()
		if not paused:
			# Covers startup AND the end-of-song crossfade window. Only explicit user
			# commands may replace an in-flight selection; the clock must wait for it.
			if not _web_wanted.is_empty(): return
			var player := _players[_active]
			if not player.playing and _retry_in <= 0.0:
				_retry_in = 0.5
				_select(1)
			elif player.playing and (_fade == null or not _fade.is_running()):
				var remaining := player.stream.get_length() - player.get_playback_position()
				if remaining > 0.0 and remaining <= fade_seconds:
					next_track()

func _leave_menu() -> void:
	if not _inside: return
	_preview_id = ""
	_position = _players[_active].get_playback_position()
	_inside = false
	_menu = null
	_preferences = null
	_cancel_web_download()
	_stop()

func _restore() -> void:
	var t := current_track()
	if _available(t):
		_play(t, _position)
	else:
		_select(1)

func next_track() -> void:
	_preview_id = ""
	_position = 0.0
	_select(1)

func previous_track() -> void:
	_preview_id = ""
	_position = 0.0
	_select(-1)

## Aleatório dentro da seleção do jogador: uma fila embaralhada das faixas marcadas
## (sem repetir até tocar todas) e um histórico para o botão "anterior".
func _select(direction: int) -> void:
	var perf_started := Time.get_ticks_usec()
	_preview_id = ""
	if not _inside: return
	if direction < 0:
		while not _history.is_empty():
			var back := _index(str(_history.pop_back()))
			if back >= 0 and _available(tracks[back]):
				_play(tracks[back])
				return
	for attempt in 2:
		while not _queue.is_empty():
			var index := _index(str(_queue.pop_front()))
			if index >= 0 and _available(tracks[index]):
				if current_id != "":
					_history.append(current_id)
					if _history.size() > 50: _history.pop_front()
				_play(tracks[index])
				return
		_refill_queue()
	_stop()
	current_id = ""
	state_changed.emit()
	WebPerf.measure("_select",perf_started)

func _refill_queue() -> void:
	_queue.clear()
	for track in tracks:
		if _available(track) and track.id != current_id: _queue.append(track.id)
	_queue.shuffle()
	# Com uma única faixa marcada, ela mesma volta a tocar.
	if _queue.is_empty() and _index(current_id) >= 0 and _available(current_track()): _queue.append(current_id)

## No navegador os MP3 ficam fora do pacote do jogo (publicados em music/ ao lado da
## página) e são baixados sob demanda: carregar as 14 faixas junto travava o celular.
func _web() -> bool:
	return OS.has_feature("web")

func _audio_exists(path: String) -> bool:
	return path.begins_with("res://assets/music/") if _web() else ResourceLoader.exists(path, "AudioStream")

func _web_url(path: String) -> String:
	var parts := PackedStringArray()
	for part in path.trim_prefix("res://assets/music/").split("/"): parts.append(part.uri_encode())
	var base := str(JavaScriptBridge.eval("new URL('.', window.location.href).href", true))
	return base + "music/" + "/".join(parts)

func _cancel_web_download() -> void:
	if _web_request != null and not _web_loading.is_empty():
		# Godot can already have queued completion for this request.
		_web_request.request_completed.disconnect(_web_loaded)
		_web_request.cancel_request()
		_web_request.queue_free()
		_web_request = null
	_web_loading = ""
	_web_wanted = {}

func _fetch_web(track: Dictionary, position: float) -> void:
	var id := str(track.id)
	if _web_loading == id:
		_web_wanted = {"track": track.duplicate(true), "position": position}
		return
	_cancel_web_download()
	_web_wanted = {"track": track.duplicate(true), "position": position}
	if _web_request == null:
		_web_request = HTTPRequest.new()
		# Read encoded audio in fewer frame-polled chunks. Keep a finite deadline,
		# but allow slow downloads/low-FPS browsers without restarting every 20 s.
		_web_request.download_chunk_size = 1024*1024
		# Na Web o navegador já descompacta a resposta; o Godot não deve descompactar de novo.
		_web_request.accept_gzip = false
		_web_request.timeout = 60.0
		add_child(_web_request)
		_web_request.request_completed.connect(_web_loaded)
	_web_loading = id
	if _web_request.request(_web_url(str(track.audio))) != OK:
		_web_loading = ""
		_web_wanted = {}
		_retry_in = 3.0
	state_changed.emit()

func _web_loaded(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var perf_started := Time.get_ticks_usec()
	var loaded := _web_loading
	_web_loading = ""
	var wanted: Dictionary = _web_wanted
	if wanted.is_empty() or not _inside: return
	# Next/previous may change intent while downloading. Don't parse a discarded MP3.
	if str(wanted.track.id) != loaded:
		_fetch_web(wanted.track, float(wanted.position))
		return
	_web_wanted = {}
	if result == HTTPRequest.RESULT_SUCCESS and code == 200 and not body.is_empty():
		var stream := AudioStreamMP3.new()
		var prepare_started := Time.get_ticks_usec()
		stream.data = body
		stream.loop = false
		WebPerf.measure("mp3.prepare",prepare_started)
		_web_cache[loaded] = stream
		while _web_cache.size() > 2: _web_cache.erase(_web_cache.keys()[0])
		_play(wanted.track, float(wanted.position))
	else:
		_retry_in = 3.0
		state_changed.emit()
	WebPerf.measure("_web_loaded",perf_started)


func _play(track: Dictionary, position: float = 0.0) -> void:
	var perf_started := Time.get_ticks_usec()
	if not _inside or not (_available(track) or (_preview_id == str(track.get("id", "")) and can_preview(str(track.get("id", ""))))):
		return
	var stream: AudioStream
	if _web():
		if not _web_cache.has(str(track.id)):
			_fetch_web(track, position)
			return
		# Cached manual selections also release the bandwidth of a pending track.
		_cancel_web_download()
		stream = _web_cache[str(track.id)]
	else:
		stream = load(track.audio) as AudioStream
	if stream == null: return
	# Imported loop flags must not prevent playlist advancement.
	# Web cache entries are already privately owned, with loop disabled on creation.
	# duplicate() copies exported data through AudioStreamMP3.set_data and scans it again.
	var duplicate_started := Time.get_ticks_usec()
	if not _web(): stream = stream.duplicate() as AudioStream
	WebPerf.measure("mp3.duplicate",duplicate_started)
	if stream is AudioStreamOggVorbis or stream is AudioStreamMP3:
		stream.loop = false
	elif stream is AudioStreamWAV:
		stream.loop_mode = AudioStreamWAV.LOOP_DISABLED
	if _fade != null: _fade.kill()
	var outgoing := _players[_active]
	_active = 1 - _active
	var incoming := _players[_active]
	incoming.stop()
	incoming.stream = stream
	incoming.set_meta("track", track.duplicate(true))
	incoming.volume_db = SILENCE
	var play_started := Time.get_ticks_usec()
	incoming.play(position if position < stream.get_length() else 0.0)
	WebPerf.measure("mp3.start",play_started)
	incoming.stream_paused = paused
	outgoing.stream_paused = paused
	current_id = track.id
	_fade = create_tween().set_parallel(true)
	_fade.tween_property(incoming, "volume_db", 0.0, fade_seconds)
	_fade.tween_property(outgoing, "volume_db", SILENCE, fade_seconds)
	_fade.chain().tween_callback(func() -> void:
		outgoing.stop()
		outgoing.stream = null)
	if paused: _fade.pause()
	track_changed.emit(current_track())
	state_changed.emit()
	WebPerf.measure("_play",perf_started)

## Play/Pause individual não altera a checkbox nem a seleção persistida.
## O mesmo AudioStreamPlayer do menu toca a faixa (não cria um segundo áudio).

func can_preview(id: String) -> bool:
	var index := _index(id)
	return index >= 0 and (licensed(tracks[index]) or local_test_available(tracks[index]))


func is_previewing(id: String) -> bool:
	return _preview_id == id and not paused and current_id == id


func toggle_preview(id: String) -> bool:
	if not _inside or not can_preview(id):
		return false
	if _preview_id == id:
		if paused:
			resume()
		else:
			pause()
		return true
	_preview_id = id
	paused = false
	_position = 0.0
	_stop()
	_play(tracks[_index(id)])
	state_changed.emit()
	return true


## Posição e duração da faixa atual, para a barra de progresso do mini player.
func playback_position() -> float:
	var player := _players[_active]
	return player.get_playback_position() if player.playing or player.stream_paused else 0.0

func track_length() -> float:
	var stream := _players[_active].stream
	return stream.get_length() if stream != null else 0.0

func pause() -> void:
	paused = true
	for player in _players: player.stream_paused = true
	if _fade != null: _fade.pause()
	state_changed.emit()

func resume() -> void:
	paused = false
	if _inside:
		if _players[_active].playing:
			for player in _players: player.stream_paused = false
			# Crossfade já terminado não pode voltar a tocar (erro "Can't play finished Tween").
			if _fade != null and _fade.is_valid() and not _fade.is_running(): _fade.play()
		else: _restore()
	state_changed.emit()

func set_volume(value: float) -> bool:
	if not is_instance_valid(_preferences) or not is_finite(value): return false
	return _preferences.set_preference("music", clampf(value, 0.0, 1.0))

func set_muted(muted: bool) -> bool:
	if not is_instance_valid(_preferences): return false
	var volume := float(_preferences.values.music)
	if muted and volume > 0.0: _last_volume = volume
	return set_volume(0.0 if muted else _last_volume)

func _stop() -> void:
	if _fade != null:
		_fade.kill()
		_fade = null
	for player in _players: player.stop()

func _finished(index: int) -> void:
	if index == _active and _inside and not paused and _web_wanted.is_empty(): next_track()

func _unhandled_key_input(event: InputEvent) -> void:
	if not _inside or not event is InputEventKey or not event.pressed or event.echo: return
	match event.physical_keycode:
		KEY_F6: previous_track()
		KEY_F7:
			if paused: resume()
			else: pause()
		KEY_F8: next_track()
		KEY_F9:
			if is_instance_valid(_preferences): set_muted(float(_preferences.values.music) > 0.0)
		_: return
	get_viewport().set_input_as_handled()

func _exit_tree() -> void:
	_stop()
