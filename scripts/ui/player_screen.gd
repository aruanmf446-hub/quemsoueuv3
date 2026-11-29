class_name PlayerScreen
extends Control

signal back_requested
signal navigate_requested(route: String, params: Dictionary)
@onready var body: VBoxContainer = $Margin/Column/Scroll/Body
@onready var banner: StateBanner = $Margin/Column/StateBanner
@onready var heading: Label = $Margin/Column/Header/Title
var services: PlayerServices
var parameters: Dictionary = {}


## Telas que cuidam do próprio layout compacto (escala e tamanhos) ficam fora do
## ajuste automático abaixo.
var manages_own_scale := false
const STANDARD_CONTENT_WIDTH := 1672.0
var max_content_width := INF

func _ready() -> void:
	PlayerUI.apply_theme(self)
	PlayerUI.style_backdrop($Tint)
	services = PlayerServices.current
	$Margin/Column/Header/Back.pressed.connect(func() -> void: back_requested.emit())
	# Telas internas têm fundo sólido opaco; o cenário ilustrado fica no lobby.
	$Backdrop.hide()
	($Backdrop as TextureRect).texture = null
	PlayerUI.standard_back($Margin/Column/Header/Back)
	heading.add_theme_color_override("font_color", Color.WHITE)
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	$Margin.grow_horizontal = Control.GROW_DIRECTION_END
	$Margin.grow_vertical = Control.GROW_DIRECTION_END
	$Margin.minimum_size_changed.connect(_refit_margin)
	resized.connect(_adapt_scale)
	_adapt_scale.call_deferred()

## Medidas da base de design: a escala final pertence somente ao stretch do Godot.
func _adapt_scale() -> void:
	if manages_own_scale or not is_inside_tree(): return
	var margin: MarginContainer = $Margin
	var factor := PlayerUI.unit(self)
	var compact := size.y / factor < 600.0
	margin.set_anchors_preset(Control.PRESET_TOP_LEFT)
	margin.scale = Vector2.ONE * factor
	_fit_content_margin()
	for side in ["left", "right"]: margin.add_theme_constant_override("margin_" + side, 20 if compact else 40)
	margin.add_theme_constant_override("margin_top", 16 if compact else 28)
	margin.add_theme_constant_override("margin_bottom", 16 if compact else 28)

	PlayerUI.standard_back($Margin/Column/Header/Back)
	heading.add_theme_font_size_override("font_size", 28 if compact else 40)
	$Margin/Column.add_theme_constant_override("separation", 16 if compact else 24)


## Wrapping labels can lower the minimum after the first layout pass. Refit the
## viewport-sized margin so a stale larger minimum does not leave it oversized.
func _refit_margin() -> void:
	if not is_inside_tree(): return
	var margin: MarginContainer = $Margin
	if is_zero_approx(margin.anchor_right):
		_fit_content_margin.call_deferred()


## Limita a composição em telas largas, preservando o fundo de largura total.
func _fit_content_margin() -> void:
	if not is_inside_tree(): return
	var margin: MarginContainer = $Margin
	var logical := size / margin.scale
	logical.x = minf(logical.x, max_content_width)
	margin.size = logical
	margin.position.x = maxf(0.0, (size.x - margin.size.x * margin.scale.x) * 0.5)


func show_screen(params: Dictionary = {}) -> void:
	parameters = params.duplicate(true)
	show()
	render()
	_refit_margin.call_deferred()
	if $Margin/Column/Header/Back.is_visible_in_tree(): $Margin/Column/Header/Back.grab_focus()


## A screen with an internal reader may consume Back before the route is popped.
func handle_back() -> bool:
	return false


func render() -> void:
	pass


## Chamado pela navegação ao abrir a tela: o conteúdo entra em cascata.
func animate_in() -> void:
	PlayerUI.cascade(body)


func status(result: Dictionary) -> void:
	banner.show_state(result.state, "" if result.ok else ServiceResult.message(result))


func account_button(parent: Node) -> void:
	var enter := PlayerUI.button("Entrar na conta", func() -> void: navigate_requested.emit("account", {}))
	enter.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	PlayerUI.style_button(enter, true)
	parent.add_child(enter)


## Única implementação de "Desconectar / trocar conta" (Perfil e Ajustes → Meu Perfil).
## Encerra a sessão GAME e abre a escolha Google, Discord ou e-mail. Não altera progresso salvo.
func disconnect_account() -> void:
	if not services.session.authenticated():
		return
	var result: Dictionary = await services.session.sign_out()
	if not is_inside_tree():
		return
	if not result.ok:
		banner.show_state("error", "Sessão encerrada neste dispositivo; não foi possível confirmar a saída remota.")
	navigate_requested.emit("account", {})


func preview(parent: Node, character_id: String) -> LobbyStage:
	var entry := services.inventory.entry(character_id)
	if entry.is_empty():
		parent.add_child(PlayerUI.label("Skin ainda não disponível.", 20))
		return null
	var stage := preload("res://scenes/lobby/lobby_stage.tscn").instantiate() as LobbyStage
	stage.custom_minimum_size = Vector2(240, clampf(size.y / PlayerUI.unit(self) - 250, 120, 480))
	stage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stage.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stage.interactive = true
	parent.add_child(stage)
	stage.apply_profile(services.preferences.values.quality)
	stage.show_character(entry)
	return stage
