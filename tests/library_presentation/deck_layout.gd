extends SceneTree
## Fixtures use the real Diva Pop artwork with formatted sample catalog text.
## Run with --script res://tests/library_presentation/deck_layout.gd -- 1917x827 <capture-prefix>.

func _initialize() -> void:
	call_deferred("_run")

func _frames(count: int) -> void:
	for i in count:
		await process_frame

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	root.mode = Window.MODE_WINDOWED
	var dimensions := (args[0] if not args.is_empty() else "1917x827").split("x")
	root.size = Vector2i(int(dimensions[0]), int(dimensions[1]))
	var services := preload("res://tests/story_continuity/account_merge.gd").TestServices.new()
	root.add_child(services)
	PlayerServices.current = services
	services.session = preload("res://tests/library_presentation/fixture.gd").OfflineSession.new()
	services.add_child(services.session)
	var library := load("res://scenes/player/deck_library.tscn").instantiate() as Control
	root.add_child(library)
	var item := preload("res://scripts/decks/deck_library_catalog.gd").find_deck("diva_pop")
	item.description = "Prepare-se para entrar no universo das maiores estrelas do pop! 🎤✨\n\nEm **Diva Pop**, cada carta traz um ícone da música mundial reinventado em animação 3D, com muito estilo, personalidade e atitude. Dos grandes sucessos aos visuais que marcaram gerações, o desafio é descobrir quem está por trás de cada personagem.\n\n**Você consegue reconhecer todos os artistas e grupos?**"
	library._render_deck(item)
	await _frames(10)
	var description: Label = library.find_child("DeckDescriptionText", true, false)
	var gallery: GridContainer = library.find_child("CardGallery", true, false)
	assert(description != null and gallery != null and gallery.get_child_count() == 10)
	assert(not description.text.contains("**"))
	assert(not description.text.contains("🎤") and not description.text.contains("✨"))
	assert(gallery.get_child(0).size.x <= 224.0)
	assert(gallery.get_child(gallery.columns - 1).get_global_rect().end.x <= library.get_viewport_rect().end.x)
	print("LIBRARY_LAYOUT ",root.size," viewport ",root.get_visible_rect().size," columns ",gallery.columns," tile ",gallery.get_child(0).size, " desc ",description.get_global_rect()," metadata ",library.find_child("DeckMetadata",true,false).size)
	if args.size() >= 2 and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(args[1] + "-gallery.png")
	gallery.get_child(0).pressed.emit()
	await _frames(10)
	assert(library.find_child("FullCardImage", true, false) != null)
	assert(library.find_child("PreviousCard", true, false).disabled)
	library.find_child("NextCard", true, false).pressed.emit()
	await _frames(10)
	assert(library._index == 1)
	if args.size() >= 2 and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(args[1] + "-reader.png")
	assert(library.handle_back())
	await _frames(12)
	assert(library.find_child("CardGallery", true, false) != null)
	root.size = Vector2i(640, 360)
	await _frames(12)
	gallery = library.find_child("CardGallery", true, false)
	assert(gallery.get_child(gallery.columns - 1).get_global_rect().end.x <= library.get_viewport_rect().end.x)
	print("PASS galeria, leitura, próxima carta, retorno e redimensionamento")
	quit()
