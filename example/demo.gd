extends Control

@export_category("Setup")
@export var graph: Graph
@export var progress_db: ProgressDB
@export var atom_template: PackedScene 

@onready var ctx_panel = find_child("AtomContextPanel", true, false)
@onready var ctx_title = find_child("Ctx_Title", true, false)
@onready var info_label = find_child("AtomInfoLabel", true, false)

func _ready():
	await get_tree().process_frame
	
	if not graph: 
		printerr("ОШИБКА: Не назначен Graph в инспекторе!")
		return
	
	## Настройки Графа
	_connect_check("Chk_Physics", func(v): graph.physics_enabled = v)
	_connect_check("Chk_Grid", func(v): graph.use_grid_snap = v)
	_connect_opt("Opt_Boundary", func(i): graph.boundary_shape = i)
	_connect_opt("Opt_Selection", func(i): graph.selection_mode = i)
	
	## Кнопки
	find_child("Btn_AddRoot", true, false).pressed.connect(func(): _spawn_atom(null))
	find_child("Btn_Reset", true, false).pressed.connect(_reset_all)
	
	find_child("CtxBtn_Add", true, false).pressed.connect(func(): _spawn_atom(graph._focused_atom))
	find_child("CtxBtn_Delete", true, false).pressed.connect(_delete_atom)
	find_child("CtxBtn_Unlock", true, false).pressed.connect(_unlock_logic)
	find_child("CtxBtn_Lock", true, false).pressed.connect(_force_lock)
	find_child("CtxBtn_Link", true, false).pressed.connect(_link_to_selected)
	find_child("CtxBtn_Unlink", true, false).pressed.connect(_unlink_from_selected)
	
	## Сигналы Графа
	if not graph.atom_selected.is_connected(_on_selected): graph.atom_selected.connect(_on_selected)
	if not graph.atom_deselected.is_connected(_on_deselected): graph.atom_deselected.connect(_on_deselected)
	
	## Принудительно устанавливаем состояние "Ничего не выбрано" при старте
	graph.sync_with_progress(progress_db)
	_update_empty_state()
	_refresh_all()

func _process(_delta):
	# Плавающая панель следует за атомом
	if ctx_panel and ctx_panel.visible and is_instance_valid(graph._focused_atom):
		ctx_panel.global_position = graph._focused_atom.global_position + Vector2(80, -20)

func _spawn_atom(parent):
	if not atom_template: return
	
	var atom = atom_template.instantiate()
	atom.data = AtomData.new()
	atom.data.id = StringName("node_" + str(Time.get_ticks_msec()))
	atom.data.title = "Node " + str(randi() % 999)
	
	if parent: atom.global_position = parent.global_position + Vector2(120, 0)
	else: atom.global_position = graph.get_global_rect().get_center()
	
	graph.add_atom(atom, parent.get_parent() if parent else null)
	if parent: graph.connect_atoms(parent, atom)
	graph.sync_with_progress(progress_db)
	
	_refresh_all()

func _delete_atom():
	if graph._focused_atom:
		graph.remove_atom(graph._focused_atom)
		_update_empty_state() 
		_refresh_all()

func _unlock_logic():
	var a = graph._focused_atom
	if a and progress_db and graph.can_unlock_atom(a, progress_db):
		progress_db.unlock(a.data.id)
		graph.sync_with_progress(progress_db)
		_on_selected(a)
		_refresh_all()

func _force_lock():
	var a = graph._focused_atom
	if a and progress_db and a.data:
		# Удаляем из базы прогресса
		if progress_db.registry.has(a.data.id): progress_db.registry.erase(a.data.id)
		
		# Мы НЕ меняем a.status вручную!
		# Мы заставляем граф пересчитать всё на основе базы.
		# Логика сама переведет его в LOCKED или AVAILABLE.
		graph.sync_with_progress(progress_db)
		
		_on_selected(a)
		_refresh_all()

func _reset_all():
	if progress_db: progress_db.registry.clear()
	_update_empty_state()
	_refresh_all()

func _link_to_selected():
	var current_atom = graph._focused_atom
	if not is_instance_valid(current_atom): return
	
	var links_changed = false
	
	for selected in graph._selected_atoms:
		if selected != current_atom:
			graph.connect_atoms(current_atom, selected)
			graph.wake_up_atom(current_atom) # Будим, чтобы пружина начала тянуть
			graph.wake_up_atom(selected)
			links_changed = true
	
	if links_changed: 
		graph.sync_with_progress(progress_db)
		_refresh_all()
		graph.queue_redraw() # Принудительно рисуем линию прямо сейчас!

func _unlink_from_selected():
	var current_atom = graph._focused_atom
	if not is_instance_valid(current_atom): return
	
	var links_changed = false
	
	for selected in graph._selected_atoms:
		if selected == current_atom: continue
		
		if selected in current_atom.connected_atoms:
			graph.disconnect_atoms(current_atom, selected)
			graph.wake_up_atom(current_atom) # Будим, чтобы они плавно разлетелись
			graph.wake_up_atom(selected)
			links_changed = true
	
	if links_changed: 
		graph.sync_with_progress(progress_db)
		_refresh_all()
		graph.queue_redraw() # Принудительно стираем линию прямо сейчас!

func _on_selected(atom):
	if ctx_panel: ctx_panel.show()
	if ctx_title: ctx_title.text = atom.data.title if atom.data else "Unnamed"
	
	var txt = ""
	if atom.data:
		txt += "[b]ID:[/b] %s\n" % atom.data.id
		
		var clean_tags = []
		for t in atom.get_all_tags(): clean_tags.append(str(t)) # Используем новый метод get_all_tags
		var tags_str = ", ".join(clean_tags) if clean_tags.size() > 0 else "None"
		
		txt += "[b]Tags:[/b] [color=lightblue]%s[/color]\n" % tags_str
		
		var status_str = "UNKNOWN"
		var status_color = "gray"
		
		match atom.status:
			Atom.Status.LOCKED: 
				status_str = "LOCKED"
				status_color = "gray"
			Atom.Status.AVAILABLE: 
				status_str = "AVAILABLE"
				status_color = "yellow"
			Atom.Status.UNLOCKED: 
				status_str = "UNLOCKED"
				status_color = "green"
			Atom.Status.HIDDEN: 
				status_str = "HIDDEN"
				status_color = "purple"
			Atom.Status.DISABLED: 
				status_str = "DISABLED"
				status_color = "red"
		
		txt += "[b]Status:[/b] [color=%s]%s[/color]\n\n" % [status_color, status_str]
		# -----------------------------------------------
		
		txt += "[b]Progression Data:[/b]\n"
		for k in atom.data.progression: txt += "  • [color=lightgray]%s:[/color] %s\n" % [k.capitalize(), atom.data.progression[k]]
	else:
		txt = "[color=red]No Data Resource Attached[/color]"
	
	if info_label: info_label.text = txt

func _on_deselected(_atom):
	call_deferred("_update_empty_state")

func _update_empty_state():
	if graph._selected_atoms.is_empty():
		if ctx_panel: ctx_panel.hide()
		if info_label: info_label.text = "\n[color=gray][i]Select an atom to see details...[/i][/color]"

func _refresh_all():
	if not is_instance_valid(graph): return
	_fill_tree("Tree_MedusaDB", graph.database.registry if graph.database else {})
	_fill_tree("Tree_Progress", progress_db.registry if progress_db else {})
	_fill_internal_tree()

func _connect_check(n, cb): 
	var node = find_child(n, true, false)
	if node: node.toggled.connect(cb)

func _connect_opt(n, cb): 
	var node = find_child(n, true, false)
	if node: node.item_selected.connect(func(i): cb.call(node.get_item_id(i)))

func _fill_tree(n, data):
	var t = find_child(n, true, false)
	if not t: return
	t.clear(); var r = t.create_item(); t.hide_root = true
	
	if data.is_empty():
		var empty_item = t.create_item(r)
		empty_item.set_text(0, "Database is empty")
		return
	
	for k in data:
		var item = t.create_item(r)
		var val = data[k].count if data[k] is Object else data[k]
		item.set_text(0, "%s  ➔  %s" % [k, val])

func _fill_internal_tree():
	var t: Tree = find_child("Tree_Internals", true, false)
	if not t: return
	t.clear(); var r = t.create_item(); t.hide_root = true
	
	var p_node = t.create_item(r)
	p_node.set_text(0, "Physics Registry (" + str(graph._atom_contexts.size()) + ")")
	
	for ctx in graph._atom_contexts:
		var atom: Atom = ctx.atom
		if not is_instance_valid(atom): continue
		
		var atom_item = t.create_item(p_node)
		var a_name = atom.data.title if atom.data else atom.name
		atom_item.set_text(0, "⚙ " + a_name)
		
		# Отображаем статус в дереве
		var status_name = Atom.Status.keys()[atom.status]
		var state_item = t.create_item(atom_item)
		state_item.set_text(0, "Status: " + status_name)
		
		var vel_item = t.create_item(atom_item)
		vel_item.set_text(0, "Velocity: " + str(atom.velocity.snapped(Vector2(0.1, 0.1))))
