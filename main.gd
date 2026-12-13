extends Node3D
# Mochi Coaster Operator - minimal Godot build
# First-person platform operation: gate -> boarding -> safety-bar check -> dispatch ->
# auto-run to the slope, then mount the winch bicycle beside the panel and mash Space
# to haul the train up the lift (side camera; stopping on the slope costs rating).

const PLATFORM_Y := 0.9
const CAR_OFFSETS := [3.6, 1.2, -1.2, -3.6]
const SEAT_X := [-0.36, 0.36]

enum State { WAIT_GATE, BOARDING, WAIT_CLOSE, BAR_CHECK, READY, RUNNING, ALIGHTING, WAIT_ALIGHT_OPEN, WAIT_ALIGHT_CLOSE }

var state: int = State.WAIT_GATE
var curve := Curve3D.new()
var track_length := 0.0
var station_s := 0.0
var lift_start_s := 0.0
var lift_top_s := 0.0
var train_s := 0.0
var train_v := 0.0
var travelled := 0.0
var in_lift := false
# --- winch-bicycle pedal lift ---
const BIKE_POS := Vector3(9.6, PLATFORM_Y, 2.6)  # bicycle beside the control panel
const LIFT_SPEED := 2.0        # smooth constant climb speed while mashing
const MASH_WINDOW := 0.45      # max seconds between Space presses that still counts as mashing
var pedal_active := false      # player mounted on the bicycle, side camera
var mash_timer := 99.0         # seconds since the last Space press
var pedal_angle := 0.0
var pedal_grace := 0.0         # no rating penalty right after mounting
var lift_stopped := false
var rating := 100.0            # simple evaluation score, persists across cycles
var rating_flash := 0.0
var avatar: Dictionary = {}
var crank_node: Node3D
var pedal_nodes: Array[Node3D] = []
var drum_node: Node3D

var cars: Array[Node3D] = []
var bars: Array = []        # {pivot, lamp_mat, checked, car, seat}
var passengers: Array = []  # {node, stand, sit, seat, phase, wp:Array, speed, bob}
var gate_pivots: Array = []  # {pivot, sign, side} side +1 boarding, -1 alighting
var gate_open := 0.0
var gate_target := 0.0
var gate_open_alight := 0.0
var gate_target_alight := 0.0

var camera: Camera3D
var player_pos := Vector3(-8.0, PLATFORM_Y, 5.6)
var yaw := -0.5
var pitch := -0.08
var mouse_captured := false

var hud_objective: Label
var hud_prompt: Label
var hud_message: Label
var hud_pedal_bg: ColorRect
var hud_pedal_fill: ColorRect
var hud_rating: Label
var hud_rating_flash: Label
var hud_cross: Label
var message_timer := 0.0
var interact_kind := ""
var interact_index := -1
const PANEL_POS := Vector3(6.4, PLATFORM_Y, 2.45)
var panel_buttons := {}   # kind -> {pos, base, normal, mat, node, press, color}
var panel_lamps := {}     # name -> material
var panel_display: Label3D

var shot_mode := 0
var shot_out := ""
var shot_frames := 0
var autotest := false
var autotest_timer := 0.0
var autotest_step := 0
var movie_mode := false
var movie_frame := 0
var movie_phase := 0
var movie_phase_frame := 0
var movie_bar_index := 0
var movie_look := Vector3.ZERO
var movie_snap := true
var movie_ride_cut := false
var hud_layer: CanvasLayer
var font: Font
var sign_font: Font  # Noto Serif CJK JP Bold subset (OFL) for carved sign lettering

var rng := RandomNumberGenerator.new()

# Switchback queue path: entrance (south-east) -> switchbacks -> station ramp -> platform.
const QUEUE_PATH: Array[Vector3] = [
	Vector3(10.5, 0, 18.8), Vector3(10.5, 0, 15.4), Vector3(-8.8, 0, 15.4),
	Vector3(-8.8, 0, 13.5), Vector3(8.8, 0, 13.5), Vector3(8.8, 0, 11.6),
	Vector3(-9.6, 0, 11.6), Vector3(-11.0, 0, 10.1),
	Vector3(-11.0, PLATFORM_Y, 8.3), Vector3(-9.4, PLATFORM_Y, 6.9),
]

func _queue_total() -> float:
	var total := 0.0
	for i in QUEUE_PATH.size() - 1:
		total += QUEUE_PATH[i].distance_to(QUEUE_PATH[i + 1])
	return total

func _queue_pos_at(d: float) -> Vector3:
	var acc := 0.0
	for i in QUEUE_PATH.size() - 1:
		var seg := QUEUE_PATH[i].distance_to(QUEUE_PATH[i + 1])
		if d <= acc + seg:
			return QUEUE_PATH[i].lerp(QUEUE_PATH[i + 1], (d - acc) / seg)
		acc += seg
	return QUEUE_PATH[QUEUE_PATH.size() - 1]
func _ready() -> void:
	rng.seed = 20261211
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--shot="):
			shot_mode = int(arg.trim_prefix("--shot="))
		elif arg.begins_with("--out="):
			shot_out = arg.trim_prefix("--out=")
		elif arg == "--autotest":
			autotest = true
		elif arg == "--movie":
			movie_mode = true
	if ResourceLoader.exists("res://font.otf"):
		font = load("res://font.otf")
	if ResourceLoader.exists("res://font_sign.otf"):
		sign_font = load("res://font_sign.otf")
	_build_materials()
	_build_track_curve()
	_build_environment()
	_build_track_mesh()
	_build_station()
	_build_bicycle()
	_build_train()
	_build_passengers()
	_build_hud()
	_update_train_transform()
	if autotest:
		Engine.time_scale = 6.0
		print("[autotest] start, track length=", track_length)
	if shot_mode > 0:
		_setup_shot(shot_mode)
		if shot_mode >= 6 and shot_mode <= 8:
			hud_layer.visible = false
	if movie_mode:
		hud_layer.visible = false
		camera.global_position = Vector3(13.5, 5.4, 14.5)
		movie_look = Vector3(-1.0, 1.2, 1.5)
		camera.look_at(movie_look)
		print("[movie] start, track length=", track_length)

# ---------- helpers ----------
func mat(c: Color, rough := 0.85, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

func box(parent: Node, pos: Vector3, size: Vector3, c: Color, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = mat(c)
	mi.mesh = bm
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi

func cyl(parent: Node, pos: Vector3, radius: float, height: float, c: Color, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = height
	cm.radial_segments = 14
	cm.material = mat(c)
	mi.mesh = cm
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi

func sphere(parent: Node, pos: Vector3, radius: float, c: Color, scale_v := Vector3.ONE) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = radius
	sm.height = radius * 2.0
	sm.radial_segments = 18
	sm.rings = 12
	sm.material = mat(c)
	mi.mesh = sm
	mi.position = pos
	mi.scale = scale_v
	parent.add_child(mi)
	return mi

func capsule(parent: Node, pos: Vector3, radius: float, height: float, c: Color, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = radius
	cm.height = height
	cm.radial_segments = 12
	cm.material = mat(c)
	mi.mesh = cm
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi

func label3d(parent: Node, pos: Vector3, text: String, size := 96, c := Color.WHITE, rot_y := 0.0) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.font_size = size
	l.pixel_size = 0.006
	l.modulate = c
	l.outline_size = 10
	l.outline_modulate = Color(0.1, 0.12, 0.14, 0.9)
	if font:
		l.font = font
	l.position = pos
	l.rotation.y = rot_y
	parent.add_child(l)
	return l

# ---------- procedural materials ----------
var MATS := {}
var ferris_wheel: Node3D

func _noise_img(seed_v: int, freq: float, bright: float, contrast: float, size := 256) -> Image:
	var n := FastNoiseLite.new()
	n.seed = seed_v
	n.frequency = freq
	n.fractal_octaves = 4
	var img := n.get_seamless_image(size, size)
	img.adjust_bcs(0.34 + bright * 0.2, 0.30 + contrast * 0.22, 0.0)
	return img

func _noise_tex(seed_v: int, freq: float, bright: float, contrast: float, size := 256) -> ImageTexture:
	return ImageTexture.create_from_image(_noise_img(seed_v, freq, bright, contrast, size))

func _normal_tex(seed_v: int, freq: float, strength: float) -> ImageTexture:
	var img := _noise_img(seed_v, freq, 0.0, 1.0)
	img.bump_map_to_normal_map(strength)
	return ImageTexture.create_from_image(img)

func _pmat(c: Color, rough := 0.85, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

func _tmat(tex: Texture2D, c: Color, rough := 0.9, metal := 0.0, uv := Vector3.ONE, ntex: Texture2D = null) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = tex
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	m.uv1_scale = uv
	m.texture_repeat = 1  # TEXTURE_REPEAT_ENABLED
	if ntex:
		m.normal_enabled = true
		m.normal_texture = ntex
		m.normal_scale = 0.55
	return m

func _facade_tex(base: Color, win: Color, cols: int, rows: int, seed_v: int) -> ImageTexture:
	var img := Image.create(256, 256, false, Image.FORMAT_RGB8)
	img.fill(base)
	var r := RandomNumberGenerator.new()
	r.seed = seed_v
	var cw := 256.0 / cols
	var ch := 256.0 / rows
	for row in rows:
		img.fill_rect(Rect2i(0, int(row * ch), 256, 2), base.darkened(0.18))
		for col in cols:
			var x := int(col * cw + cw * 0.22)
			var y := int(row * ch + ch * 0.20)
			var w := int(cw * 0.56)
			var h := int(ch * 0.58)
			var wc := win.lerp(Color(0.62, 0.72, 0.80), r.randf() * 0.38)
			if r.randf() < 0.08:
				wc = Color(0.92, 0.78, 0.52)
			img.fill_rect(Rect2i(x - 1, y - 1, w + 2, h + 2), base.darkened(0.30))
			img.fill_rect(Rect2i(x, y, w, h), wc)
			img.fill_rect(Rect2i(x, y, w, 2), wc.lightened(0.35))
	return ImageTexture.create_from_image(img)

func _brick_tex() -> ImageTexture:
	var img := Image.create(256, 256, false, Image.FORMAT_RGB8)
	img.fill(Color(0.46, 0.30, 0.24))
	var r := RandomNumberGenerator.new()
	r.seed = 777
	for row in 16:
		var y := row * 16
		img.fill_rect(Rect2i(0, y, 256, 2), Color(0.56, 0.51, 0.45))
		var off := 32 if row % 2 == 0 else 0
		for col in 5:
			var x := (col * 64 + off) % 256
			img.fill_rect(Rect2i(x, y, 2, 16), Color(0.56, 0.51, 0.45))
		for i in 26:
			img.fill_rect(Rect2i(r.randi_range(0, 250), y + r.randi_range(2, 12), r.randi_range(3, 9), 2),
				Color(0.45, 0.30, 0.25).lerp(Color(0.62, 0.44, 0.34), r.randf()))
	return ImageTexture.create_from_image(img)

func _paving_tex() -> ImageTexture:
	var img := _noise_img(4242, 0.055, 0.30, 0.55)
	img.convert(Image.FORMAT_RGB8)
	for i in range(0, 257, 64):
		img.fill_rect(Rect2i(i - 1, 0, 2, 256), Color(0.70, 0.69, 0.65))
		img.fill_rect(Rect2i(0, i - 1, 256, 2), Color(0.70, 0.69, 0.65))
	return ImageTexture.create_from_image(img)

func _wood_tex() -> ImageTexture:
	var img := Image.create(256, 256, false, Image.FORMAT_RGB8)
	var r := RandomNumberGenerator.new()
	r.seed = 31337
	for band in 6:
		var y := band * 43
		var c := Color(0.48, 0.34, 0.20).lerp(Color(0.60, 0.44, 0.27), r.randf())
		img.fill_rect(Rect2i(0, y, 256, 43), c)
		img.fill_rect(Rect2i(0, y, 256, 3), Color(0.30, 0.20, 0.12))
		for i in 34:
			var gy := y + r.randi_range(5, 38)
			img.fill_rect(Rect2i(r.randi_range(0, 180), gy, r.randi_range(30, 76), 1),
				c.darkened(r.randf_range(0.10, 0.30)))
	return ImageTexture.create_from_image(img)

func _roof_tex() -> ImageTexture:
	var img := Image.create(256, 256, false, Image.FORMAT_RGB8)
	img.fill(Color(0.13, 0.28, 0.31))
	var r := RandomNumberGenerator.new()
	r.seed = 909
	for i in range(0, 257, 32):
		img.fill_rect(Rect2i(i, 0, 3, 256), Color(0.11, 0.22, 0.24))
		img.fill_rect(Rect2i(i + 3, 0, 2, 256), Color(0.26, 0.44, 0.46))
	for i in 300:
		var v := r.randf_range(-0.05, 0.05)
		img.fill_rect(Rect2i(r.randi_range(0, 252), r.randi_range(0, 252), 4, 4),
			Color(0.17 + v, 0.33 + v, 0.36 + v))
	return ImageTexture.create_from_image(img)

func _chainlink_tex() -> ImageTexture:
	var img := Image.create(128, 128, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for y in 128:
		for x in 128:
			if (x + y) % 16 < 2 or (x - y + 128) % 16 < 2:
				img.set_pixel(x, y, Color(0.62, 0.65, 0.68, 1.0))
	return ImageTexture.create_from_image(img)


func _sign_stone_tex() -> ImageTexture:
	# weathered sandstone slab: block joints, chisel speckle, cracks, moss
	var img := Image.create(512, 256, false, Image.FORMAT_RGB8)
	var r := RandomNumberGenerator.new()
	r.seed = 20261213
	img.fill(Color(0.50, 0.43, 0.32))
	for i in 2600:
		var v := r.randf_range(-0.09, 0.09)
		img.fill_rect(Rect2i(r.randi_range(0, 506), r.randi_range(0, 250),
			r.randi_range(2, 7), r.randi_range(2, 5)),
			Color(0.50 + v, 0.43 + v * 0.9, 0.32 + v * 0.7))
	# horizontal block joints
	for jy in [64, 128, 192]:
		img.fill_rect(Rect2i(0, jy, 512, 3), Color(0.30, 0.25, 0.18))
		img.fill_rect(Rect2i(0, jy + 3, 512, 2), Color(0.62, 0.55, 0.42))
	for jx in [128, 320]:
		img.fill_rect(Rect2i(jx, 0, 3, 64), Color(0.42, 0.36, 0.27))
		img.fill_rect(Rect2i(jx + 170, 128, 3, 64), Color(0.42, 0.36, 0.27))
	# carved inner groove border
	for t in 3:
		var m := 14 + t * 3
		var gc := Color(0.28, 0.23, 0.16) if t == 0 else Color(0.66, 0.58, 0.44)
		img.fill_rect(Rect2i(m, m, 512 - m * 2, 2), gc)
		img.fill_rect(Rect2i(m, 256 - m - 2, 512 - m * 2, 2), gc)
		img.fill_rect(Rect2i(m, m, 2, 256 - m * 2), gc)
		img.fill_rect(Rect2i(512 - m - 2, m, 2, 256 - m * 2), gc)
	# cracks: dark random walks
	for c in 7:
		var px := r.randi_range(20, 490)
		var py := r.randi_range(0, 60) if c % 2 == 0 else r.randi_range(190, 250)
		for s in r.randi_range(14, 30):
			img.fill_rect(Rect2i(px, py, 2, 3), Color(0.30, 0.25, 0.18))
			px += r.randi_range(-4, 4)
			py += r.randi_range(1, 6) if c % 2 == 0 else -r.randi_range(1, 6)
			px = clampi(px, 2, 508)
			py = clampi(py, 2, 252)
	# moss blotches creeping from the edges
	for i in 110:
		var edge := r.randi_range(0, 3)
		var mx := r.randi_range(0, 505)
		var my := r.randi_range(0, 249)
		if edge == 0:
			my = r.randi_range(0, 34)
		elif edge == 1:
			my = r.randi_range(218, 249)
		elif edge == 2:
			mx = r.randi_range(0, 40)
		else:
			mx = r.randi_range(468, 505)
		var g := r.randf_range(0.22, 0.36)
		img.fill_rect(Rect2i(mx, my, r.randi_range(2, 6), r.randi_range(2, 5)),
			Color(g * 0.62, g, g * 0.45))
	return ImageTexture.create_from_image(img)

# ---------- carved signs ----------
func _carved_text(parent: Node, pos: Vector3, text: String, height: float,
		rot_y := 0.0, material: Material = null) -> Node3D:
	# Real extruded lettering (TextMesh) in gilt metal over a dark bronze
	# shadow layer, so the glyphs catch light like carved, gold-filled stone.
	var root := Node3D.new()
	root.position = pos
	root.rotation.y = rot_y
	parent.add_child(root)
	var depth := height * 0.20
	for layer in 2:
		var tm := TextMesh.new()
		tm.text = text
		if sign_font:
			tm.font = sign_font
		elif font:
			tm.font = font
		tm.font_size = 256
		tm.pixel_size = height / 128.0
		tm.depth = depth
		tm.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		tm.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		tm.material = MATS["bronze_dark"] if layer == 0 else (material if material else MATS["gold_letter"])
		var mi := MeshInstance3D.new()
		mi.mesh = tm
		if layer == 0:
			mi.scale = Vector3(1.045, 1.07, 1.0)
			mi.position = Vector3(0, -height * 0.035, -depth * 0.62)
		root.add_child(mi)
	return root

func _sign_board(parent: Node, pos: Vector3, w: float, h: float, rot_y := 0.0,
		dark := false) -> Node3D:
	# Stone slab in a heavy timber frame: gilt corner brackets + bolts,
	# moss at the corners, a vine creeping over one edge. Front faces +Z.
	var root := Node3D.new()
	root.position = pos
	root.rotation.y = rot_y
	parent.add_child(root)
	var slab: Material = MATS["sign_stone_dark"] if dark else MATS["sign_stone"]
	boxm(root, Vector3(0, 0, -0.055), Vector3(w + 0.10, h + 0.10, 0.09), MATS["stone_dark"])
	boxm(root, Vector3(0, 0, 0.0), Vector3(w, h, 0.15), slab)
	# timber frame
	var ft := minf(0.13, h * 0.16)
	boxm(root, Vector3(0, h * 0.5 + ft * 0.32, 0.02), Vector3(w + ft * 1.7, ft, 0.20), MATS["wood_dark"])
	boxm(root, Vector3(0, -h * 0.5 - ft * 0.32, 0.02), Vector3(w + ft * 1.7, ft, 0.20), MATS["wood_dark"])
	boxm(root, Vector3(-w * 0.5 - ft * 0.32, 0, 0.02), Vector3(ft, h, 0.20), MATS["wood_dark"])
	boxm(root, Vector3(w * 0.5 + ft * 0.32, 0, 0.02), Vector3(ft, h, 0.20), MATS["wood_dark"])
	# corner brackets + bolts
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			var cx: float = sx * (w * 0.5 + ft * 0.32)
			var cy: float = sy * (h * 0.5 + ft * 0.32)
			boxm(root, Vector3(cx, cy, 0.13), Vector3(ft * 1.5, ft * 1.5, 0.035), MATS["bronze_dark"])
			cylm(root, Vector3(cx, cy, 0.16), 0.030, 0.030, 0.035, MATS["gold_letter"],
				Vector3(PI / 2, 0, 0), 12)
	# moss + vine over the top-left corner
	spherem(root, Vector3(-w * 0.42, h * 0.5 + ft * 0.4, 0.06), 0.13, MATS["moss"],
		Vector3(1.6, 0.45, 0.8))
	spherem(root, Vector3(w * 0.38, -h * 0.5 - ft * 0.35, 0.05), 0.11, MATS["moss"],
		Vector3(1.5, 0.4, 0.8))
	var vine_top := Vector3(-w * 0.5 - ft * 0.3, h * 0.5 + ft * 0.5, 0.10)
	var vine_mid := vine_top + Vector3(0.10, -h * 0.34, 0.03)
	var vine_tip := vine_mid + Vector3(-0.06, -h * 0.30, 0.02)
	beam(root, vine_top, vine_mid, 0.022, MATS["foliage3"], 6)
	beam(root, vine_mid, vine_tip, 0.018, MATS["foliage3"], 6)
	for t in [0.25, 0.55, 0.85]:
		var lp := vine_top.lerp(vine_tip, t)
		spherem(root, lp + Vector3(0.07, 0, 0.03), 0.075, MATS["foliage2"],
			Vector3(1.25, 0.5, 0.7))
	return root

func _sign_chains(parent: Node, top_y: float, board_top: Vector3, spread: float) -> void:
	# two hanging chains (alternating links) from a beam down to a sign board
	for sx in [-1.0, 1.0]:
		var from := Vector3(board_top.x + sx * spread, top_y, board_top.z)
		var to := Vector3(board_top.x + sx * spread * 0.92, board_top.y, board_top.z)
		var n := maxi(2, int(from.distance_to(to) / 0.085))
		for i in n:
			var p := from.lerp(to, (float(i) + 0.5) / float(n))
			var link := MeshInstance3D.new()
			var tor := TorusMesh.new()
			tor.inner_radius = 0.026
			tor.outer_radius = 0.042
			tor.material = MATS["steel_dark"]
			link.mesh = tor
			link.position = p
			link.rotation.y = PI / 2 if i % 2 == 0 else 0.0
			parent.add_child(link)

func _sign_glow(pos: Vector3, energy := 0.55, range_m := 6.5) -> void:
	# warm lantern light so the gilt lettering glints (no shadows: llvmpipe)
	var omni := OmniLight3D.new()
	omni.position = pos
	omni.light_color = Color(1.0, 0.80, 0.52)
	omni.light_energy = energy
	omni.omni_range = range_m
	omni.omni_attenuation = 1.4
	omni.shadow_enabled = false
	add_child(omni)

func _build_materials() -> void:
	var grass_n := _normal_tex(101, 0.09, 1.6)
	var conc_n := _normal_tex(202, 0.05, 1.0)
	MATS["grass"] = _tmat(_noise_tex(11, 0.045, 0.22, 0.85), Color(0.30, 0.54, 0.22), 1.0, 0.0, Vector3(90, 90, 1), grass_n)
	MATS["grass_park"] = _tmat(_noise_tex(12, 0.06, 0.24, 0.8), Color(0.37, 0.59, 0.27), 1.0, 0.0, Vector3(26, 26, 1), grass_n)
	MATS["gravel"] = _tmat(_noise_tex(21, 0.14, 0.18, 0.95), Color(0.74, 0.68, 0.56), 1.0, 0.0, Vector3(30, 22, 1), conc_n)
	MATS["asphalt"] = _tmat(_noise_tex(31, 0.11, 0.10, 0.7), Color(0.34, 0.34, 0.36), 0.96, 0.0, Vector3(40, 4, 1), conc_n)
	MATS["sidewalk"] = _tmat(_paving_tex(), Color(0.84, 0.82, 0.76), 0.94, 0.0, Vector3(30, 3, 1), conc_n)
	MATS["plaza"] = _tmat(_paving_tex(), Color(0.90, 0.85, 0.76), 0.94, 0.0, Vector3(26, 12, 1), conc_n)
	MATS["platform_top"] = _tmat(_paving_tex(), Color(0.78, 0.76, 0.71), 0.92, 0.0, Vector3(22, 7, 1), conc_n)
	MATS["concrete"] = _tmat(_noise_tex(41, 0.05, 0.30, 0.55), Color(0.78, 0.77, 0.73), 0.95, 0.0, Vector3(6, 2, 1), conc_n)
	MATS["concrete_dark"] = _tmat(_noise_tex(42, 0.06, 0.22, 0.6), Color(0.58, 0.57, 0.54), 0.97, 0.0, Vector3(4, 2, 1), conc_n)
	MATS["wood"] = _tmat(_wood_tex(), Color(1, 1, 1), 0.88)
	MATS["wood_dark"] = _tmat(_wood_tex(), Color(0.48, 0.42, 0.37), 0.92)
	MATS["bark"] = _tmat(_noise_tex(51, 0.10, 0.12, 0.9), Color(0.44, 0.34, 0.23), 1.0, 0.0, Vector3(2, 3, 1))
	MATS["foliage1"] = _tmat(_noise_tex(61, 0.16, 0.16, 1.05), Color(0.26, 0.52, 0.20), 1.0, 0.0, Vector3(3, 3, 1))
	MATS["foliage2"] = _tmat(_noise_tex(62, 0.15, 0.18, 1.0), Color(0.34, 0.60, 0.22), 1.0, 0.0, Vector3(3, 3, 1))
	MATS["foliage3"] = _tmat(_noise_tex(63, 0.17, 0.14, 1.05), Color(0.20, 0.46, 0.20), 1.0, 0.0, Vector3(3, 3, 1))
	MATS["conifer"] = _tmat(_noise_tex(64, 0.18, 0.12, 1.0), Color(0.16, 0.38, 0.22), 1.0, 0.0, Vector3(3, 3, 1))
	MATS["roof"] = _tmat(_roof_tex(), Color(1, 1, 1), 0.62, 0.15, Vector3(10, 4, 1))
	MATS["roof_under"] = _pmat(Color(0.82, 0.83, 0.80), 0.9)
	MATS["steel"] = _pmat(Color(0.55, 0.58, 0.62), 0.38, 0.85)
	MATS["steel_dark"] = _pmat(Color(0.28, 0.30, 0.33), 0.5, 0.7)
	MATS["rail"] = _pmat(Color(0.72, 0.74, 0.76), 0.22, 0.95)
	MATS["support"] = _tmat(_wood_tex(), Color(0.62, 0.50, 0.38), 0.92)
	MATS["support_dark"] = _tmat(_wood_tex(), Color(0.45, 0.36, 0.27), 0.94)
	MATS["white_paint"] = _pmat(Color(0.93, 0.93, 0.90), 0.6, 0.05)
	MATS["cream"] = _pmat(Color(0.94, 0.89, 0.76), 0.42, 0.08)
	MATS["red_paint"] = _pmat(Color(0.72, 0.16, 0.14), 0.30, 0.12)
	MATS["leather"] = _tmat(_noise_tex(71, 0.20, 0.10, 0.7), Color(0.24, 0.36, 0.56), 0.95)
	MATS["black"] = _pmat(Color(0.13, 0.13, 0.14), 0.7, 0.2)
	MATS["tire"] = _pmat(Color(0.10, 0.10, 0.11), 0.95)
	MATS["glass"] = _pmat(Color(0.35, 0.48, 0.58), 0.12, 0.6)
	MATS["yellow"] = _pmat(Color(0.88, 0.70, 0.18), 0.8)
	MATS["orange"] = _pmat(Color(0.85, 0.50, 0.16), 0.55, 0.2)
	MATS["teal_paint"] = _pmat(Color(0.16, 0.42, 0.45), 0.45, 0.3)
	MATS["facade1"] = _tmat(_facade_tex(Color(0.60, 0.53, 0.43), Color(0.16, 0.26, 0.36), 8, 10, 1001), Color(1, 1, 1), 0.85)
	MATS["facade2"] = _tmat(_facade_tex(Color(0.48, 0.54, 0.60), Color(0.12, 0.22, 0.34), 10, 12, 1002), Color(1, 1, 1), 0.6, 0.2)
	MATS["facade3"] = _tmat(_facade_tex(Color(0.66, 0.61, 0.52), Color(0.18, 0.30, 0.40), 7, 9, 1003), Color(1, 1, 1), 0.88)
	MATS["brick"] = _tmat(_brick_tex(), Color(1, 1, 1), 0.92, 0.0, Vector3(4, 4, 1))
	var cl := _tmat(_chainlink_tex(), Color(1, 1, 1), 0.45, 0.7, Vector3(24, 1.4, 1))
	cl.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	cl.alpha_scissor_threshold = 0.45
	cl.cull_mode = BaseMaterial3D.CULL_DISABLED
	MATS["chainlink"] = cl
	# ancient-ruins expedition palette
	MATS["stone"] = _tmat(_noise_tex(81, 0.07, 0.20, 0.8), Color(0.72, 0.66, 0.55), 0.97, 0.0, Vector3(3, 3, 1), conc_n)
	MATS["stone_dark"] = _tmat(_noise_tex(82, 0.08, 0.16, 0.85), Color(0.55, 0.50, 0.42), 0.98, 0.0, Vector3(3, 3, 1), conc_n)
	MATS["sandstone"] = _tmat(_paving_tex(), Color(0.82, 0.72, 0.54), 0.95, 0.0, Vector3(18, 6, 1), conc_n)
	MATS["dirt"] = _tmat(_noise_tex(83, 0.10, 0.16, 0.9), Color(0.62, 0.52, 0.38), 1.0, 0.0, Vector3(24, 18, 1), conc_n)
	MATS["canvas"] = _tmat(_noise_tex(84, 0.16, 0.10, 0.6), Color(0.78, 0.70, 0.54), 0.95)
	MATS["thatch"] = _tmat(_noise_tex(85, 0.22, 0.14, 1.0), Color(0.66, 0.55, 0.34), 1.0, 0.0, Vector3(8, 3, 1))
	MATS["bamboo"] = _pmat(Color(0.72, 0.62, 0.38), 0.85)
	MATS["gold"] = _pmat(Color(0.85, 0.64, 0.22), 0.35, 0.75)
	MATS["moss"] = _tmat(_noise_tex(86, 0.18, 0.14, 1.0), Color(0.32, 0.52, 0.26), 1.0, 0.0, Vector3(2, 2, 1))
	MATS["leather"] = _tmat(_noise_tex(87, 0.18, 0.08, 0.6), Color(0.48, 0.32, 0.20), 0.82)
	MATS["rope"] = _pmat(Color(0.70, 0.60, 0.42), 0.95)
	# carved-sign palette: cracked/mossy stone slab, gilt lettering, dark bronze
	var sign_n := _normal_tex(91, 0.09, 1.3)
	MATS["sign_stone"] = _tmat(_sign_stone_tex(), Color(0.92, 0.88, 0.82), 0.96, 0.0, Vector3.ONE, sign_n)
	MATS["sign_stone_dark"] = _tmat(_sign_stone_tex(), Color(0.62, 0.58, 0.52), 0.97, 0.0, Vector3.ONE, sign_n)
	MATS["gold_letter"] = _pmat(Color(1.0, 0.78, 0.34), 0.28, 0.70)
	MATS["gold_letter"].emission_enabled = true
	MATS["gold_letter"].emission = Color(0.85, 0.58, 0.18)
	MATS["gold_letter"].emission_energy_multiplier = 0.22
	MATS["bronze_dark"] = _pmat(Color(0.30, 0.21, 0.11), 0.45, 0.75)
	MATS["vermilion_letter"] = _pmat(Color(0.82, 0.30, 0.16), 0.38, 0.55)
	MATS["brass_plate"] = _pmat(Color(0.72, 0.55, 0.26), 0.32, 0.85)

func boxm(parent: Node, pos: Vector3, size: Vector3, material: Material, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = material
	mi.mesh = bm
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi

func cylm(parent: Node, pos: Vector3, r_top: float, r_bot: float, height: float, material: Material, rot := Vector3.ZERO, seg := 14) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r_top
	cm.bottom_radius = r_bot
	cm.height = height
	cm.radial_segments = seg
	cm.material = material
	mi.mesh = cm
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi

func spherem(parent: Node, pos: Vector3, radius: float, material: Material, scale_v := Vector3.ONE) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = radius
	sm.height = radius * 2.0
	sm.radial_segments = 20
	sm.rings = 12
	sm.material = material
	mi.mesh = sm
	mi.position = pos
	mi.scale = scale_v
	parent.add_child(mi)
	return mi

func beam(parent: Node, p1: Vector3, p2: Vector3, r: float, material: Material, seg := 10) -> MeshInstance3D:
	var dir := p2 - p1
	var len := dir.length()
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r
	cm.bottom_radius = r
	cm.height = len
	cm.radial_segments = seg
	cm.material = material
	mi.mesh = cm
	mi.position = (p1 + p2) * 0.5
	if len > 0.001:
		mi.basis = Basis(Quaternion(Vector3.UP, dir / len))
	parent.add_child(mi)
	return mi

# ---------- track ----------
func _build_track_curve() -> void:
	# Small kiddie coaster: short lift (~4m), one small drop, one gentle hill, back to station.
	var pts: Array[Vector3] = [
		Vector3(-8, 1, 0), Vector3(-4, 1, 0), Vector3(0, 1, 0), Vector3(4, 1, 0), Vector3(8, 1, 0),
		Vector3(12, 1.2, -2.5), Vector3(14.5, 2.0, -6.5),
		Vector3(15.5, 3.6, -11), Vector3(15.5, 5.0, -16),
		Vector3(13, 4.8, -20), Vector3(9, 2.0, -21.5),
		Vector3(4.5, 1.7, -20), Vector3(0, 3.0, -18.5),
		Vector3(-4.5, 1.8, -19.5), Vector3(-9, 1.6, -17),
		Vector3(-13, 1.3, -12), Vector3(-14.5, 1.1, -6.5), Vector3(-12, 1, -2.5),
	]
	curve.bake_interval = 0.25
	var n := pts.size()
	for i in n + 1:
		var p := pts[i % n]
		var prev := pts[(i - 1 + n) % n]
		var next := pts[(i + 1) % n]
		var tangent := (next - prev).normalized()
		var hl := minf(p.distance_to(prev), p.distance_to(next)) * 0.32
		curve.add_point(p, -tangent * hl, tangent * hl)
	track_length = curve.get_baked_length()
	station_s = curve.get_closest_offset(Vector3(0, 1, 0))
	lift_start_s = curve.get_closest_offset(Vector3(14.5, 2.0, -6.5))
	lift_top_s = curve.get_closest_offset(Vector3(15.5, 5.0, -16))
	train_s = station_s

func _sample(s: float) -> Vector3:
	return curve.sample_baked(fmod(s + track_length, track_length))

func _tangent(s: float) -> Vector3:
	return (_sample(s + 0.6) - _sample(s - 0.6)).normalized()

func _build_track_mesh() -> void:
	# rails
	var rail_mesh := BoxMesh.new()
	rail_mesh.size = Vector3(0.075, 0.12, 0.92)
	rail_mesh.material = MATS["rail"]
	var step := 0.8
	var count := int(track_length / step)
	for side_sign in [-1.0, 1.0]:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = rail_mesh
		mm.instance_count = count
		for i in count:
			var s := float(i) * step
			var p := _sample(s)
			var t := _tangent(s)
			var side := t.cross(Vector3.UP).normalized()
			var up := side.cross(t).normalized()
			mm.set_instance_transform(i, Transform3D(Basis(side, up, -t), p + side * 0.45 * side_sign + up * 0.10))
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mmi)
	# sleepers (wood ties)
	var sl_mesh := BoxMesh.new()
	sl_mesh.size = Vector3(1.5, 0.09, 0.27)
	sl_mesh.material = MATS["wood_dark"]
	var sstep := 0.85
	var scount := int(track_length / sstep)
	var smm := MultiMesh.new()
	smm.transform_format = MultiMesh.TRANSFORM_3D
	smm.mesh = sl_mesh
	smm.instance_count = scount
	for i in scount:
		var s := float(i) * sstep
		var p := _sample(s)
		var t := _tangent(s)
		var side := t.cross(Vector3.UP).normalized()
		var up := side.cross(t).normalized()
		smm.set_instance_transform(i, Transform3D(Basis(side, up, -t), p + up * 0.0))
	var smmi := MultiMeshInstance3D.new()
	smmi.multimesh = smm
	smmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(smmi)
	# centre spine under the ties
	var spine_mesh := BoxMesh.new()
	spine_mesh.size = Vector3(0.34, 0.16, 0.92)
	spine_mesh.material = MATS["support_dark"]
	var pmm := MultiMesh.new()
	pmm.transform_format = MultiMesh.TRANSFORM_3D
	pmm.mesh = spine_mesh
	pmm.instance_count = count
	for i in count:
		var s := float(i) * step
		var p := _sample(s)
		var t := _tangent(s)
		var side := t.cross(Vector3.UP).normalized()
		var up := side.cross(t).normalized()
		pmm.set_instance_transform(i, Transform3D(Basis(side, up, -t), p - up * 0.13))
	var pmmi := MultiMeshInstance3D.new()
	pmmi.multimesh = pmm
	pmmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(pmmi)
	# A-frame supports with cross bracing + concrete footings
	var s := 2.0
	while s < track_length:
		var p := _sample(s)
		var t := _tangent(s)
		var side := t.cross(Vector3.UP).normalized()
		side.y = 0.0
		side = side.normalized()
		if p.y > 1.7:
			var top := p + Vector3(0, -0.22, 0)
			var spread := clampf(0.55 + p.y * 0.16, 0.7, 1.5)
			var foot_l := Vector3(p.x, 0.0, p.z) + side * spread
			var foot_r := Vector3(p.x, 0.0, p.z) - side * spread
			beam(self, foot_l + Vector3(0, 0.15, 0), top, 0.11, MATS["support"])
			beam(self, foot_r + Vector3(0, 0.15, 0), top, 0.11, MATS["support"])
			var mid_y := top.y * 0.52
			var ml := foot_l.lerp(top, 0.52)
			var mr := foot_r.lerp(top, 0.52)
			beam(self, ml, mr, 0.055, MATS["support_dark"])
			beam(self, foot_l + Vector3(0, 0.2, 0), mr, 0.04, MATS["support_dark"])
			beam(self, foot_r + Vector3(0, 0.2, 0), ml, 0.04, MATS["support_dark"])
			boxm(self, foot_l + Vector3(0, 0.14, 0), Vector3(0.8, 0.28, 0.8), MATS["stone"])
			boxm(self, foot_r + Vector3(0, 0.14, 0), Vector3(0.8, 0.28, 0.8), MATS["stone"])
			beam(self, top - side * 0.75, top + side * 0.75, 0.07, MATS["support_dark"])
		s += 4.4
	# chain lift: centre channel, chain strip, anti-rollback teeth, side catwalk
	var lift_len := fmod(lift_top_s - lift_start_s + track_length, track_length)
	var ls := 0.0
	var prev_rail_l := Vector3.ZERO
	var prev_rail_r := Vector3.ZERO
	var first := true
	while ls < lift_len:
		var ss := lift_start_s + ls
		var p := _sample(ss)
		var t := _tangent(ss)
		var side := t.cross(Vector3.UP).normalized()
		var up := side.cross(t).normalized()
		var basis := Basis(side, up, -t)
		var chan := boxm(self, p + up * 0.02, Vector3(0.30, 0.07, 0.95), MATS["steel_dark"])
		chan.basis = basis
		var chain := boxm(self, p + up * 0.075, Vector3(0.13, 0.035, 0.95), MATS["black"])
		chain.basis = basis
		if int(ls * 2.0) % 2 == 0:
			var tooth := boxm(self, p + side * 0.30 + up * 0.06, Vector3(0.10, 0.10, 0.16), MATS["steel"])
			tooth.basis = basis
		# catwalk planks on the outer side + handrail
		var walk_c := p + side * 1.05 - up * 0.05
		var plank := boxm(self, walk_c, Vector3(0.62, 0.05, 0.95), MATS["wood_dark"])
		plank.basis = basis
		var rail_top := walk_c + side * 0.28 + Vector3(0, 0.95, 0)
		var rail_mid := walk_c + side * 0.28 + Vector3(0, 0.5, 0)
		beam(self, walk_c + side * 0.28, rail_top, 0.03, MATS["steel"])
		if not first:
			beam(self, prev_rail_l, rail_top, 0.028, MATS["steel"])
			beam(self, prev_rail_r, rail_mid, 0.022, MATS["steel"])
		prev_rail_l = rail_top
		prev_rail_r = rail_mid
		first = false
		ls += 0.9
	# lift motor housing at the crest
	var crest := _sample(lift_top_s)
	var motor := crest + Vector3(2.1, -0.9, 0.6)
	boxm(self, motor, Vector3(1.3, 1.0, 1.4), MATS["wood_dark"])
	boxm(self, motor + Vector3(0, 0.58, 0), Vector3(1.5, 0.14, 1.6), MATS["thatch"])
	for lx in [-0.5, 0.5]:
		for lz in [-0.55, 0.55]:
			beam(self, motor + Vector3(lx, -0.4, lz), Vector3(motor.x + lx, 0.05, motor.z + lz), 0.06, MATS["support_dark"])
	# station brake fins
	for i in 7:
		var bs := station_s - 7.5 + float(i) * 1.1
		var bp := _sample(bs)
		boxm(self, bp + Vector3(0, 0.02, 0), Vector3(0.08, 0.30, 0.8), MATS["steel_dark"])


# ---------- environment / station ----------
func _build_environment() -> void:
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, -38, 0)
	sun.light_color = Color(1.0, 0.96, 0.88)
	sun.light_energy = 1.10
	sun.light_angular_distance = 0.7
	sun.shadow_enabled = not autotest  # logic test: skip shadow pass on llvmpipe
	sun.directional_shadow_max_distance = 170.0
	sun.directional_shadow_blend_splits = true
	add_child(sun)
	var we := WorldEnvironment.new()
	var env := Environment.new()
	var sky := Sky.new()
	var psm := ProceduralSkyMaterial.new()
	psm.sky_top_color = Color(0.30, 0.50, 0.72)
	psm.sky_horizon_color = Color(0.78, 0.85, 0.90)
	psm.sky_curve = 0.09
	psm.ground_bottom_color = Color(0.32, 0.33, 0.31)
	psm.ground_horizon_color = Color(0.74, 0.80, 0.84)
	psm.sun_angle_max = 18.0
	psm.sun_curve = 0.06
	sky.sky_material = psm
	env.sky = sky
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.64, 0.68, 0.72)
	env.ambient_light_energy = 0.90
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.02
	env.tonemap_white = 1.1
	env.adjustment_enabled = true
	env.adjustment_brightness = 1.01
	env.adjustment_contrast = 1.06
	env.adjustment_saturation = 0.94
	env.glow_enabled = true
	env.glow_intensity = 0.35
	env.glow_strength = 0.7
	env.glow_bloom = 0.04
	env.fog_enabled = true
	env.fog_light_color = Color(0.78, 0.84, 0.89)
	env.fog_light_energy = 0.9
	env.fog_sun_scatter = 0.25
	env.fog_density = 0.0011
	we.environment = env
	add_child(we)
	camera = Camera3D.new()
	camera.fov = 72.0
	camera.far = 700.0
	add_child(camera)
	# ---- ground layers: amusement-park grounds ----
	boxm(self, Vector3(0, -0.08, -20), Vector3(560, 0.14, 480), MATS["grass"])
	# jungle dirt inside the ride area
	boxm(self, Vector3(0, 0.02, -12), Vector3(40, 0.05, 28.5), MATS["dirt"])
	# main promenade south of the attraction + entrance spur
	boxm(self, Vector3(0, 0.03, 23.2), Vector3(96, 0.06, 7.2), MATS["sandstone"])
	boxm(self, Vector3(10.5, 0.035, 19.9), Vector3(4.4, 0.05, 2.6), MATS["sandstone"])
	boxm(self, Vector3(-12.8, 0.035, 20.2), Vector3(3.6, 0.05, 2.2), MATS["sandstone"])
	_build_park()
	_build_ruins()
	_build_ferris()
	_build_fence()
	_build_trees()
	_build_queue()
	_build_shop_exit()
func _street_lamp(pos: Vector3) -> void:
	cylm(self, pos + Vector3(0, 2.6, 0), 0.055, 0.075, 5.2, MATS["steel_dark"])
	var dir := 1.0 if pos.z < 30.5 else -1.0
	beam(self, pos + Vector3(0, 5.15, 0), pos + Vector3(0, 5.45, dir * 1.5), 0.045, MATS["steel_dark"])
	boxm(self, pos + Vector3(0, 5.42, dir * 1.65), Vector3(0.28, 0.10, 0.75), MATS["steel_dark"])
	var bulb := _pmat(Color(1.0, 0.94, 0.78), 0.4)
	bulb.emission_enabled = true
	bulb.emission = Color(1.0, 0.92, 0.72)
	bulb.emission_energy_multiplier = 0.7
	boxm(self, pos + Vector3(0, 5.36, dir * 1.65), Vector3(0.20, 0.04, 0.6), bulb)

func _parked_car(pos: Vector3, paint: Color) -> void:
	var car := Node3D.new()
	car.position = pos
	add_child(car)
	var pm := _pmat(paint, 0.28, 0.25)
	boxm(car, Vector3(0, 0.52, 0), Vector3(4.3, 0.62, 1.78), pm)
	boxm(car, Vector3(-0.15, 1.02, 0), Vector3(2.3, 0.55, 1.62), MATS["glass"])
	boxm(car, Vector3(-0.15, 1.33, 0), Vector3(2.15, 0.08, 1.66), pm)
	for wx in [-1.45, 1.45]:
		for wz in [-0.82, 0.82]:
			cylm(car, Vector3(wx, 0.34, wz), 0.34, 0.34, 0.22, MATS["tire"], Vector3(PI / 2, 0, 0), 18)
			cylm(car, Vector3(wx, 0.34, wz * 1.02), 0.17, 0.17, 0.23, MATS["steel"], Vector3(PI / 2, 0, 0), 12)
	boxm(car, Vector3(2.16, 0.58, -0.55), Vector3(0.06, 0.16, 0.42), MATS["cream"])
	boxm(car, Vector3(2.16, 0.58, 0.55), Vector3(0.06, 0.16, 0.42), MATS["cream"])
	boxm(car, Vector3(-2.16, 0.60, -0.55), Vector3(0.06, 0.14, 0.42), _pmat(Color(0.65, 0.16, 0.14), 0.4))
	boxm(car, Vector3(-2.16, 0.60, 0.55), Vector3(0.06, 0.14, 0.42), _pmat(Color(0.65, 0.16, 0.14), 0.4))

func _building(pos: Vector3, w: float, h: float, d: float) -> void:
	var keys := ["facade1", "facade2", "facade3", "brick"]
	var base: StandardMaterial3D = MATS[keys[rng.randi_range(0, 3)]]
	var m := base.duplicate() as StandardMaterial3D
	if keys.has("brick") and base == MATS["brick"]:
		m.uv1_scale = Vector3(maxf(1.0, w / 3.5), maxf(1.0, h / 3.5), 1)
	else:
		m.uv1_scale = Vector3(maxf(1.0, w / 17.0), maxf(1.0, h / 17.0), 1)
	boxm(self, pos + Vector3(0, h * 0.5, 0), Vector3(w, h, d), m)
	boxm(self, pos + Vector3(0, h + 0.25, 0), Vector3(w + 0.5, 0.5, d + 0.5), MATS["concrete_dark"])
	if rng.randf() < 0.45:
		boxm(self, pos + Vector3(rng.randf_range(-w * 0.25, w * 0.25), h + 1.1, rng.randf_range(-d * 0.25, d * 0.25)),
			Vector3(2.2, 1.4, 2.2), MATS["concrete"])
	if rng.randf() < 0.3:
		cylm(self, pos + Vector3(rng.randf_range(-w * 0.3, w * 0.3), h + 2.4, 0), 0.05, 0.09, 4.0, MATS["steel_dark"])

func _build_city() -> void:
	# skyline behind the coaster (backdrop for the platform view)
	for i in 26:
		var bx: float = -105.0 + i * 8.4 + rng.randf_range(-2.5, 2.5)
		var bz := rng.randf_range(-118, -76)
		_building(Vector3(bx, 0, bz), rng.randf_range(11, 19), rng.randf_range(14, 38), rng.randf_range(11, 17))
	# city across the road
	for i in 20:
		var bx: float = -95.0 + i * 10.0 + rng.randf_range(-3, 3)
		var bz := rng.randf_range(54, 96)
		_building(Vector3(bx, 0, bz), rng.randf_range(12, 20), rng.randf_range(12, 34), rng.randf_range(12, 18))
	# side streets
	for side_x in [-1.0, 1.0]:
		for i in 9:
			var bx: float = side_x * rng.randf_range(66, 104)
			var bz := -48.0 + i * 11.0 + rng.randf_range(-3, 3)
			_building(Vector3(bx, 0, bz), rng.randf_range(11, 18), rng.randf_range(12, 34), rng.randf_range(11, 16))
	# low park buildings flanking the plaza
	_building(Vector3(-41, 0, 17), 13, 7.5, 10)
	_building(Vector3(42, 0, 18), 15, 9, 11)

func _build_ferris() -> void:
	var base := Vector3(-58, 0, -64)
	var hub := base + Vector3(0, 17, 0)
	beam(self, base + Vector3(-6, 0, 0), hub, 0.35, MATS["steel"])
	beam(self, base + Vector3(6, 0, 0), hub, 0.35, MATS["steel"])
	beam(self, base + Vector3(0, 0, -5), hub, 0.28, MATS["steel_dark"])
	beam(self, base + Vector3(0, 0, 5), hub, 0.28, MATS["steel_dark"])
	ferris_wheel = Node3D.new()
	ferris_wheel.position = hub
	add_child(ferris_wheel)
	var rim := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 14.55
	tm.outer_radius = 14.95
	tm.rings = 48
	tm.ring_segments = 10
	tm.material = MATS["white_paint"]
	rim.mesh = tm
	rim.rotation.x = PI / 2
	ferris_wheel.add_child(rim)
	var rim2 := MeshInstance3D.new()
	rim2.mesh = tm
	rim2.position = Vector3(0, 0, 1.4)
	rim2.rotation.x = PI / 2
	ferris_wheel.add_child(rim2)
	rim.position = Vector3(0, 0, -1.4)
	var cabin_cols := [Color(0.72, 0.30, 0.28), Color(0.30, 0.48, 0.68), Color(0.85, 0.68, 0.30), Color(0.38, 0.62, 0.44)]
	for i in 12:
		var a := TAU * float(i) / 12.0
		var p := Vector3(cos(a) * 14.75, sin(a) * 14.75, 0)
		beam(ferris_wheel, Vector3(0, 0, -1.4), p + Vector3(0, 0, -1.4), 0.07, MATS["steel"])
		beam(ferris_wheel, Vector3(0, 0, 1.4), p + Vector3(0, 0, 1.4), 0.07, MATS["steel"])
		var cab := Node3D.new()
		cab.position = p + Vector3(0, -1.5, 0)
		ferris_wheel.add_child(cab)
		boxm(cab, Vector3(0, 0.55, 0), Vector3(0.12, 1.1, 0.12), MATS["steel_dark"])
		boxm(cab, Vector3(0, -0.35, 0), Vector3(1.9, 1.5, 1.7), _pmat(cabin_cols[i % 4], 0.45, 0.15))
		boxm(cab, Vector3(0, 0.05, 0), Vector3(1.94, 0.55, 1.74), MATS["glass"])
		boxm(cab, Vector3(0, 0.48, 0), Vector3(2.1, 0.14, 1.9), MATS["white_paint"])

func _fence_run(p1: Vector3, p2: Vector3) -> void:
	# park-style timber fence: posts + two rails
	beam(self, p1 + Vector3(0, 1.05, 0), p2 + Vector3(0, 1.05, 0), 0.05, MATS["wood_dark"])
	beam(self, p1 + Vector3(0, 0.55, 0), p2 + Vector3(0, 0.55, 0), 0.04, MATS["wood_dark"])
	var len := p1.distance_to(p2)
	var n := int(len / 2.6)
	for i in n + 1:
		var pp := p1.lerp(p2, float(i) / maxf(1.0, float(n)))
		cylm(self, pp + Vector3(0, 0.58, 0), 0.06, 0.07, 1.16, MATS["wood_dark"])
		spherem(self, pp + Vector3(0, 1.18, 0), 0.075, MATS["wood_dark"])

func _build_fence() -> void:
	_fence_run(Vector3(-19.5, 0, -25.5), Vector3(19.5, 0, -25.5))
	_fence_run(Vector3(-19.5, 0, -25.5), Vector3(-19.5, 0, 1.4))
	_fence_run(Vector3(19.5, 0, -25.5), Vector3(19.5, 0, 1.4))
	# south side with a gap where the exit path leaves the ride area
	_fence_run(Vector3(-19.5, 0, 1.4), Vector3(-16.8, 0, 1.4))
	_fence_run(Vector3(-14.4, 0, 1.4), Vector3(-12.6, 0, 1.4))
	_fence_run(Vector3(12.6, 0, 1.4), Vector3(19.5, 0, 1.4))
func _tree(pos: Vector3, scale_v: float) -> void:
	var trunk_h := 2.6 * scale_v
	cylm(self, pos + Vector3(0, trunk_h * 0.5, 0), 0.13 * scale_v, 0.24 * scale_v, trunk_h, MATS["bark"], Vector3.ZERO, 10)
	if rng.randf() < 0.22:
		# conifer: stacked cones
		for i in 3:
			var r := (1.55 - i * 0.38) * scale_v
			cylm(self, pos + Vector3(0, trunk_h + (0.9 + i * 1.05) * scale_v, 0),
				0.06, r, 2.0 * scale_v, MATS["conifer"], Vector3.ZERO, 12)
		return
	for i in 3:
		var a := rng.randf() * TAU
		beam(self, pos + Vector3(0, trunk_h * 0.82, 0),
			pos + Vector3(cos(a) * 0.9 * scale_v, trunk_h + 0.75 * scale_v, sin(a) * 0.9 * scale_v),
			0.07 * scale_v, MATS["bark"], 8)
	var keys := ["foliage1", "foliage2", "foliage3"]
	var blobs := rng.randi_range(4, 6)
	for i in blobs:
		var off := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-0.25, 0.85), rng.randf_range(-1.0, 1.0)) * scale_v
		var r := rng.randf_range(1.05, 1.6) * scale_v
		spherem(self, pos + Vector3(0, trunk_h + 1.15 * scale_v, 0) + off, r,
			MATS[keys[rng.randi_range(0, 2)]], Vector3(1.08, 0.86, 1.08))

func _build_trees() -> void:
	var placed := 0
	var guard := 0
	while placed < 92 and guard < 900:
		guard += 1
		var tx := rng.randf_range(-78, 78)
		var tz := rng.randf_range(-62, 34)
		# keep clear of queue, promenade, shop, exit path and platforms
		if tz > 9.0 and tz < 27.5 and absf(tx) < 34.0:
			continue
		if tx > -18.5 and tx < -13.5 and tz > -5.0 and tz < 20.0:
			continue
		if absf(tx) < 21.0 and tz > -27.0 and tz < 10.0:
			# inside the ride area: jungle planting, clear of the track
			if rng.randf() > 0.42:
				continue
			var cp := curve.get_closest_point(Vector3(tx, 1, tz))
			if Vector2(cp.x - tx, cp.z - tz).length() < 4.4:
				continue
			if absf(tx) < 13.5 and tz > -6.0:
				continue
			if rng.randf() < 0.45:
				_palm(Vector3(tx, 0, tz), rng.randf_range(0.8, 1.15))
			else:
				_tree(Vector3(tx, 0, tz), rng.randf_range(0.6, 0.95))
			placed += 1
			continue
		if rng.randf() < 0.30:
			_palm(Vector3(tx, 0, tz), rng.randf_range(0.9, 1.35))
		else:
			_tree(Vector3(tx, 0, tz), rng.randf_range(0.9, 1.55))
		placed += 1
	# palms flanking the promenade
	for tx in range(-40, 41, 10):
		_palm(Vector3(tx + rng.randf_range(-1, 1), 0, 27.6), rng.randf_range(0.95, 1.2))
const GATE_Z := 3.1
const GATE_HALF := 0.75  # half width of each car's boarding opening

func _fence_segment(x1: float, x2: float, z: float = GATE_Z) -> void:
	# fixed platform fence between air gates: rails + vertical bars + end posts
	var w := x2 - x1
	var cx := (x1 + x2) * 0.5
	boxm(self, Vector3(cx, PLATFORM_Y + 1.08, z), Vector3(w, 0.09, 0.08), MATS["wood_dark"])
	boxm(self, Vector3(cx, PLATFORM_Y + 0.14, z), Vector3(w, 0.07, 0.06), MATS["wood_dark"])
	boxm(self, Vector3(cx, PLATFORM_Y + 0.61, z), Vector3(w, 0.05, 0.05), MATS["bamboo"])
	var n := int(w / 0.24)
	for i in n + 1:
		var bx := x1 + 0.06 + (w - 0.12) * float(i) / maxf(1.0, float(n))
		cylm(self, Vector3(bx, PLATFORM_Y + 0.61, z), 0.028, 0.028, 0.94, MATS["bamboo"], Vector3.ZERO, 8)
	for px in [x1 + 0.05, x2 - 0.05]:
		cylm(self, Vector3(px, PLATFORM_Y + 0.58, z), 0.06, 0.07, 1.16, MATS["wood_dark"])
		spherem(self, Vector3(px, PLATFORM_Y + 1.18, z), 0.07, MATS["wood_dark"])

func _gate_leaf(hinge_x: float, dir_sign: float, z: float = GATE_Z, side: float = 1.0) -> void:
	# one swinging air-gate leaf; dir_sign +1 extends toward +x from the hinge
	var pivot := Node3D.new()
	pivot.position = Vector3(hinge_x, PLATFORM_Y, z)
	add_child(pivot)
	var lw := GATE_HALF - 0.03
	var mid := dir_sign * lw * 0.5
	# frame: orange top rail, steel bottom/mid rails, outer stile
	boxm(pivot, Vector3(mid, 1.08, 0), Vector3(lw, 0.10, 0.08), MATS["wood"])
	boxm(pivot, Vector3(mid, 0.14, 0), Vector3(lw, 0.07, 0.06), MATS["wood_dark"])
	boxm(pivot, Vector3(mid, 0.61, 0), Vector3(lw, 0.05, 0.045), MATS["bamboo"])
	boxm(pivot, Vector3(dir_sign * (lw - 0.03), 0.61, 0), Vector3(0.06, 1.0, 0.06), MATS["wood_dark"])
	boxm(pivot, Vector3(dir_sign * 0.04, 0.61, 0), Vector3(0.06, 1.0, 0.06), MATS["wood_dark"])
	for i in 3:
		var bx := dir_sign * (0.20 + i * 0.19)
		cylm(pivot, Vector3(bx, 0.61, 0), 0.028, 0.028, 0.94, MATS["bamboo"], Vector3.ZERO, 8)
	# hinge barrels + a small push plate near the meeting stile
	for hy in [0.32, 0.92]:
		cylm(pivot, Vector3(0, hy, 0), 0.055, 0.055, 0.20, MATS["steel_dark"])
	boxm(pivot, Vector3(dir_sign * (lw - 0.14), 0.78, 0.045), Vector3(0.16, 0.24, 0.025), MATS["steel_dark"])
	gate_pivots.append({"pivot": pivot, "sign": -dir_sign * side, "side": side})

func _build_air_gates(side: float = 1.0) -> void:
	# theme-park air gates: fixed fence along the platform edge, with a pair of
	# swinging doors only in front of each car. side +1 boarding, -1 alighting.
	var z := GATE_Z * side
	var centers: Array = []
	for cx in CAR_OFFSETS:
		centers.append(cx)
	centers.sort()
	var edges: Array = [-12.0]
	for cx in centers:
		edges.append(cx - GATE_HALF)
		edges.append(cx + GATE_HALF)
	edges.append(12.0)
	for i in range(0, edges.size() - 1, 2):
		_fence_segment(edges[i], edges[i + 1], z)
	for ci in CAR_OFFSETS.size():
		var cx: float = CAR_OFFSETS[ci]
		for px in [cx - GATE_HALF, cx + GATE_HALF]:
			cylm(self, Vector3(px, PLATFORM_Y + 0.62, z), 0.07, 0.08, 1.24, MATS["wood_dark"])
			spherem(self, Vector3(px, PLATFORM_Y + 1.27, z), 0.08, MATS["wood_dark"])
			cylm(self, Vector3(px, PLATFORM_Y + 0.03, z), 0.17, 0.19, 0.06, MATS["stone_dark"])
		_gate_leaf(cx - GATE_HALF, 1.0, z, side)
		_gate_leaf(cx + GATE_HALF, -1.0, z, side)
		if side > 0.0:
			# carved stone car-number plate above the boarding gate
			_sign_board(self, Vector3(cx, PLATFORM_Y + 1.50, z), 0.40, 0.40)
			_carved_text(self, Vector3(cx, PLATFORM_Y + 1.50, z + 0.085), str(ci + 1), 0.30)
			for px in [cx - 0.14, cx + 0.14]:
				cylm(self, Vector3(px, PLATFORM_Y + 1.22, z), 0.025, 0.025, 0.14, MATS["wood_dark"])
# ---------- themed set dressing ----------
func _crate(pos: Vector3, sc := 0.62, rot_y := 0.0) -> void:
	var root := Node3D.new()
	root.position = pos
	root.rotation.y = rot_y
	add_child(root)
	boxm(root, Vector3(0, sc * 0.5, 0), Vector3(sc, sc, sc), MATS["wood"])
	for e in [-0.5, 0.5]:
		boxm(root, Vector3(e * sc, sc * 0.5, sc * 0.51), Vector3(0.09, sc, 0.03), MATS["wood_dark"])
		boxm(root, Vector3(0, sc * 0.5 + e * sc * 0.92, sc * 0.51), Vector3(sc, 0.09, 0.03), MATS["wood_dark"])
		boxm(root, Vector3(e * sc, sc * 0.5, -sc * 0.51), Vector3(0.09, sc, 0.03), MATS["wood_dark"])

func _barrel(pos: Vector3) -> void:
	cylm(self, pos + Vector3(0, 0.42, 0), 0.30, 0.34, 0.84, MATS["wood"], Vector3.ZERO, 16)
	for hy in [0.16, 0.68]:
		cylm(self, pos + Vector3(0, hy, 0), 0.345, 0.345, 0.06, MATS["steel_dark"], Vector3.ZERO, 16)

func _lantern_post(pos: Vector3, h := 2.5) -> void:
	cylm(self, pos + Vector3(0, h * 0.5, 0), 0.05, 0.07, h, MATS["wood_dark"])
	boxm(self, pos + Vector3(0, h + 0.16, 0), Vector3(0.34, 0.07, 0.34), MATS["wood_dark"])
	var glow := _pmat(Color(1.0, 0.82, 0.52), 0.4)
	glow.emission_enabled = true
	glow.emission = Color(1.0, 0.76, 0.42)
	glow.emission_energy_multiplier = 1.2
	boxm(self, pos + Vector3(0, h - 0.05, 0), Vector3(0.24, 0.34, 0.24), glow)
	boxm(self, pos + Vector3(0, h - 0.25, 0), Vector3(0.30, 0.05, 0.30), MATS["wood_dark"])

func _stone_tablet(pos: Vector3, rot_y := 0.0) -> void:
	var root := Node3D.new()
	root.position = pos
	root.rotation.y = rot_y
	root.rotation.z = rng.randf_range(-0.05, 0.05)
	add_child(root)
	boxm(root, Vector3(0, 0.55, 0), Vector3(0.85, 1.15, 0.16), MATS["stone"])
	boxm(root, Vector3(0, 1.18, 0), Vector3(0.95, 0.14, 0.22), MATS["stone_dark"])
	_carved_text(root, Vector3(0, 0.72, 0.09), "◆ ▲ ●", 0.17)
	_carved_text(root, Vector3(0, 0.38, 0.09), "■ ◆ ▲", 0.17)
	spherem(root, Vector3(0.30, 1.02, 0.08), 0.16, MATS["moss"], Vector3(1.1, 0.55, 0.7))

func _statue(pos: Vector3, rot_y: float, sc := 1.0) -> void:
	var root := Node3D.new()
	root.position = pos
	root.rotation.y = rot_y
	add_child(root)
	boxm(root, Vector3(0, 0.35 * sc, 0), Vector3(1.25 * sc, 0.7 * sc, 1.25 * sc), MATS["stone_dark"])
	boxm(root, Vector3(0, 1.15 * sc, 0), Vector3(0.85 * sc, 0.95 * sc, 0.70 * sc), MATS["stone"])
	boxm(root, Vector3(0, 1.95 * sc, 0), Vector3(1.0 * sc, 0.75 * sc, 0.62 * sc), MATS["stone"])
	for ax in [-0.62, 0.62]:
		beam(root, Vector3(ax * sc, 2.2 * sc, 0), Vector3(ax * 1.18 * sc, 1.25 * sc, 0.10 * sc), 0.16 * sc, MATS["stone"])
	boxm(root, Vector3(0, 2.72 * sc, 0), Vector3(0.62 * sc, 0.72 * sc, 0.58 * sc), MATS["stone"])
	boxm(root, Vector3(0, 3.18 * sc, 0), Vector3(0.78 * sc, 0.22 * sc, 0.70 * sc), MATS["stone_dark"])
	for ex in [-0.16, 0.16]:
		spherem(root, Vector3(ex * sc, 2.80 * sc, 0.30 * sc), 0.075 * sc, MATS["gold"])
	boxm(root, Vector3(0, 2.52 * sc, 0.30 * sc), Vector3(0.34 * sc, 0.07 * sc, 0.04), MATS["stone_dark"])
	spherem(root, Vector3(0.42 * sc, 2.28 * sc, 0.18 * sc), 0.26 * sc, MATS["moss"], Vector3(1.1, 0.5, 0.9))

func _column(pos: Vector3, h: float, broken := false) -> void:
	boxm(self, pos + Vector3(0, 0.22, 0), Vector3(1.05, 0.44, 1.05), MATS["stone_dark"])
	cylm(self, pos + Vector3(0, 0.44 + h * 0.5, 0), 0.40, 0.46, h, MATS["stone"], Vector3.ZERO, 16)
	if broken:
		spherem(self, pos + Vector3(0.1, 0.5 + h, 0), 0.34, MATS["moss"], Vector3(1.1, 0.5, 1.1))
		var fallen := cylm(self, pos + Vector3(1.15, 0.42, 0.5), 0.40, 0.44, 1.7, MATS["stone"], Vector3(PI / 2, 0, 0.5), 16)
		fallen.rotation.y = 0.6
	else:
		boxm(self, pos + Vector3(0, 0.62 + h, 0), Vector3(1.05, 0.36, 1.05), MATS["stone_dark"])

func _rock(pos: Vector3, sc: float) -> void:
	spherem(self, pos + Vector3(0, sc * 0.38, 0), sc, MATS["stone_dark"],
		Vector3(rng.randf_range(0.9, 1.35), rng.randf_range(0.55, 0.8), rng.randf_range(0.9, 1.2)))
	spherem(self, pos + Vector3(sc * 0.35, sc * 0.72, sc * 0.2), sc * 0.45, MATS["moss"],
		Vector3(1.15, 0.5, 1.0))

func _palm(pos: Vector3, sc: float) -> void:
	var lean := rng.randf_range(-0.10, 0.10)
	var top := pos + Vector3(lean * 4.2 * sc, 4.2 * sc, rng.randf_range(-0.4, 0.4))
	beam(self, pos + Vector3(0, 0.1, 0), top, 0.15 * sc, MATS["bark"], 10)
	for i in 7:
		var a := TAU * float(i) / 7.0 + rng.randf_range(-0.2, 0.2)
		var mid := top + Vector3(cos(a) * 1.15 * sc, 0.55 * sc, sin(a) * 1.15 * sc)
		var tip := top + Vector3(cos(a) * 2.25 * sc, -0.55 * sc, sin(a) * 2.25 * sc)
		beam(self, top, mid, 0.05 * sc, MATS["foliage3"], 6)
		beam(self, mid, tip, 0.035 * sc, MATS["foliage2"], 6)
		var frond := spherem(self, mid.lerp(tip, 0.45), 0.50 * sc, MATS["foliage2"], Vector3(1.85, 0.20, 0.52))
		frond.rotation.y = -a
		var frond2 := spherem(self, mid.lerp(tip, 0.82), 0.38 * sc, MATS["foliage3"], Vector3(1.6, 0.18, 0.45))
		frond2.rotation.y = -a
	for i in 3:
		spherem(self, top + Vector3(rng.randf_range(-0.25, 0.25), -0.22, rng.randf_range(-0.25, 0.25)),
			0.15 * sc, MATS["wood_dark"])

func _bench(pos: Vector3, rot_y: float) -> void:
	var root := Node3D.new()
	root.position = pos
	root.rotation.y = rot_y
	add_child(root)
	for slat in 3:
		boxm(root, Vector3(0, 0.46, -0.19 + slat * 0.19), Vector3(2.4, 0.05, 0.15), MATS["wood"])
	for slat in 2:
		var back := boxm(root, Vector3(0, 0.78 + slat * 0.24, 0.30 + slat * 0.05), Vector3(2.4, 0.16, 0.05), MATS["wood"])
		back.rotation.x = -0.18
	for lx in [-1.0, 1.0]:
		boxm(root, Vector3(lx, 0.23, 0.0), Vector3(0.08, 0.46, 0.55), MATS["steel_dark"])

func _build_park() -> void:
	# promenade lamps, benches, flower beds, hedges
	for lx in range(-35, 36, 10):
		_lantern_post(Vector3(lx, 0, 20.3), 2.9)
	for bx in [-26.0, -18.0, 20.0, 28.0]:
		_bench(Vector3(bx, 0, 25.6), PI)
	for fx in [-22.0, 24.0]:
		boxm(self, Vector3(fx, 0.16, 20.6), Vector3(6.0, 0.32, 1.4), MATS["stone_dark"])
		boxm(self, Vector3(fx, 0.34, 20.6), Vector3(5.8, 0.08, 1.2), _pmat(Color(0.30, 0.22, 0.16), 1.0))
		for i in 30:
			var fc: Color = [Color(0.78, 0.36, 0.34), Color(0.90, 0.72, 0.30),
				Color(0.88, 0.86, 0.80), Color(0.72, 0.44, 0.62)][i % 4]
			spherem(self, Vector3(fx + rng.randf_range(-2.7, 2.7), 0.48, 20.6 + rng.randf_range(-0.42, 0.42)),
				0.11, _pmat(fc, 0.9), Vector3(1, 0.8, 1))
		spherem(self, Vector3(fx, 0.42, 20.6), 0.55, MATS["foliage2"], Vector3(4.8, 0.55, 1.1))
	# carousel pavilion to the east
	var cc := Vector3(34, 0, 3)
	cylm(self, cc + Vector3(0, 0.18, 0), 6.8, 7.0, 0.36, MATS["sandstone"], Vector3.ZERO, 28)
	cylm(self, cc + Vector3(0, 2.1, 0), 1.5, 1.7, 4.2, MATS["cream"], Vector3.ZERO, 20)
	cylm(self, cc + Vector3(0, 5.6, 0), 0.35, 7.4, 2.6, _pmat(Color(0.66, 0.24, 0.20), 0.7), Vector3.ZERO, 28)
	cylm(self, cc + Vector3(0, 4.35, 0), 7.15, 7.15, 0.35, MATS["cream"], Vector3.ZERO, 28)
	spherem(self, cc + Vector3(0, 7.15, 0), 0.42, MATS["gold"])
	var horse_cols := [Color(0.90, 0.88, 0.84), Color(0.45, 0.30, 0.20), Color(0.30, 0.30, 0.34), Color(0.72, 0.55, 0.36)]
	for i in 10:
		var a := TAU * float(i) / 10.0
		var hp := cc + Vector3(cos(a) * 4.6, 0, sin(a) * 4.6)
		cylm(self, hp + Vector3(0, 2.1, 0), 0.045, 0.045, 4.2, MATS["gold"], Vector3.ZERO, 8)
		var horse := Node3D.new()
		horse.position = hp + Vector3(0, 1.15 + (0.35 if i % 2 == 0 else 0.0), 0)
		horse.rotation.y = -a
		add_child(horse)
		var hm := _pmat(horse_cols[i % 4], 0.5, 0.1)
		boxm(horse, Vector3(0, 0, 0), Vector3(1.25, 0.55, 0.42), hm)
		boxm(horse, Vector3(0.72, 0.38, 0), Vector3(0.55, 0.34, 0.30), hm).rotation.z = -0.5
		for lx in [-0.45, 0.45]:
			for lz in [-0.14, 0.14]:
				boxm(horse, Vector3(lx, -0.48, lz), Vector3(0.11, 0.55, 0.11), hm)
		boxm(horse, Vector3(-0.05, 0.36, 0), Vector3(0.55, 0.16, 0.48), _pmat(Color(0.62, 0.20, 0.22), 0.7))
	# distant wooden coaster silhouette to the west
	var hill_pts := [Vector3(-66, 2, -30), Vector3(-58, 13, -36), Vector3(-49, 4, -40),
		Vector3(-41, 10, -42), Vector3(-34, 3, -40)]
	for i in hill_pts.size() - 1:
		beam(self, hill_pts[i], hill_pts[i + 1], 0.32, MATS["wood_dark"], 8)
		beam(self, hill_pts[i] + Vector3(0, -0.8, 1.2), hill_pts[i + 1] + Vector3(0, -0.8, 1.2), 0.22, MATS["wood_dark"], 8)
	for hp2 in hill_pts:
		for off in [Vector3(-1.6, 0, 0), Vector3(1.6, 0, 0)]:
			beam(self, Vector3(hp2.x + off.x, 0, hp2.z), hp2, 0.30, MATS["wood_dark"], 8)
	# drop tower to the north-east
	var tc := Vector3(47, 0, -34)
	for ox in [-2.2, 2.2]:
		for oz in [-2.2, 2.2]:
			beam(self, tc + Vector3(ox, 0, oz), tc + Vector3(ox * 0.45, 30, oz * 0.45), 0.34, MATS["steel_dark"], 10)
	boxm(self, tc + Vector3(0, 30.8, 0), Vector3(4.6, 1.8, 4.6), _pmat(Color(0.20, 0.42, 0.58), 0.5, 0.3))
	cylm(self, tc + Vector3(0, 21, 0), 3.1, 3.1, 0.5, _pmat(Color(0.78, 0.34, 0.24), 0.5, 0.2), Vector3.ZERO, 24)
	for i in 8:
		var a2 := TAU * float(i) / 8.0
		boxm(self, tc + Vector3(cos(a2) * 3.0, 20.2, sin(a2) * 3.0), Vector3(0.7, 1.1, 0.7),
			_pmat(Color(0.90, 0.72, 0.30), 0.6))
	# food stall east of the queue
	var fs := Vector3(17.5, 0, 15.5)
	boxm(self, fs + Vector3(0, 1.1, 0), Vector3(4.6, 2.2, 2.6), MATS["wood"])
	boxm(self, fs + Vector3(0, 1.05, 1.35), Vector3(4.2, 0.12, 0.7), MATS["wood_dark"])
	var awn := boxm(self, fs + Vector3(0, 2.75, 0.7), Vector3(5.2, 0.09, 3.4), _pmat(Color(0.66, 0.26, 0.22), 0.85))
	awn.rotation.x = 0.22
	for i in 5:
		boxm(self, fs + Vector3(-2.1 + i * 1.05, 2.79, 0.7), Vector3(0.52, 0.10, 3.4), MATS["cream"]).rotation.x = 0.22
	_sign_board(self, fs + Vector3(0, 3.30, 1.55), 1.7, 0.66)
	_carved_text(self, fs + Vector3(0, 3.30, 1.64), "軽食", 0.48)
	_sign_chains(self, 3.86, fs + Vector3(0, 3.66, 1.55), 0.62)
	for i in 6:
		cylm(self, fs + Vector3(-1.8 + i * 0.72, 1.32, 1.35), 0.13, 0.13, 0.42,
			_pmat([Color(0.80, 0.40, 0.24), Color(0.40, 0.62, 0.34), Color(0.88, 0.72, 0.30)][i % 3], 0.5),
			Vector3.ZERO, 12)

func _build_ruins() -> void:
	# stepped pyramid temple inside the loop
	var pc := Vector3(1.0, 0, -12.5)
	for i in 4:
		var w := 9.6 - i * 1.7
		boxm(self, pc + Vector3(0, 0.45 + i * 0.9, 0), Vector3(w, 0.9, w * 0.78),
			MATS["stone"] if i % 2 == 0 else MATS["stone_dark"])
	boxm(self, pc + Vector3(0, 4.35, -0.4), Vector3(3.0, 1.7, 2.4), MATS["stone"])
	boxm(self, pc + Vector3(0, 5.35, -0.4), Vector3(3.5, 0.35, 2.9), MATS["stone_dark"])
	boxm(self, pc + Vector3(0, 4.15, 0.85), Vector3(1.05, 1.5, 0.18), MATS["black"])
	_carved_text(self, pc + Vector3(0, 5.05, 0.82), "◆", 0.52)
	for i in 5:
		boxm(self, pc + Vector3(0, 0.22 + i * 0.72, 3.55 - i * 0.62), Vector3(1.7, 0.44, 0.85), MATS["stone_dark"])
	for i in 7:
		spherem(self, pc + Vector3(rng.randf_range(-4.2, 4.2), rng.randf_range(0.8, 3.4),
			rng.randf_range(-3.2, 3.4)), rng.randf_range(0.4, 0.8), MATS["moss"], Vector3(1.2, 0.45, 1.0))
	# columns and statues around the course
	_column(Vector3(-7.5, 0, -9.5), 3.4)
	_column(Vector3(-7.5, 0, -15.5), 1.7, true)
	_column(Vector3(8.5, 0, -8.5), 2.4, true)
	_column(Vector3(8.5, 0, -15.0), 3.8)
	_column(Vector3(-11.5, 0, -19.5), 2.9)
	_column(Vector3(13.5, 0, -20.5), 1.9, true)
	_statue(Vector3(-7.0, 0, -6.2), 0.15, 1.05)
	_statue(Vector3(7.0, 0, -6.2), -0.15, 1.05)
	_statue(Vector3(11.8, 0, -13.8), -0.7, 1.35)
	_statue(Vector3(-12.8, 0, -15.5), 0.8, 1.2)
	# broken stone arch over the drop
	for az in [-19.0, -24.0]:
		boxm(self, Vector3(9.0, 2.6, az), Vector3(1.35, 5.2, 1.35), MATS["stone"])
		boxm(self, Vector3(9.0, 5.35, az), Vector3(1.7, 0.5, 1.7), MATS["stone_dark"])
		spherem(self, Vector3(9.45, 4.6, az + 0.4), 0.55, MATS["moss"], Vector3(0.8, 1.1, 0.8))
	var lintel := boxm(self, Vector3(9.0, 5.95, -21.5), Vector3(1.5, 0.85, 6.6), MATS["stone"])
	lintel.rotation.x = 0.035
	_carved_text(self, Vector3(9.78, 5.95, -21.5), "▲◆▲", 0.40, PI / 2)
	# crumbling perimeter walls inside the fence
	var wx := -15.0
	while wx < 16.0:
		var wh := rng.randf_range(0.7, 2.3)
		if rng.randf() > 0.18:
			boxm(self, Vector3(wx, wh * 0.5, -24.3), Vector3(2.9, wh, 0.8),
				MATS["stone"] if int(wx) % 2 == 0 else MATS["stone_dark"])
		wx += 3.0
	var wz := -21.0
	while wz < -6.0:
		var wh2 := rng.randf_range(0.6, 1.9)
		if rng.randf() > 0.25:
			boxm(self, Vector3(-17.6, wh2 * 0.5, wz), Vector3(0.8, wh2, 2.9), MATS["stone_dark"])
		wz += 3.0
	# rocks and rubble, clear of the track
	var placed := 0
	var guard := 0
	while placed < 32 and guard < 400:
		guard += 1
		var rx := rng.randf_range(-18.5, 18.5)
		var rz := rng.randf_range(-24.5, -4.5)
		var cp := curve.get_closest_point(Vector3(rx, 1, rz))
		if Vector2(cp.x - rx, cp.z - rz).length() < 3.1:
			continue
		if absf(rx - 1.0) < 6.0 and absf(rz + 12.5) < 5.0:
			continue
		_rock(Vector3(rx, 0, rz), rng.randf_range(0.35, 1.05))
		placed += 1
	# stone lanterns flanking the station approach
	for lx in [-13.5, 13.5]:
		boxm(self, Vector3(lx, 0.55, -4.8), Vector3(0.42, 1.1, 0.42), MATS["stone_dark"])
		var glow := _pmat(Color(1.0, 0.82, 0.52), 0.4)
		glow.emission_enabled = true
		glow.emission = Color(1.0, 0.76, 0.42)
		glow.emission_energy_multiplier = 1.1
		boxm(self, Vector3(lx, 1.32, -4.8), Vector3(0.52, 0.44, 0.52), glow)
		boxm(self, Vector3(lx, 1.66, -4.8), Vector3(0.78, 0.20, 0.78), MATS["stone"])

func _queue_rail(p1: Vector3, p2: Vector3) -> void:
	beam(self, p1 + Vector3(0, 0.92, 0), p2 + Vector3(0, 0.92, 0), 0.045, MATS["wood_dark"])
	beam(self, p1 + Vector3(0, 0.52, 0), p2 + Vector3(0, 0.52, 0), 0.03, MATS["rope"])
	var n := int(p1.distance_to(p2) / 2.3)
	for i in n + 1:
		var pp := p1.lerp(p2, float(i) / maxf(1.0, float(n)))
		cylm(self, pp + Vector3(0, 0.46, 0), 0.055, 0.065, 0.92, MATS["wood_dark"])
		spherem(self, pp + Vector3(0, 0.95, 0), 0.07, MATS["wood_dark"])

func _build_queue() -> void:
	# dirt queue yard south of the station
	boxm(self, Vector3(0.5, 0.025, 14.3), Vector3(26, 0.05, 10.6), MATS["dirt"])
	# switchback rails (three lanes)
	_queue_rail(Vector3(-9.7, 0, 16.4), Vector3(9.4, 0, 16.4))
	_queue_rail(Vector3(-9.7, 0, 14.45), Vector3(7.6, 0, 14.45))
	_queue_rail(Vector3(-7.6, 0, 12.55), Vector3(9.7, 0, 12.55))
	_queue_rail(Vector3(-9.7, 0, 10.65), Vector3(9.7, 0, 10.65))
	_queue_rail(Vector3(-9.7, 0, 12.55), Vector3(-9.7, 0, 16.4))
	_queue_rail(Vector3(9.7, 0, 10.65), Vector3(9.7, 0, 14.45))
	# entrance arch + attraction sign + wait-time board
	for ax in [9.2, 11.8]:
		cylm(self, Vector3(ax, 1.9, 18.8), 0.14, 0.18, 3.8, MATS["wood_dark"])
		_rock(Vector3(ax, 0, 18.8), 0.55)
	# grand hanging sign: log crossbeam, chains, carved stone slab
	var arch_beam := cylm(self, Vector3(10.5, 4.92, 18.8), 0.13, 0.13, 4.6, MATS["wood_dark"],
		Vector3(0, 0, PI / 2), 12)
	for ax2 in [9.2, 11.8]:
		cylm(self, Vector3(ax2, 4.35, 18.8), 0.11, 0.14, 1.15, MATS["wood_dark"])
		spherem(self, Vector3(ax2, 5.02, 18.8), 0.15, MATS["gold"])
	_sign_board(self, Vector3(10.5, 4.02, 18.8), 4.7, 1.12)
	_carved_text(self, Vector3(10.5, 4.02, 18.90), "遺跡探検トロッコ", 0.58)
	_sign_chains(self, 4.86, Vector3(10.5, 4.64, 18.8), 1.75)
	_sign_board(self, Vector3(10.5, 3.12, 18.8), 1.55, 0.60, 0.0, true)
	_carved_text(self, Vector3(10.5, 3.12, 18.90), "入口", 0.40)
	_sign_chains(self, 3.40, Vector3(10.5, 3.46, 18.8), 0.55)
	_sign_glow(Vector3(10.5, 3.9, 20.6), 0.6, 7.0)
	_lantern_post(Vector3(8.9, 0, 18.8), 2.7)
	_lantern_post(Vector3(12.1, 0, 18.8), 2.7)
	var wb := Vector3(12.6, 0, 17.6)
	cylm(self, wb + Vector3(0, 0.85, 0), 0.06, 0.07, 1.7, MATS["wood_dark"])
	_sign_board(self, wb + Vector3(0, 2.02, 0), 1.45, 1.12)
	_carved_text(self, wb + Vector3(0, 2.30, 0.10), "待ち時間", 0.30)
	_carved_text(self, wb + Vector3(0, 1.78, 0.10), "約5分", 0.40, 0.0, MATS["vermilion_letter"])
	_lantern_post(wb + Vector3(1.05, 0, 0.55), 2.3)
	# themed dressing inside the queue islands
	_stone_tablet(Vector3(-4.0, 0, 14.45), 0.12)
	_stone_tablet(Vector3(3.2, 0, 12.55), PI - 0.1)
	_stone_tablet(Vector3(-6.8, 0, 10.65), -0.08)
	_crate(Vector3(6.6, 0, 14.45), 0.66, 0.3)
	_crate(Vector3(6.6, 0.66, 14.45), 0.52, -0.2)
	_crate(Vector3(-6.2, 0, 12.55), 0.62, -0.4)
	_barrel(Vector3(0.8, 0, 14.45))
	_barrel(Vector3(-1.6, 0, 12.55))
	_barrel(Vector3(7.8, 0, 10.65))
	# miniature ruin model on a pedestal
	var mp := Vector3(0.2, 0, 14.45)
	boxm(self, mp + Vector3(0, 0.45, 0), Vector3(1.5, 0.9, 1.1), MATS["wood_dark"])
	for i in 3:
		var mw := 1.25 - i * 0.3
		boxm(self, mp + Vector3(0, 1.02 + i * 0.24, 0), Vector3(mw, 0.24, mw * 0.78), MATS["stone"])
	boxm(self, mp + Vector3(0, 1.86, 0), Vector3(0.42, 0.30, 0.36), MATS["stone_dark"])
	# excavation tools: shovels and a rope coil by the crates
	for tx in [5.7, 5.95]:
		beam(self, Vector3(tx, 0.05, 14.0), Vector3(tx + 0.35, 1.25, 14.45), 0.035, MATS["wood"])
		boxm(self, Vector3(tx - 0.04, 0.10, 13.95), Vector3(0.20, 0.28, 0.04), MATS["steel_dark"])
	var coil := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.26
	tm.outer_radius = 0.40
	tm.material = MATS["rope"]
	coil.mesh = tm
	coil.position = Vector3(-5.2, 0.10, 12.55)
	coil.rotation.x = PI / 2
	add_child(coil)
	for lp in [Vector3(-9.7, 0, 14.45), Vector3(9.7, 0, 12.55), Vector3(-9.7, 0, 10.65), Vector3(4.5, 0, 16.4)]:
		_lantern_post(lp, 2.4)
	for pp in [Vector3(-8.6, 0, 16.9), Vector3(2.0, 0, 17.2), Vector3(-2.5, 0, 10.1), Vector3(8.9, 0, 17.4)]:
		_palm(pp, rng.randf_range(0.75, 0.95))
	# ramp up to the boarding platform (west end) + platform south rail
	var ramp := boxm(self, Vector3(-11.0, 0.42, 9.25), Vector3(2.3, 0.13, 2.9), MATS["wood"])
	ramp.rotation.x = 0.33
	beam(self, Vector3(-12.05, 0.75, 10.5), Vector3(-12.05, PLATFORM_Y + 0.85, 8.1), 0.04, MATS["wood_dark"])
	beam(self, Vector3(-9.95, 0.75, 10.5), Vector3(-9.95, PLATFORM_Y + 0.85, 8.1), 0.04, MATS["wood_dark"])
	_queue_rail(Vector3(-9.8, PLATFORM_Y, 9.05), Vector3(11.9, PLATFORM_Y, 9.05))

func _build_shop_exit() -> void:
	# exit path along the west side, past the expedition shop
	boxm(self, Vector3(-15.6, 0.025, 4.6), Vector3(2.4, 0.05, 15.5), MATS["dirt"])
	boxm(self, Vector3(-13.9, 0.025, 14.6), Vector3(4.6, 0.05, 5.6), MATS["dirt"])
	# expedition goods shop, front facing the exit path
	var sp := Vector3(-17.2, 0, 15.8)
	boxm(self, sp + Vector3(0, 1.6, 0), Vector3(6.4, 3.2, 5.2), MATS["wood"])
	boxm(self, sp + Vector3(3.22, 1.35, 0), Vector3(0.10, 2.3, 4.4), MATS["black"])
	boxm(self, sp + Vector3(3.45, 0.95, 0), Vector3(0.65, 0.12, 4.6), MATS["wood_dark"])
	for i in 3:
		boxm(self, sp + Vector3(3.30, 1.55 + i * 0.55, 0), Vector3(0.30, 0.07, 4.2), MATS["wood_dark"])
		for j in 7:
			cylm(self, sp + Vector3(3.30, 1.78 + i * 0.55, -1.8 + j * 0.6), 0.13, 0.13, 0.40,
				_pmat([Color(0.72, 0.44, 0.24), Color(0.38, 0.56, 0.42), Color(0.85, 0.68, 0.30),
					Color(0.60, 0.34, 0.48)][(i + j) % 4], 0.5), Vector3.ZERO, 12)
	var roof_l := boxm(self, sp + Vector3(-1.55, 3.85, 0), Vector3(3.9, 0.16, 5.9), MATS["thatch"])
	roof_l.rotation.z = 0.42
	var roof_r := boxm(self, sp + Vector3(1.55, 3.85, 0), Vector3(3.9, 0.16, 5.9), MATS["thatch"])
	roof_r.rotation.z = -0.42
	var awn := boxm(self, sp + Vector3(3.95, 2.85, 0), Vector3(1.9, 0.09, 5.2), MATS["canvas"])
	awn.rotation.z = -0.28
	_sign_board(self, sp + Vector3(3.42, 3.32, 0), 4.3, 0.92, PI / 2)
	_carved_text(self, sp + Vector3(3.53, 3.32, 0), "探検用品店", 0.66, PI / 2)
	_sign_glow(sp + Vector3(5.2, 3.1, 0), 0.5, 6.0)
	_crate(Vector3(-13.2, 0, 12.9), 0.66, 0.4)
	_crate(Vector3(-13.2, 0.66, 12.9), 0.5, -0.15)
	_barrel(Vector3(-13.4, 0, 18.6))
	_lantern_post(Vector3(-13.1, 0, 15.8), 2.6)
	# exit arch back to the promenade
	for ax in [-14.1, -11.5]:
		cylm(self, Vector3(ax, 1.7, 18.4), 0.13, 0.17, 3.4, MATS["wood_dark"])
	cylm(self, Vector3(-12.8, 4.42, 18.4), 0.12, 0.12, 3.9, MATS["wood_dark"],
		Vector3(0, 0, PI / 2), 12)
	for ax3 in [-14.1, -11.5]:
		cylm(self, Vector3(ax3, 3.95, 18.4), 0.10, 0.13, 1.0, MATS["wood_dark"])
	_sign_board(self, Vector3(-12.8, 3.58, 18.4), 2.5, 0.92)
	_carved_text(self, Vector3(-12.8, 3.58, 18.50), "出口", 0.58)
	_sign_chains(self, 4.36, Vector3(-12.8, 4.10, 18.4), 0.95)
	_sign_glow(Vector3(-12.8, 3.5, 20.0), 0.5, 6.0)
	_lantern_post(Vector3(-15.6, 0, 6.0), 2.5)
	_lantern_post(Vector3(-15.6, 0, -1.5), 2.5)

func _build_alight_platform() -> void:
	# unload platform across the track from the boarding platform
	boxm(self, Vector3(0, PLATFORM_Y * 0.5, -3.1), Vector3(25.6, PLATFORM_Y, 3.0), MATS["stone"])
	boxm(self, Vector3(0, PLATFORM_Y + 0.015, -3.1), Vector3(25.6, 0.03, 3.0), MATS["wood"])
	boxm(self, Vector3(0, PLATFORM_Y + 0.035, -1.95), Vector3(25.6, 0.012, 0.16), MATS["white_paint"])
	boxm(self, Vector3(0, PLATFORM_Y + 0.035, -2.35), Vector3(25.6, 0.012, 0.42), MATS["yellow"])
	_build_air_gates(-1.0)
	# back fence + canvas canopy on timber posts
	_fence_segment(-12.8, 12.8, -4.6)
	for px in [-11.0, -5.5, 0.0, 5.5, 11.0]:
		boxm(self, Vector3(px, PLATFORM_Y + 1.85, -4.35), Vector3(0.22, 3.7, 0.22), MATS["wood_dark"])
		var beam_i := boxm(self, Vector3(px, PLATFORM_Y + 3.72, -3.1), Vector3(0.16, 0.24, 2.9), MATS["wood_dark"])
		beam_i.rotation.x = -0.05
	var canopy := boxm(self, Vector3(0, PLATFORM_Y + 3.95, -3.15), Vector3(25.2, 0.12, 3.7), MATS["canvas"])
	canopy.rotation.x = -0.05
	boxm(self, Vector3(0, PLATFORM_Y + 3.78, -1.38), Vector3(25.2, 0.42, 0.12), MATS["wood_dark"])
	_sign_board(self, Vector3(0, PLATFORM_Y + 2.62, -4.42), 3.1, 1.0)
	_carved_text(self, Vector3(0, PLATFORM_Y + 2.62, -4.32), "降り場", 0.72)
	for lx in [-8.0, 0.0, 8.0]:
		cylm(self, Vector3(lx, PLATFORM_Y + 3.55, -3.1), 0.02, 0.02, 0.45, MATS["steel_dark"])
		var glow := _pmat(Color(1.0, 0.82, 0.52), 0.4)
		glow.emission_enabled = true
		glow.emission = Color(1.0, 0.76, 0.42)
		glow.emission_energy_multiplier = 1.1
		boxm(self, Vector3(lx, PLATFORM_Y + 3.22, -3.1), Vector3(0.26, 0.36, 0.26), glow)
	# exit ramp down at the west end toward the shop path
	var ramp := boxm(self, Vector3(-13.9, 0.42, -2.2), Vector3(2.9, 0.13, 1.9), MATS["wood"])
	ramp.rotation.z = 0.33
	beam(self, Vector3(-12.7, PLATFORM_Y + 0.85, -3.05), Vector3(-15.2, 0.80, -3.05), 0.04, MATS["wood_dark"])
	beam(self, Vector3(-12.7, PLATFORM_Y + 0.85, -1.35), Vector3(-15.2, 0.80, -1.35), 0.04, MATS["wood_dark"])
	_sign_board(self, Vector3(-11.9, PLATFORM_Y + 1.95, -4.42), 1.8, 0.62, 0.0, true)
	_carved_text(self, Vector3(-11.9, PLATFORM_Y + 1.95, -4.32), "出口 →", 0.40)
func _build_station() -> void:
	# platform body + paved top + safety lines
	boxm(self, Vector3(0, PLATFORM_Y * 0.5, 5.4), Vector3(24, PLATFORM_Y, 7.6), MATS["stone"])
	boxm(self, Vector3(0, PLATFORM_Y + 0.015, 5.4), Vector3(24, 0.03, 7.6), MATS["sandstone"])
	boxm(self, Vector3(0, PLATFORM_Y + 0.035, 1.95), Vector3(24, 0.012, 0.16), MATS["white_paint"])
	boxm(self, Vector3(0, PLATFORM_Y + 0.035, 2.35), Vector3(24, 0.012, 0.42), MATS["yellow"])
	# access ramp + steps at both ends
	for sx in [-1.0, 1.0]:
		var ramp := boxm(self, Vector3(sx * 13.4, 0.42, 7.6), Vector3(2.8, 0.14, 2.2), MATS["concrete"])
		ramp.rotation.z = sx * 0.30
	# roof: sloped metal panels, fascia, beams, columns
	var roof := boxm(self, Vector3(0, PLATFORM_Y + 4.42, 5.1), Vector3(25.6, 0.18, 9.2), MATS["thatch"])
	roof.rotation.x = 0.045
	var under := boxm(self, Vector3(0, PLATFORM_Y + 4.22, 5.1), Vector3(25.2, 0.06, 8.8), MATS["wood_dark"])
	under.rotation.x = 0.045
	boxm(self, Vector3(0, PLATFORM_Y + 4.08, 0.78), Vector3(25.6, 0.62, 0.14), MATS["wood_dark"])
	for px in [-11.0, -5.5, 0.0, 5.5, 11.0]:
		boxm(self, Vector3(px, PLATFORM_Y + 2.05, 8.55), Vector3(0.24, 4.1, 0.24), MATS["support"])
		boxm(self, Vector3(px, PLATFORM_Y + 0.06, 8.55), Vector3(0.55, 0.12, 0.55), MATS["steel_dark"])
		var beam_i := boxm(self, Vector3(px, PLATFORM_Y + 4.12, 5.0), Vector3(0.18, 0.30, 7.6), MATS["support_dark"])
		beam_i.rotation.x = 0.045
	# station sign: grand carved stone slab on the roof fascia
	_sign_board(self, Vector3(0, PLATFORM_Y + 4.62, 9.55), 10.2, 1.42)
	_carved_text(self, Vector3(0, PLATFORM_Y + 4.62, 9.66), "遺跡探検トロッコ", 1.00)
	_sign_glow(Vector3(0, PLATFORM_Y + 4.4, 12.2), 0.65, 9.0)
	for px in [-3.6, 3.6]:
		cylm(self, Vector3(px, PLATFORM_Y + 4.30, 9.55), 0.06, 0.06, 0.5, MATS["steel_dark"])
	# benches (wood slats, steel legs)
	for bx in [-8.5, 8.5]:
		for slat in 3:
			boxm(self, Vector3(bx, PLATFORM_Y + 0.46, 8.02 + slat * 0.19), Vector3(2.6, 0.05, 0.15), MATS["wood"])
		for slat in 2:
			var back := boxm(self, Vector3(bx, PLATFORM_Y + 0.78 + slat * 0.24, 8.52 + slat * 0.05),
				Vector3(2.6, 0.16, 0.05), MATS["wood"])
			back.rotation.x = -0.18
		for lx in [-1.1, 1.1]:
			boxm(self, Vector3(bx + lx, PLATFORM_Y + 0.23, 8.2), Vector3(0.08, 0.46, 0.55), MATS["steel_dark"])
	# hanging lamps under the roof
	for lx in [-8.0, -2.7, 2.7, 8.0]:
		cylm(self, Vector3(lx, PLATFORM_Y + 4.05, 5.2), 0.02, 0.02, 0.5, MATS["steel_dark"])
		cylm(self, Vector3(lx, PLATFORM_Y + 3.78, 5.2), 0.07, 0.24, 0.18, MATS["gold"], Vector3.ZERO, 16)
		var bulb := _pmat(Color(1.0, 0.93, 0.74), 0.35)
		bulb.emission_enabled = true
		bulb.emission = Color(1.0, 0.90, 0.68)
		bulb.emission_energy_multiplier = 1.1
		spherem(self, Vector3(lx, PLATFORM_Y + 3.66, 5.2), 0.085, bulb)
	# queue lanes: one lane in front of each car's air gate
	for cx in CAR_OFFSETS:
		for lx in [cx - 0.58, cx + 0.58]:
			beam(self, Vector3(lx, PLATFORM_Y + 0.88, 3.30), Vector3(lx, PLATFORM_Y + 0.88, 6.05), 0.04, MATS["wood_dark"])
			beam(self, Vector3(lx, PLATFORM_Y + 0.48, 3.30), Vector3(lx, PLATFORM_Y + 0.48, 6.05), 0.028, MATS["bamboo"])
			for qz in [3.35, 4.70, 6.00]:
				cylm(self, Vector3(lx, PLATFORM_Y + 0.45, qz), 0.05, 0.06, 0.9, MATS["wood_dark"])
				cylm(self, Vector3(lx, PLATFORM_Y + 0.03, qz), 0.16, 0.18, 0.06, MATS["stone_dark"])
	# expedition stores corner: crates, barrels, rope
	_crate(Vector3(-11.2, PLATFORM_Y, 8.3), 0.78, 0.2)
	_crate(Vector3(-11.2, PLATFORM_Y + 0.78, 8.3), 0.60, -0.3)
	_crate(Vector3(-10.2, PLATFORM_Y, 8.45), 0.62, 0.55)
	_barrel(Vector3(-11.5, PLATFORM_Y, 7.2))
	_barrel(Vector3(10.4, PLATFORM_Y, 7.9))
	boxm(self, Vector3(11.3, PLATFORM_Y + 1.55, 8.45), Vector3(1.5, 1.9, 0.10), MATS["steel_dark"])
	boxm(self, Vector3(11.3, PLATFORM_Y + 1.62, 8.38), Vector3(1.3, 1.55, 0.04), MATS["white_paint"])
	_sign_board(self, Vector3(11.3, PLATFORM_Y + 2.30, 8.40), 1.55, 0.58, PI, true)
	_carved_text(self, Vector3(11.3, PLATFORM_Y + 2.30, 8.30), "探検案内", 0.33, PI)
	boxm(self, Vector3(11.3, PLATFORM_Y + 1.62, 8.52), Vector3(1.3, 1.55, 0.04), MATS["cream"])
	boxm(self, Vector3(11.3, PLATFORM_Y + 1.95, 8.55), Vector3(1.1, 0.5, 0.03), MATS["wood_dark"])
	boxm(self, Vector3(11.3, PLATFORM_Y + 1.25, 8.55), Vector3(1.1, 0.65, 0.03), _pmat(Color(0.72, 0.58, 0.36), 0.85))
	_build_air_gates(1.0)
	_build_alight_platform()
	_build_panel()

func _panel_label(parent: Node, pos: Vector3, text: String, size: int, c: Color, slope: float) -> Label3D:
	var l := label3d(parent, pos, text, size, c)
	if sign_font:
		l.font = sign_font  # themed serif, still flat for readability
	l.rotation.x = -(PI / 2.0 - slope)
	return l

func _build_panel() -> void:
	# Dispatch panel near the front car: cabinet + sloped console with
	# gate open / gate close / dispatch buttons, indicator lamps and a status display.
	var root := Node3D.new()
	root.position = PANEL_POS
	add_child(root)
	var slope := 0.42
	var basis := Basis(Vector3.RIGHT, slope)
	var normal := basis * Vector3.UP
	var cab := _pmat(Color(0.36, 0.28, 0.19), 0.55, 0.25)
	var cab_dark := _pmat(Color(0.25, 0.19, 0.13), 0.6, 0.25)
	# plinth + cabinet body + front door / vents / sign plate
	boxm(root, Vector3(0, 0.06, 0), Vector3(1.86, 0.12, 0.88), MATS["black"])
	boxm(root, Vector3(0, 0.60, 0), Vector3(1.68, 0.96, 0.72), cab)
	boxm(root, Vector3(0, 0.58, 0.365), Vector3(1.34, 0.78, 0.03), cab_dark)
	boxm(root, Vector3(0.56, 0.58, 0.40), Vector3(0.05, 0.30, 0.05), MATS["steel"])
	for i in 4:
		boxm(root, Vector3(-0.42, 0.30 + i * 0.09, 0.385), Vector3(0.55, 0.035, 0.02), MATS["black"])
	boxm(root, Vector3(0, 0.94, 0.385), Vector3(0.98, 0.30, 0.035), MATS["brass_plate"])
	for bx2 in [-0.42, 0.42]:
		cylm(root, Vector3(bx2, 0.94, 0.41), 0.022, 0.022, 0.03, MATS["bronze_dark"],
			Vector3(PI / 2, 0, 0), 10)
	_carved_text(root, Vector3(0, 0.94, 0.41), "操作盤", 0.19, 0.0, MATS["bronze_dark"])
	# cable conduit down to the platform
	cylm(root, Vector3(-0.68, 0.30, -0.30), 0.045, 0.045, 0.62, MATS["steel_dark"])
	# sloped console top
	var console_c := Vector3(0, 1.14, 0.02)
	var console := boxm(root, console_c, Vector3(1.80, 0.10, 1.00), cab_dark)
	console.rotation.x = slope
	var trim := boxm(root, console_c + basis * Vector3(0, 0.055, 0.46), Vector3(1.80, 0.03, 0.07), MATS["yellow"])
	trim.rotation.x = slope
	# status display (upper part of the slope)
	var disp_c := console_c + basis * Vector3(0, 0.062, -0.26)
	var disp := boxm(root, disp_c, Vector3(1.02, 0.035, 0.30), MATS["black"])
	disp.rotation.x = slope
	panel_display = _panel_label(root, disp_c + normal * 0.03, "乗車案内", 20, Color(0.55, 0.95, 0.62), slope)
	# indicator lamps: gate / bar-check / ready
	var lamp_defs := [["gate", -0.62, Color(0.85, 0.30, 0.20), "ゲート"],
		["check", 0.62, Color(0.95, 0.70, 0.20), "確認"],
		["ready", 0.62, Color(0.30, 0.90, 0.40), "発車可"]]
	# place gate lamp left of display, check/ready right of display (stacked)
	var lamp_pos := {"gate": Vector3(-0.74, 0.07, -0.26), "check": Vector3(0.74, 0.07, -0.35),
		"ready": Vector3(0.74, 0.07, -0.12)}
	for d in lamp_defs:
		var lp: Vector3 = console_c + basis * lamp_pos[d[0]]
		var lm := _pmat(d[2], 0.3, 0.1)
		lm.emission_enabled = true
		lm.emission = d[2]
		lm.emission_energy_multiplier = 0.15
		cylm(root, lp, 0.055, 0.065, 0.035, MATS["black"], Vector3(slope, 0, 0), 16)
		spherem(root, lp + normal * 0.028, 0.042, lm, Vector3(1, 0.72, 1))
		panel_lamps[d[0]] = lm
		_panel_label(root, lp + basis * Vector3(0, 0.01, -0.10), d[3], 13, Color(0.92, 0.93, 0.90), slope)
	# buttons: gate open / gate close / dispatch (big)
	var btn_defs := [["gate_open", -0.56, 0.105, Color(0.90, 0.58, 0.14), "ゲート開"],
		["gate_close", 0.0, 0.105, Color(0.78, 0.30, 0.22), "ゲート閉"],
		["dispatch", 0.56, 0.145, Color(0.22, 0.68, 0.34), "発車"]]
	for d in btn_defs:
		var bp: Vector3 = console_c + basis * Vector3(d[1], 0.05, 0.17)
		cylm(root, bp, d[2] + 0.035, d[2] + 0.045, 0.04, MATS["black"], Vector3(slope, 0, 0), 22)
		var bm := _pmat(d[3], 0.28, 0.1)
		bm.emission_enabled = true
		bm.emission = d[3]
		bm.emission_energy_multiplier = 0.15
		var btn := cylm(root, bp + normal * 0.045, d[2], d[2] * 1.06, 0.075, bm, Vector3(slope, 0, 0), 22)
		_panel_label(root, bp + basis * Vector3(0, 0.02, -0.20), d[4], 18, Color(0.95, 0.95, 0.92), slope)
		panel_buttons[d[0]] = {"pos": PANEL_POS + bp + normal * 0.08, "base": btn.position,
			"normal": normal, "mat": bm, "node": btn, "press": 0.0, "color": d[3]}

func _panel_button_enabled(kind: String) -> bool:
	match kind:
		"gate_open": return state == State.WAIT_GATE or state == State.WAIT_ALIGHT_OPEN
		"gate_close": return state == State.WAIT_CLOSE or state == State.WAIT_ALIGHT_CLOSE
		"dispatch": return state == State.READY
	return false

func _update_panel_visuals(delta: float) -> void:
	for kind in panel_buttons:
		var b: Dictionary = panel_buttons[kind]
		var en := _panel_button_enabled(kind)
		b["mat"].emission_energy_multiplier = 1.25 if en else 0.10
		b["mat"].albedo_color = b["color"] if en else b["color"].darkened(0.45)
		if b["press"] > 0.0:
			b["press"] = maxf(0.0, b["press"] - delta * 5.0)
		b["node"].position = b["base"] - b["normal"] * 0.028 * sin(b["press"] * PI)
	var all_checked := true
	for bb in bars:
		if not bb["checked"]:
			all_checked = false
	panel_lamps["gate"].emission_energy_multiplier = 1.2 if (gate_target > 0.5 or gate_target_alight > 0.5) else 0.12
	panel_lamps["check"].emission_energy_multiplier = 1.2 if all_checked else 0.12
	var ready_on := state == State.READY and int(Time.get_ticks_msec() / 450) % 2 == 0
	panel_lamps["ready"].emission_energy_multiplier = 1.4 if ready_on else 0.12
	var done := 0
	for bb in bars:
		if bb["checked"]:
			done += 1
	var txt := ""
	match state:
		State.WAIT_GATE: txt = "乗車案内"
		State.BOARDING: txt = "乗車中"
		State.WAIT_CLOSE: txt = "ゲート閉"
		State.BAR_CHECK: txt = "安全バー確認 %d/%d" % [done, bars.size()]
		State.READY: txt = "発車可能"
		State.RUNNING: txt = "巻き上げ中" if pedal_active else "走行中"
		State.WAIT_ALIGHT_OPEN: txt = "降車案内"
		State.ALIGHTING: txt = "降車中"
		State.WAIT_ALIGHT_CLOSE: txt = "ゲート閉"
	if panel_display and panel_display.text != txt:
		panel_display.text = txt


# ---------- winch bicycle (pedal lift) ----------
func _wheel(parent: Node, center: Vector3, radius: float, tire_m: Material, spoke_m: Material) -> void:
	# spoked wheel in the XY plane (axle along z), for the bicycle / drum / pulleys
	var mi := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = radius - 0.055
	tm.outer_radius = radius
	tm.rings = 28
	tm.ring_segments = 10
	tm.material = tire_m
	mi.mesh = tm
	mi.position = center
	mi.rotation.x = PI / 2.0
	parent.add_child(mi)
	for i in 6:
		var a := float(i) * PI / 3.0
		var rim := center + Vector3(cos(a), sin(a), 0) * (radius - 0.05)
		beam(parent, center, rim, 0.014, spoke_m, 6)
	cylm(parent, center, 0.045, 0.045, 0.10, MATS["steel_dark"], Vector3(PI / 2, 0, 0), 12)

func _chain_run(parent: Node, p1: Vector3, p2: Vector3) -> void:
	# a run of small dark links between two points (drive chain / haul cable)
	var dist := p1.distance_to(p2)
	var n := maxi(2, int(dist / 0.15))
	var dir := (p2 - p1).normalized()
	for i in n + 1:
		var p := p1.lerp(p2, float(i) / float(n))
		var link := boxm(parent, p, Vector3(0.085, 0.035, 0.05), MATS["steel_dark"])
		link.look_at_from_position(p, p + dir, Vector3.UP)
		link.rotate_object_local(Vector3(0, 0, 1), float(i % 2) * PI / 2.0)

func _build_bicycle() -> void:
	# Hand-built wooden winch bicycle beside the control panel: pedalling it
	# turns a chainring -> belt -> winch drum -> haul cable to the lift base.
	var root := Node3D.new()
	root.position = BIKE_POS
	add_child(root)
	var wood: Material = MATS["wood_dark"]
	var wood2: Material = MATS["support"]
	var iron: Material = MATS["steel_dark"]
	# ground skids + cross planks (fixed winch frame, not a rideable bike)
	for sz in [-0.32, 0.32]:
		boxm(root, Vector3(0, 0.05, sz), Vector3(2.0, 0.10, 0.16), wood)
	for px in [-0.85, 0.0, 0.85]:
		boxm(root, Vector3(px, 0.115, 0), Vector3(0.22, 0.05, 0.86), wood2)
	# wheels (rear / front), fixed in stands
	_wheel(root, Vector3(-0.55, 0.38, 0), 0.38, MATS["tire"], wood2)
	_wheel(root, Vector3(0.62, 0.38, 0), 0.38, MATS["tire"], wood2)
	for wx in [-0.55, 0.62]:
		for sz in [-0.14, 0.14]:
			beam(root, Vector3(wx, 0.38, sz * 0.4), Vector3(wx - 0.28, 0.10, sz), 0.03, wood)
			beam(root, Vector3(wx, 0.38, sz * 0.4), Vector3(wx + 0.28, 0.10, sz), 0.03, wood)
	# wooden frame: saddle (-0.08,1.02), head tube (0.40,0.95), crank (0.04,0.50)
	var saddle := Vector3(-0.08, 0.98, 0)
	var head := Vector3(0.40, 0.95, 0)
	var crank := Vector3(0.04, 0.50, 0)
	beam(root, Vector3(-0.55, 0.38, 0), saddle, 0.035, wood)
	beam(root, saddle, head, 0.038, wood)
	beam(root, head, Vector3(0.62, 0.38, 0), 0.033, wood)
	beam(root, crank, saddle, 0.035, wood)
	beam(root, crank, head, 0.038, wood)
	beam(root, crank, Vector3(-0.55, 0.38, 0), 0.028, iron)
	for sz in [-0.09, 0.09]:
		beam(root, Vector3(-0.55, 0.38, sz), Vector3(-0.10, 0.94, sz * 0.5), 0.02, iron)
	# iron bands + bolts where the frame meets
	for jp in [saddle, head, crank]:
		spherem(root, jp, 0.055, iron)
	# saddle (leather) on its post
	cylm(root, Vector3(-0.08, 0.99, 0), 0.028, 0.028, 0.12, iron)
	boxm(root, Vector3(-0.08, 1.045, 0), Vector3(0.32, 0.06, 0.25), MATS["leather"])
	boxm(root, Vector3(0.06, 1.03, 0), Vector3(0.16, 0.045, 0.11), MATS["leather"])
	# swept-back handlebar with leather grips at (0.26, 1.18, +-0.24)
	beam(root, head, Vector3(0.26, 1.18, 0), 0.028, iron)
	cylm(root, Vector3(0.26, 1.18, 0), 0.024, 0.024, 0.56, iron, Vector3(PI / 2, 0, 0), 10)
	for sz in [-0.24, 0.24]:
		cylm(root, Vector3(0.26, 1.18, sz), 0.037, 0.037, 0.13, MATS["leather"], Vector3(PI / 2, 0, 0), 10)
		spherem(root, Vector3(0.26, 1.18, sz * 1.22), 0.04, MATS["gold"])
	# crank + chainring + pedals (rotates with pedal_angle)
	crank_node = Node3D.new()
	crank_node.position = crank
	root.add_child(crank_node)
	var ring := MeshInstance3D.new()
	var rtm := TorusMesh.new()
	rtm.inner_radius = 0.145
	rtm.outer_radius = 0.19
	rtm.rings = 24
	rtm.ring_segments = 8
	rtm.material = MATS["bronze_dark"]
	ring.mesh = rtm
	ring.rotation.x = PI / 2.0
	crank_node.add_child(ring)
	for i in 5:
		var a := float(i) * TAU / 5.0
		beam(crank_node, Vector3.ZERO, Vector3(cos(a), sin(a), 0) * 0.15, 0.016, MATS["bronze_dark"], 6)
	cylm(crank_node, Vector3.ZERO, 0.04, 0.04, 0.30, iron, Vector3(PI / 2, 0, 0), 10)
	pedal_nodes.clear()
	for side in [-1.0, 1.0]:
		# side -1: right pedal starts up; side +1: left pedal starts down
		var arm_end := Vector3(0, -side * 0.17, side * 0.16)
		beam(crank_node, Vector3(0, 0, side * 0.16), arm_end, 0.024, iron)
		var pedal := Node3D.new()
		pedal.position = arm_end
		crank_node.add_child(pedal)
		cylm(pedal, Vector3(0, 0, -side * 0.05), 0.018, 0.018, 0.10, iron, Vector3(PI / 2, 0, 0), 8)
		boxm(pedal, Vector3(0, 0.01, 0), Vector3(0.20, 0.035, 0.12), wood2)
		boxm(pedal, Vector3(0, 0.035, 0), Vector3(0.20, 0.02, 0.05), MATS["leather"])
		pedal_nodes.append(pedal)
	# winch drum on the track side, belt-driven from the chainring
	var drum_c := Vector3(0.05, 0.58, -0.68)
	for sz in [-0.92, -0.44]:
		beam(root, Vector3(-0.30, 0.10, sz), drum_c + Vector3(0, 0, sz + 0.68), 0.04, wood)
		beam(root, Vector3(0.40, 0.10, sz), drum_c + Vector3(0, 0, sz + 0.68), 0.04, wood)
	drum_node = Node3D.new()
	drum_node.position = drum_c
	root.add_child(drum_node)
	cylm(drum_node, Vector3.ZERO, 0.27, 0.27, 0.36, wood2, Vector3(PI / 2, 0, 0), 18)
	for fz in [-0.20, 0.20]:
		cylm(drum_node, Vector3(0, 0, fz), 0.34, 0.34, 0.045, iron, Vector3(PI / 2, 0, 0), 22)
	for i in 4:
		var wrap := MeshInstance3D.new()
		var wtm := TorusMesh.new()
		wtm.inner_radius = 0.272
		wtm.outer_radius = 0.30
		wtm.rings = 24
		wtm.ring_segments = 8
		wtm.material = MATS["rope"]
		wrap.mesh = wtm
		wrap.position = Vector3(0, 0, -0.12 + float(i) * 0.08)
		wrap.rotation.x = PI / 2.0
		drum_node.add_child(wrap)
	# belt runs: chainring -> drum
	_chain_run(root, crank + Vector3(0, 0.185, -0.02), drum_c + Vector3(0, 0.30, 0.16))
	_chain_run(root, crank + Vector3(0, -0.185, -0.02), drum_c + Vector3(0, -0.30, 0.16))
	# haul cable: drum -> pulley post at the platform corner -> lift-base housing
	var drum_top := BIKE_POS + drum_c + Vector3(0, 0.30, 0)
	var pulley_top := Vector3(11.85, PLATFORM_Y + 1.55, 1.95)
	var housing_top := Vector3(13.6, 1.35, -2.2)
	_chain_run(self, drum_top, pulley_top)
	_chain_run(self, pulley_top, housing_top)
	cylm(self, Vector3(11.85, PLATFORM_Y + 0.75, 1.95), 0.06, 0.08, 1.5, wood)
	beam(self, Vector3(11.85, PLATFORM_Y + 1.35, 1.95), Vector3(11.35, PLATFORM_Y + 0.05, 2.45), 0.035, wood)
	_wheel(self, pulley_top, 0.17, iron, MATS["bronze_dark"])
	# lift-base sprocket housing beside the track
	boxm(self, Vector3(13.6, 0.55, -2.2), Vector3(1.15, 1.1, 1.15), MATS["stone"])
	boxm(self, Vector3(13.6, 1.16, -2.2), Vector3(1.3, 0.12, 1.3), wood)
	_wheel(self, housing_top + Vector3(0, 0.05, 0), 0.24, iron, MATS["bronze_dark"])
	_lantern_post(Vector3(10.85, PLATFORM_Y, 3.55), 2.3)
	# player avatar (staff uniform + cap), shown only while pedalling
	avatar = _make_person(Color(0.22, 0.64, 0.60), Color(0.46, 0.36, 0.26),
		Color(0.94, 0.74, 0.58), Color(0.14, 0.11, 0.09), 2, 1.0)
	add_child(avatar["node"])
	avatar["node"].visible = false
	_pose_avatar()

func _ik2(l1: float, l2: float, ty: float, tz: float, bend_forward: bool) -> Array:
	# two-bone IK in the sagittal plane for a limb hanging -y, facing +z.
	# target (ty, tz) relative to the joint; returns [joint_rot_x, next_rot_x].
	var d := clampf(sqrt(ty * ty + tz * tz), 0.08, l1 + l2 - 0.012)
	var phi := atan2(tz, -ty)
	var alpha := acos(clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0))
	var beta := acos(clampf((l1 * l1 + l2 * l2 - d * d) / (2.0 * l1 * l2), -1.0, 1.0))
	if bend_forward:
		# knee points forward (+z): thigh rotated past the target line
		return [-(phi + alpha), PI - beta]
	# elbow points back/down: upper arm short of the target line
	return [-(phi - alpha), -(PI - beta)]

func _pose_avatar() -> void:
	if avatar.is_empty():
		return
	var node: Node3D = avatar["node"]
	var j: Dictionary = avatar["joints"]
	var bob := sin(pedal_angle * 2.0) * 0.012
	node.position = BIKE_POS + Vector3(-0.08, 1.06 - 0.90 + bob, 0)
	node.rotation = Vector3(0, PI / 2.0, 0)  # face +x, toward the lift
	avatar["stand"].rotation = Vector3(0.06, 0, sin(pedal_angle) * 0.035)
	# legs follow the pedals: crank centre is 0.12 ahead / 0.56 below the hips
	for leg in [["hip_r", "knee_r", "ankle_r", pedal_angle],
			["hip_l", "knee_l", "ankle_l", pedal_angle + PI]]:
		var a: float = leg[3]
		var ty := -0.56 + 0.17 * cos(a)
		var tz := 0.12 + 0.17 * sin(a)
		var ik := _ik2(0.42, 0.40, ty, tz, true)
		j[leg[0]].rotation.x = ik[0]
		j[leg[1]].rotation.x = ik[1]
		j[leg[2]].rotation.x = -(ik[0] + ik[1]) * 0.9
	# hands on the grips: 0.34 ahead / 0.12 above the hips, shoulder 0.52 above hips
	var arm_ik := _ik2(0.30, 0.27, 0.12 - 0.52, 0.34, false)
	j["sh_l"].rotation = Vector3(arm_ik[0], 0, -0.08)
	j["sh_r"].rotation = Vector3(arm_ik[0], 0, 0.08)
	j["el_l"].rotation.x = arm_ik[1]
	j["el_r"].rotation.x = arm_ik[1]
	# crank, level pedals and drum turn together
	if crank_node:
		crank_node.rotation.z = -pedal_angle
	for pedal in pedal_nodes:
		pedal.rotation.z = pedal_angle
	if drum_node:
		drum_node.rotation.z = -pedal_angle * 0.55

func _update_pedal_camera() -> void:
	# fixed side angle: pedalling player in front, train climbing behind
	camera.global_position = Vector3(7.4, 2.6, 6.9)
	camera.look_at(Vector3(11.2, 2.7, -4.2))

func _pedal_mash() -> void:
	mash_timer = 0.0

func _mount_bicycle() -> void:
	pedal_active = true
	mash_timer = 99.0
	pedal_grace = 1.2
	lift_stopped = false
	avatar["node"].visible = true
	_pose_avatar()
	_show_message("坂だ！ Space連打でペダルを漕いで巻き上げろ！")

func _dismount_bicycle() -> void:
	pedal_active = false
	avatar["node"].visible = false
	player_pos = PANEL_POS + Vector3(0, 0, 1.7)
	yaw = 0.0
	pitch = -0.10
	_show_message("登り切った！ 操作盤に戻りました")

# ---------- train / passengers ----------
func _build_train() -> void:
	for ci in 4:
		var car := Node3D.new()
		add_child(car)
		cars.append(car)
		# trolley body: timber planks, iron bands with rivets, dark skirt
		boxm(car, Vector3(0, 0.50, 0), Vector3(1.52, 0.52, 2.2), MATS["wood"])
		for sx2 in [-0.75, 0.75]:
			boxm(car, Vector3(sx2, 0.80, 0), Vector3(0.10, 0.12, 2.24), MATS["wood_dark"])
		boxm(car, Vector3(0, 0.80, -1.09), Vector3(1.56, 0.12, 0.10), MATS["wood_dark"])
		boxm(car, Vector3(0, 0.80, 1.09), Vector3(1.56, 0.12, 0.10), MATS["wood_dark"])
		boxm(car, Vector3(0, 0.28, 0), Vector3(1.40, 0.20, 2.1), MATS["wood_dark"])
		boxm(car, Vector3(0, 0.62, -1.10), Vector3(1.52, 0.34, 0.06), MATS["wood_dark"])
		boxm(car, Vector3(0, 0.62, 1.10), Vector3(1.52, 0.34, 0.06), MATS["wood_dark"])
		# vertical side planks + riveted iron bands
		for sx in [-0.775, 0.775]:
			for pi in 7:
				boxm(car, Vector3(sx, 0.52, -0.90 + pi * 0.30), Vector3(0.035, 0.46, 0.24),
					MATS["wood"] if pi % 2 == 0 else MATS["wood_dark"])
			for by in [0.34, 0.70]:
				boxm(car, Vector3(sx, by, 0), Vector3(0.045, 0.07, 2.14), MATS["steel_dark"])
				for ri in 8:
					spherem(car, Vector3(sx * 1.02, by, -0.92 + ri * 0.26), 0.028, MATS["steel"])
			# gold expedition emblem
			cylm(car, Vector3(sx * 1.01, 0.52, 0), 0.17, 0.17, 0.04, MATS["gold"],
				Vector3(0, 0, PI / 2), 20)
		if ci == 0:
			# timber prow + lantern headlights
			spherem(car, Vector3(0, 0.55, -1.18), 0.72, MATS["wood_dark"], Vector3(1.02, 0.62, 0.55))
			boxm(car, Vector3(0, 0.38, -1.42), Vector3(0.9, 0.20, 0.08), MATS["steel_dark"])
			for hx in [-0.44, 0.44]:
				var hl := _pmat(Color(1.0, 0.94, 0.72), 0.25)
				hl.emission_enabled = true
				hl.emission = Color(1.0, 0.92, 0.66)
				hl.emission_energy_multiplier = 1.4
				cylm(car, Vector3(hx, 0.62, -1.40), 0.11, 0.11, 0.07, hl, Vector3(PI / 2, 0, 0), 18)
				cylm(car, Vector3(hx, 0.62, -1.38), 0.135, 0.135, 0.05, MATS["steel"], Vector3(PI / 2, 0, 0), 18)
		if ci == 3:
			for hx in [-0.44, 0.44]:
				var tl := _pmat(Color(0.80, 0.16, 0.14), 0.3)
				tl.emission_enabled = true
				tl.emission = Color(0.85, 0.14, 0.12)
				tl.emission_energy_multiplier = 1.0
				cylm(car, Vector3(hx, 0.62, 1.14), 0.09, 0.09, 0.06, tl, Vector3(PI / 2, 0, 0), 16)
		# coupler
		boxm(car, Vector3(0, 0.34, 1.22), Vector3(0.22, 0.14, 0.28), MATS["steel_dark"])
		# floor + bench seat with divider and headrests
		boxm(car, Vector3(0, 0.72, 0), Vector3(1.34, 0.06, 1.9), MATS["wood_dark"])
		boxm(car, Vector3(0, 0.78, 0.32), Vector3(1.28, 0.13, 0.56), MATS["leather"])
		var back := boxm(car, Vector3(0, 1.02, 0.62), Vector3(1.28, 0.46, 0.13), MATS["leather"])
		back.rotation.x = 0.10
		boxm(car, Vector3(0, 0.92, 0.30), Vector3(0.07, 0.34, 0.5), MATS["leather"])
		for hx in SEAT_X:
			boxm(car, Vector3(hx, 1.30, 0.66), Vector3(0.44, 0.20, 0.10), MATS["leather"])
		# bogies: frame, axles, flanged wheels
		for bz in [-0.72, 0.72]:
			boxm(car, Vector3(0, 0.16, bz), Vector3(1.05, 0.18, 0.62), MATS["black"])
			for wz in [-0.20, 0.20]:
				cylm(car, Vector3(0, 0.05, bz + wz), 0.045, 0.045, 0.95, MATS["steel_dark"], Vector3(0, 0, PI / 2), 10)
				for wx in [-0.45, 0.45]:
					cylm(car, Vector3(wx, 0.05, bz + wz), 0.16, 0.16, 0.07, MATS["steel_dark"], Vector3(0, 0, PI / 2), 20)
					cylm(car, Vector3(wx * 0.92, 0.05, bz + wz), 0.185, 0.185, 0.03, MATS["steel"], Vector3(0, 0, PI / 2), 20)
		# per-seat padded lap bars + indicator lamps
		for si in 2:
			var sx: float = SEAT_X[si]
			var pivot := Node3D.new()
			pivot.position = Vector3(sx, 0.72, 0.12)
			pivot.rotation.x = -1.15
			car.add_child(pivot)
			var pad := MeshInstance3D.new()
			var cap := CapsuleMesh.new()
			cap.radius = 0.095
			cap.height = 0.68
			cap.radial_segments = 14
			cap.material = _pmat(Color(0.62, 0.44, 0.26), 0.65, 0.05)
			pad.mesh = cap
			pad.position = Vector3(0, 0.28, -0.28)
			pad.rotation.z = PI / 2
			pivot.add_child(pad)
			beam(pivot, Vector3(-0.31, 0.0, 0.0), Vector3(-0.31, 0.28, -0.28), 0.038, MATS["steel"])
			beam(pivot, Vector3(0.31, 0.0, 0.0), Vector3(0.31, 0.28, -0.28), 0.038, MATS["steel"])
			cylm(car, Vector3(sx - 0.34, 0.72, 0.12), 0.07, 0.07, 0.08, MATS["steel_dark"], Vector3(0, 0, PI / 2), 14)
			cylm(car, Vector3(sx + 0.34, 0.72, 0.12), 0.07, 0.07, 0.08, MATS["steel_dark"], Vector3(0, 0, PI / 2), 14)
			var lamp_mat := mat(Color(0.85, 0.18, 0.15))
			lamp_mat.emission_enabled = true
			lamp_mat.emission = Color(0.85, 0.18, 0.15)
			lamp_mat.emission_energy_multiplier = 0.9
			var lamp := MeshInstance3D.new()
			var sm := SphereMesh.new()
			sm.radius = 0.06
			sm.height = 0.12
			sm.material = lamp_mat
			lamp.mesh = sm
			lamp.position = Vector3(0.80, 0.94, 0.02 + si * 0.26)
			car.add_child(lamp)
			cylm(car, Vector3(0.78, 0.94, 0.02 + si * 0.26), 0.09, 0.09, 0.05, MATS["black"], Vector3(0, 0, PI / 2), 14)
			bars.append({"pivot": pivot, "lamp_mat": lamp_mat, "checked": false, "car": ci, "seat": si})

func _joint(parent: Node, pos: Vector3) -> Node3D:
	var j := Node3D.new()
	j.position = pos
	parent.add_child(j)
	return j

func _limb(parent: Node, pos: Vector3, length: float, r_top: float, r_bot: float, material: Material) -> Dictionary:
	# articulated segment: pivot at the joint, mesh hanging down -y, end pivot at the next joint
	var pivot := _joint(parent, pos)
	cylm(pivot, Vector3(0, -length * 0.5, 0), r_top, r_bot, length, material, Vector3.ZERO, 12)
	spherem(pivot, Vector3.ZERO, r_top * 1.02, material)
	var end := _joint(pivot, Vector3(0, -length, 0))
	return {"pivot": pivot, "end": end}

func _arm(parent: Node, ax: float, shoulder_y: float, shirt_m: Material, skin_m: Material) -> Dictionary:
	# shoulder -> elbow -> wrist, short sleeve on the upper arm
	var upper := _limb(parent, Vector3(ax * 0.265, shoulder_y, 0), 0.30, 0.072, 0.058, shirt_m)
	spherem(parent, Vector3(ax * 0.25, shoulder_y + 0.02, 0), 0.095, shirt_m, Vector3(1.0, 0.9, 1.0))
	cylm(upper["end"], Vector3(0, 0.035, 0), 0.062, 0.066, 0.07, shirt_m, Vector3.ZERO, 12)
	var fore := _limb(upper["end"], Vector3.ZERO, 0.27, 0.052, 0.042, skin_m)
	var hand := spherem(fore["end"], Vector3(0, -0.065, 0.005), 0.058, skin_m, Vector3(0.82, 1.25, 0.95))
	hand.rotation.x = 0.15
	return {"sh": upper["pivot"], "el": fore["pivot"], "wr": fore["end"]}

func _leg(parent: Node, ax: float, hip_y: float, pants_m: Material, shoe_m: Material, toe_dir: float) -> Dictionary:
	# hip -> knee -> ankle, shoe at the foot
	var thigh := _limb(parent, Vector3(ax * 0.115, hip_y, 0), 0.42, 0.092, 0.068, pants_m)
	var shin := _limb(thigh["end"], Vector3.ZERO, 0.40, 0.062, 0.048, pants_m)
	boxm(shin["end"], Vector3(0, -0.045, toe_dir * 0.065), Vector3(0.115, 0.085, 0.29), shoe_m)
	boxm(shin["end"], Vector3(0, -0.085, toe_dir * 0.065), Vector3(0.125, 0.03, 0.30), MATS["white_paint"])
	return {"hip": thigh["pivot"], "knee": shin["pivot"], "ankle": shin["end"]}

func _head(parent: Node, center: Vector3, f: float, skin_m: Material, hair_m: Material, shirt_m: Material, style: int) -> void:
	# f = +1 faces +z, -1 faces -z. Features vary per person via style.
	var v := style % 8
	var eye_dx: float = [0.066, 0.072, 0.062, 0.070, 0.064, 0.074, 0.068, 0.060][v]
	var eye_r: float = [0.027, 0.024, 0.030, 0.026, 0.029, 0.025, 0.028, 0.031][v]
	var brow_tilt: float = [0.10, -0.06, 0.18, 0.02, -0.14, 0.08, 0.22, -0.02][v]
	var mouth_w: float = [0.068, 0.052, 0.078, 0.060, 0.072, 0.055, 0.082, 0.064][v]
	var smile: float = [0.35, 0.10, 0.55, 0.25, 0.45, 0.15, 0.65, 0.30][v]
	var nose_s: float = [1.0, 0.8, 1.15, 0.9, 1.05, 0.85, 1.2, 0.75][v]
	var face_w: float = [0.92, 0.98, 0.88, 0.95, 0.90, 1.0, 0.94, 0.86][v]
	var head := _joint(parent, center)
	# skull + jaw/cheeks + ears
	spherem(head, Vector3.ZERO, 0.19, skin_m, Vector3(face_w, 1.06, 0.98))
	spherem(head, Vector3(0, -0.095, f * 0.035), 0.125, skin_m, Vector3(face_w * 0.88, 0.82, 0.92))
	for ax in [-1.0, 1.0]:
		spherem(head, Vector3(ax * 0.175 * face_w, -0.015, 0), 0.045, skin_m, Vector3(0.45, 0.85, 0.65))
	# eyes: white + pupil + highlight, eyelid line above
	var white_m := _pmat(Color(0.97, 0.96, 0.94), 0.35)
	var pupil_m := _pmat(Color(0.10, 0.08, 0.07), 0.25)
	for ax in [-1.0, 1.0]:
		spherem(head, Vector3(ax * eye_dx, 0.018, f * 0.158), eye_r, white_m, Vector3(1.0, 1.18, 0.55))
		spherem(head, Vector3(ax * eye_dx, 0.020, f * (0.158 + eye_r * 0.42)), eye_r * 0.52, pupil_m, Vector3(1.0, 1.1, 0.5))
		spherem(head, Vector3(ax * eye_dx + 0.008, 0.034, f * (0.158 + eye_r * 0.62)), eye_r * 0.20, white_m)
		var brow := boxm(head, Vector3(ax * eye_dx, 0.088, f * 0.168), Vector3(0.072, 0.015, 0.02), hair_m)
		brow.rotation.z = -ax * brow_tilt
		brow.rotation.y = ax * f * 0.18
	# nose: bridge + tip
	var nose_m := _pmat(skin_m.albedo_color.darkened(0.07), 0.62)
	var nose := cylm(head, Vector3(0, -0.028, f * 0.178), 0.010 * nose_s, 0.027 * nose_s, 0.075, nose_m, Vector3.ZERO, 10)
	nose.rotation.x = f * 1.25
	spherem(head, Vector3(0, -0.058, f * 0.190), 0.021 * nose_s, nose_m, Vector3(1.15, 0.8, 0.9))
	# mouth: center line + upturned corners scaled by smile
	var mouth_m := _pmat(Color(0.45, 0.22, 0.20), 0.6)
	boxm(head, Vector3(0, -0.118, f * 0.160), Vector3(mouth_w, 0.013, 0.018), mouth_m)
	for ax in [-1.0, 1.0]:
		var corner := boxm(head, Vector3(ax * (mouth_w * 0.5 + 0.008), -0.118 + smile * 0.016, f * 0.152),
			Vector3(0.026, 0.011, 0.016), mouth_m)
		corner.rotation.z = ax * smile * 0.9
	# subtle cheeks
	var cheek_m := _pmat(Color(0.94, 0.62, 0.55), 0.8)
	for ax in [-1.0, 1.0]:
		spherem(head, Vector3(ax * 0.105, -0.062, f * 0.138), 0.034, cheek_m, Vector3(1.0, 0.72, 0.4))
	# glasses for two of the eight
	if v == 2 or v == 5:
		var frame_m := _pmat(Color(0.16, 0.15, 0.17), 0.4, 0.3)
		for ax in [-1.0, 1.0]:
			var ex: float = ax * eye_dx
			boxm(head, Vector3(ex, 0.062, f * 0.185), Vector3(0.088, 0.012, 0.012), frame_m)
			boxm(head, Vector3(ex, -0.026, f * 0.185), Vector3(0.088, 0.012, 0.012), frame_m)
			boxm(head, Vector3(ex - 0.044, 0.018, f * 0.185), Vector3(0.012, 0.088, 0.012), frame_m)
			boxm(head, Vector3(ex + 0.044, 0.018, f * 0.185), Vector3(0.012, 0.088, 0.012), frame_m)
			boxm(head, Vector3(ax * 0.165, 0.045, f * 0.06), Vector3(0.012, 0.012, 0.24), frame_m)
		boxm(head, Vector3(0, 0.045, f * 0.185), Vector3(0.05, 0.012, 0.012), frame_m)
	_hair(head, Vector3(0, 0.01, 0), hair_m, shirt_m, style, f)

func _torso(parent: Node, pelvis_y: float, shirt_m: Material, pants_m: Material) -> void:
	# pelvis + tapered chest + collar
	boxm(parent, Vector3(0, pelvis_y, 0), Vector3(0.37, 0.21, 0.27), pants_m)
	var chest := MeshInstance3D.new()
	var tcap := CapsuleMesh.new()
	tcap.radius = 0.205
	tcap.height = 0.64
	tcap.radial_segments = 16
	tcap.material = shirt_m
	chest.mesh = tcap
	chest.position = Vector3(0, pelvis_y + 0.30, 0)
	chest.scale = Vector3(1.14, 1.0, 0.80)
	parent.add_child(chest)
	cylm(parent, Vector3(0, pelvis_y + 0.60, 0), 0.105, 0.125, 0.07, shirt_m, Vector3.ZERO, 14)

func _make_person(shirt: Color, pants: Color, skin: Color, hair: Color, style: int, hscale: float) -> Dictionary:
	var root := Node3D.new()
	root.scale = Vector3.ONE * hscale
	var shirt_m := _tmat(_noise_tex(80 + style, 0.18, 0.08, 0.6), shirt, 0.92)
	var pants_m := _tmat(_noise_tex(90 + style, 0.18, 0.08, 0.6), pants, 0.94)
	var skin_m := _pmat(skin, 0.62)
	var hair_m := _pmat(hair, 0.78)
	var shoe_m := _pmat(Color(0.22, 0.20, 0.20), 0.6)
	# ---- standing / walking rig (faces +z), with shoulder/elbow/wrist and hip/knee/ankle joints ----
	var stand := Node3D.new()
	root.add_child(stand)
	_torso(stand, 0.92, shirt_m, pants_m)
	var joints := {}
	var arm_l := _arm(stand, -1.0, 1.42, shirt_m, skin_m)
	var arm_r := _arm(stand, 1.0, 1.42, shirt_m, skin_m)
	var leg_l := _leg(stand, -1.0, 0.90, pants_m, shoe_m, 1.0)
	var leg_r := _leg(stand, 1.0, 0.90, pants_m, shoe_m, 1.0)
	joints["sh_l"] = arm_l["sh"]; joints["el_l"] = arm_l["el"]
	joints["sh_r"] = arm_r["sh"]; joints["el_r"] = arm_r["el"]
	joints["hip_l"] = leg_l["hip"]; joints["knee_l"] = leg_l["knee"]; joints["ankle_l"] = leg_l["ankle"]
	joints["hip_r"] = leg_r["hip"]; joints["knee_r"] = leg_r["knee"]; joints["ankle_r"] = leg_r["ankle"]
	cylm(stand, Vector3(0, 1.56, 0), 0.062, 0.072, 0.15, skin_m, Vector3.ZERO, 12)
	_head(stand, Vector3(0, 1.74, 0), 1.0, skin_m, hair_m, shirt_m, style)
	# ---- seated pose (faces -z): thighs forward, knees bent, hands toward the lap bar ----
	var sit := Node3D.new()
	sit.visible = false
	root.add_child(sit)
	_torso(sit, 0.10, shirt_m, pants_m)
	for ax in [-1.0, 1.0]:
		var arm := _arm(sit, ax, 0.60, shirt_m, skin_m)
		arm["sh"].rotation = Vector3(0.52, 0, ax * 0.14)
		arm["el"].rotation.x = 0.82
		var leg := _leg(sit, ax, 0.08, pants_m, shoe_m, -1.0)
		leg["hip"].rotation.x = 1.42
		leg["knee"].rotation.x = -1.38
		leg["ankle"].rotation.x = -0.04
	cylm(sit, Vector3(0, 0.74, 0), 0.062, 0.072, 0.15, skin_m, Vector3.ZERO, 12)
	_head(sit, Vector3(0, 0.92, 0), -1.0, skin_m, hair_m, shirt_m, style)
	return {"node": root, "stand": stand, "sit": sit, "joints": joints}

func _pose_neutral(p: Dictionary) -> void:
	var j: Dictionary = p["joints"]
	j["sh_l"].rotation = Vector3(0.03, 0, -0.10)
	j["sh_r"].rotation = Vector3(-0.03, 0, 0.10)
	j["el_l"].rotation.x = -0.20
	j["el_r"].rotation.x = -0.16
	j["hip_l"].rotation.x = 0.02
	j["hip_r"].rotation.x = -0.02
	j["knee_l"].rotation.x = 0.04
	j["knee_r"].rotation.x = 0.04
	j["ankle_l"].rotation.x = -0.02
	j["ankle_r"].rotation.x = -0.02
	p["stand"].rotation = Vector3.ZERO

func _pose_walk(p: Dictionary, phase: float) -> void:
	# gait: legs swing from the hip, knees fold during swing-through,
	# arms counter-swing from the shoulder with a natural elbow bend
	var j: Dictionary = p["joints"]
	var s := sin(phase)
	var c := cos(phase)
	j["hip_l"].rotation.x = -s * 0.55
	j["hip_r"].rotation.x = s * 0.55
	j["knee_l"].rotation.x = clampf(-c, 0.0, 1.0) * 0.85 + 0.05
	j["knee_r"].rotation.x = clampf(c, 0.0, 1.0) * 0.85 + 0.05
	j["ankle_l"].rotation.x = -(j["hip_l"].rotation.x + j["knee_l"].rotation.x) * 0.55
	j["ankle_r"].rotation.x = -(j["hip_r"].rotation.x + j["knee_r"].rotation.x) * 0.55
	j["sh_l"].rotation = Vector3(s * 0.48, 0, -0.10)
	j["sh_r"].rotation = Vector3(-s * 0.48, 0, 0.10)
	j["el_l"].rotation.x = -(0.34 - 0.20 * s)
	j["el_r"].rotation.x = -(0.34 + 0.20 * s)
	p["stand"].rotation = Vector3(0.055, s * 0.05, s * 0.035)

func _hair(parent: Node, head: Vector3, hair_m: Material, shirt_m: Material, style: int, f: float) -> void:
	# sits back/up on the skull so the face stays clear
	match style % 4:
		0:
			spherem(parent, head + Vector3(0, 0.065, -0.055 * f), 0.198, hair_m, Vector3(0.97, 0.84, 1.0))
		1:
			spherem(parent, head + Vector3(0, 0.07, -0.06 * f), 0.198, hair_m, Vector3(0.97, 0.86, 1.0))
			spherem(parent, head + Vector3(0, 0.19, -0.17 * f), 0.092, hair_m)
		2:
			cylm(parent, head + Vector3(0, 0.15, -0.02 * f), 0.165, 0.19, 0.13, shirt_m, Vector3.ZERO, 16)
			boxm(parent, head + Vector3(0, 0.095, 0.235 * f), Vector3(0.26, 0.03, 0.18), shirt_m)
			spherem(parent, head + Vector3(0, 0.05, -0.085 * f), 0.193, hair_m, Vector3(0.96, 0.72, 0.95))
		3:
			spherem(parent, head + Vector3(0, 0.065, -0.06 * f), 0.203, hair_m, Vector3(0.99, 0.90, 1.02))
			boxm(parent, head + Vector3(0, -0.20, -0.165 * f), Vector3(0.34, 0.52, 0.12), hair_m)


func _seat_world_x(seat: int) -> float:
	var ci := seat / 2
	return CAR_OFFSETS[ci] - 0.30

func _build_passengers() -> void:
	var shirts := [Color(0.86, 0.52, 0.26), Color(0.36, 0.54, 0.78), Color(0.48, 0.68, 0.40), Color(0.82, 0.48, 0.58),
		Color(0.90, 0.76, 0.38), Color(0.58, 0.50, 0.76), Color(0.36, 0.68, 0.66), Color(0.92, 0.90, 0.86)]
	var pants := [Color(0.32, 0.38, 0.54), Color(0.42, 0.40, 0.38), Color(0.48, 0.52, 0.42), Color(0.56, 0.44, 0.34),
		Color(0.34, 0.42, 0.60), Color(0.28, 0.28, 0.30), Color(0.60, 0.54, 0.44), Color(0.42, 0.50, 0.64)]
	var skins := [Color(0.94, 0.74, 0.58), Color(0.86, 0.62, 0.46), Color(0.97, 0.80, 0.66), Color(0.72, 0.50, 0.36)]
	var hairs := [Color(0.14, 0.11, 0.09), Color(0.32, 0.20, 0.11), Color(0.07, 0.07, 0.09), Color(0.50, 0.34, 0.18)]
	var heights := [1.0, 0.96, 0.82, 1.03, 0.94, 1.0, 0.86, 0.98]
	for i in 8:
		var p := _make_person(shirts[i], pants[i], skins[i % 4], hairs[i % 4], i, heights[i])
		add_child(p["node"])
		p["seat"] = i
		p["phase"] = "queue"
		p["wp"] = []
		p["bob"] = rng.randf() * 6.28
		p["walk_phase"] = rng.randf() * 6.28
		passengers.append(p)
	_reset_queue()

func _reset_queue() -> void:
	var total := _queue_total()
	for i in passengers.size():
		var p: Dictionary = passengers[i]
		if p["node"].get_parent() != self:
			p["node"].reparent(self)
		p["node"].visible = true
		p["stand"].visible = true
		p["sit"].visible = false
		p["phase"] = "queue"
		p["wp"] = []
		_pose_neutral(p)
		# spaced along the switchback queue, front of the line nearest the station
		var d := total - (5.0 + float(i) * 3.4)
		p["queue_d"] = d
		var pos := _queue_pos_at(d)
		var ahead := _queue_pos_at(minf(total, d + 0.6))
		p["node"].global_position = pos
		var dir := ahead - pos
		p["node"].rotation = Vector3(0, atan2(dir.x, dir.z), 0)
# ---------- HUD ----------
func _hud_label(parent: Node, text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", Color(0.97, 0.97, 0.95))
	if font:
		l.add_theme_font_override("font", font)
	parent.add_child(l)
	return l

func _build_hud() -> void:
	var layer := CanvasLayer.new()
	hud_layer = layer
	add_child(layer)
	var panel := PanelContainer.new()
	panel.position = Vector2(16, 14)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.10, 0.12, 0.72)
	sb.corner_radius_top_left = 8
	sb.corner_radius_top_right = 8
	sb.corner_radius_bottom_left = 8
	sb.corner_radius_bottom_right = 8
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	panel.add_theme_stylebox_override("panel", sb)
	layer.add_child(panel)
	var vbox := VBoxContainer.new()
	panel.add_child(vbox)
	_hud_label(vbox, "遺跡探検トロッコ 営業中", 20)
	hud_objective = _hud_label(vbox, "", 17)
	hud_rating = _hud_label(vbox, "評価：100", 17)
	_hud_label(vbox, "WASD 移動 / マウス 視点 / E 操作 / Space連打 坂の巻き上げ", 13).modulate = Color(1, 1, 1, 0.75)
	hud_prompt = _hud_label(layer, "", 21)
	hud_prompt.anchor_left = 0.5
	hud_prompt.anchor_right = 0.5
	hud_prompt.anchor_top = 1.0
	hud_prompt.anchor_bottom = 1.0
	hud_prompt.offset_left = -260
	hud_prompt.offset_top = -92
	hud_prompt.offset_right = 260
	hud_prompt.offset_bottom = -58
	hud_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hud_prompt.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
	hud_prompt.add_theme_constant_override("shadow_offset_x", 2)
	hud_prompt.add_theme_constant_override("shadow_offset_y", 2)
	hud_message = _hud_label(layer, "", 24)
	hud_message.anchor_left = 0.5
	hud_message.anchor_right = 0.5
	hud_message.offset_left = -360
	hud_message.offset_top = 84
	hud_message.offset_right = 360
	hud_message.offset_bottom = 124
	hud_message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hud_message.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
	hud_message.add_theme_constant_override("shadow_offset_x", 2)
	hud_message.add_theme_constant_override("shadow_offset_y", 2)
	hud_rating_flash = _hud_label(layer, "評価ダウン！", 34)
	hud_rating_flash.anchor_left = 0.5
	hud_rating_flash.anchor_right = 0.5
	hud_rating_flash.offset_left = -200
	hud_rating_flash.offset_top = 128
	hud_rating_flash.offset_right = 200
	hud_rating_flash.offset_bottom = 176
	hud_rating_flash.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hud_rating_flash.add_theme_color_override("font_color", Color(1.0, 0.36, 0.28))
	hud_rating_flash.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
	hud_rating_flash.add_theme_constant_override("shadow_offset_x", 2)
	hud_rating_flash.add_theme_constant_override("shadow_offset_y", 2)
	hud_rating_flash.visible = false
	var cross := _hud_label(layer, "+", 18)
	hud_cross = cross
	cross.anchor_left = 0.5
	cross.anchor_right = 0.5
	cross.anchor_top = 0.5
	cross.anchor_bottom = 0.5
	cross.position = Vector2(-8, -14)
	cross.modulate = Color(1, 1, 1, 0.8)
	hud_pedal_bg = ColorRect.new()
	hud_pedal_bg.color = Color(0.05, 0.06, 0.08, 0.75)
	hud_pedal_bg.anchor_left = 0.5
	hud_pedal_bg.anchor_right = 0.5
	hud_pedal_bg.anchor_top = 1.0
	hud_pedal_bg.anchor_bottom = 1.0
	hud_pedal_bg.offset_left = -170
	hud_pedal_bg.offset_top = -140
	hud_pedal_bg.offset_right = 170
	hud_pedal_bg.offset_bottom = -120
	hud_pedal_bg.visible = false
	layer.add_child(hud_pedal_bg)
	hud_pedal_fill = ColorRect.new()
	hud_pedal_fill.color = Color(0.95, 0.62, 0.18)
	hud_pedal_fill.position = Vector2(3, 3)
	hud_pedal_fill.size = Vector2(0, 14)
	hud_pedal_bg.add_child(hud_pedal_fill)

func _show_message(text: String) -> void:
	hud_message.text = text
	message_timer = 3.2

# ---------- flow ----------
func _open_gate() -> void:
	if state == State.WAIT_ALIGHT_OPEN:
		gate_target_alight = 1.0
		state = State.ALIGHTING
		_show_message("降り場のゲートを開けました。降車中…")
		for i in passengers.size():
			var p: Dictionary = passengers[i]
			var sx := _seat_world_x(i)
			var cx: float = CAR_OFFSETS[i / 2]
			p["node"].reparent(self)
			p["stand"].visible = true
			p["sit"].visible = false
			p["node"].global_position = Vector3(sx, PLATFORM_Y, -1.85)
			p["node"].rotation = Vector3(0, PI, 0)
			p["phase"] = "walk"
			# out through the alighting platform gates, west along the
			# unload platform, down the ramp and past the expedition shop
			p["wp"] = [Vector3(cx, PLATFORM_Y, -2.45), Vector3(cx, PLATFORM_Y, -3.80),
				Vector3(-10.8, PLATFORM_Y, -3.95), Vector3(-12.9, PLATFORM_Y, -2.2),
				Vector3(-14.9, 0.0, -2.2), Vector3(-15.6, 0.0, 0.5),
				Vector3(-15.6, 0.0, 11.5), Vector3(-13.9, 0.0, 13.4),
				Vector3(-12.8, 0.0, 16.6), Vector3(-12.8, 0.0, 19.2)]
		return
	if state != State.WAIT_GATE:
		_show_message("今はゲートを開けられません")
		return
	gate_target = 1.0
	state = State.BOARDING
	_show_message("ゲートを開けました。乗車中…")
	for i in passengers.size():
		var p: Dictionary = passengers[i]
		var sx := _seat_world_x(i)
		var cx: float = CAR_OFFSETS[i / 2]
		p["phase"] = "walk"
		# advance along the remaining switchback queue, up the station ramp,
		# into their car's lane and through its air gate to their seat
		var wp: Array = []
		var acc := 0.0
		for j in QUEUE_PATH.size() - 1:
			var seg := QUEUE_PATH[j].distance_to(QUEUE_PATH[j + 1])
			if acc + seg > p["queue_d"] + 0.15:
				wp.append(QUEUE_PATH[j + 1])
			acc += seg
		wp.append(Vector3(cx, PLATFORM_Y, 6.35))
		wp.append(Vector3(cx, PLATFORM_Y, 3.55))
		wp.append(Vector3(cx, PLATFORM_Y, 2.45))
		wp.append(Vector3(sx, PLATFORM_Y, 1.85))
		p["wp"] = wp

func _close_gate() -> void:
	if state == State.WAIT_ALIGHT_CLOSE:
		gate_target_alight = 0.0
		_reset_cycle()
		return
	if state != State.WAIT_CLOSE:
		_show_message("今はゲートを閉められません")
		return
	gate_target = 0.0
	state = State.BAR_CHECK
	_show_message("ゲートを閉めました。安全バーを確認してください")
func _check_bar(idx: int) -> void:
	var b: Dictionary = bars[idx]
	if b["checked"]:
		return
	b["checked"] = true
	b["lamp_mat"].albedo_color = Color(0.25, 0.85, 0.35)
	b["lamp_mat"].emission = Color(0.25, 0.85, 0.35)
	var done := 0
	for bb in bars:
		if bb["checked"]:
			done += 1
	if done >= bars.size():
		state = State.READY
		_show_message("全席確認OK。発車できます")
	else:
		_show_message("安全バー確認 %d / %d" % [done, bars.size()])

func _dispatch() -> void:
	if state == State.BAR_CHECK:
		_show_message("まだ確認できていない安全バーがあります")
		return
	if state != State.READY:
		_show_message("まだ発車できません")
		return
	state = State.RUNNING
	travelled = 0.0
	train_v = 0.5
	pedal_active = false
	mash_timer = 99.0
	lift_stopped = false
	_show_message("発車！ 坂に来たら自転車で巻き上げ")

func _arrive() -> void:
	state = State.WAIT_ALIGHT_OPEN
	train_v = 0.0
	train_s = station_s
	_update_train_transform()
	_show_message("到着しました。操作盤でゲートを開けて降車案内してください")

func _seat_passenger(p: Dictionary) -> void:
	var seat: int = p["seat"]
	var ci := seat / 2
	var si := seat % 2
	p["node"].reparent(cars[ci])
	p["node"].position = Vector3(SEAT_X[si], 0.78, 0.28)
	p["node"].rotation = Vector3.ZERO
	p["stand"].visible = false
	p["sit"].visible = true
	p["phase"] = "seated"

func _all_seated() -> bool:
	for p in passengers:
		if p["phase"] != "seated":
			return false
	return true

func _all_gone() -> bool:
	for p in passengers:
		if p["phase"] != "gone":
			return false
	return true

func _reset_cycle() -> void:
	for b in bars:
		b["checked"] = false
		b["lamp_mat"].albedo_color = Color(0.85, 0.18, 0.15)
		b["lamp_mat"].emission = Color(0.85, 0.18, 0.15)
	_reset_queue()
	state = State.WAIT_GATE
	_show_message("次のお客さまをご案内できます")

# ---------- update ----------
func _process(delta: float) -> void:
	if ferris_wheel:
		ferris_wheel.rotation.z += delta * 0.05
	# air gates animate: each car's pair of doors swings toward the platform
	gate_open = move_toward(gate_open, gate_target, delta * 1.4)
	gate_open_alight = move_toward(gate_open_alight, gate_target_alight, delta * 1.4)
	for g in gate_pivots:
		var amt: float = gate_open if g["side"] > 0.0 else gate_open_alight
		var swing := amt * amt * (3.0 - 2.0 * amt)  # smoothstep
		g["pivot"].rotation.y = g["sign"] * swing * 1.78
	# passengers walking
	for p in passengers:
		if p["phase"] == "walk":
			_move_passenger(p, delta)
	if state == State.BOARDING and _all_seated():
		state = State.WAIT_CLOSE
		_show_message("全員乗車しました。ゲートを閉めてください")
	if state == State.ALIGHTING and _all_gone():
		state = State.WAIT_ALIGHT_CLOSE
		_show_message("降車完了。操作盤でゲートを閉めてください")
	# bars animate down when checked
	for b in bars:
		var target := 0.0 if b["checked"] else -1.15
		b["pivot"].rotation.x = move_toward(b["pivot"].rotation.x, target, delta * 3.0)
	if state == State.RUNNING and shot_mode == 0:
		_update_train(delta)
	if message_timer > 0.0:
		message_timer -= delta
		if message_timer <= 0.0:
			hud_message.text = ""
	if shot_mode == 0 and not autotest and not movie_mode and not pedal_active:
		_update_player(delta)
	if pedal_active and not movie_mode:
		_update_pedal_camera()
		_pose_avatar()
	if rating_flash > 0.0:
		rating_flash = maxf(0.0, rating_flash - delta)
	_update_panel_visuals(delta)
	_update_interact()
	_update_hud()
	if autotest:
		_run_autotest(delta)
	if movie_mode:
		_run_movie()
	if shot_mode > 0:
		shot_frames += 1
		if shot_frames == 18:
			_capture_shot()

func _move_passenger(p: Dictionary, delta: float) -> void:
	var node: Node3D = p["node"]
	var wp: Array = p["wp"]
	if wp.is_empty():
		if state == State.BOARDING:
			_seat_passenger(p)
		else:
			p["phase"] = "gone"
			node.visible = false
		return
	var target: Vector3 = wp[0]
	var to := target - node.global_position
	to.y = 0.0
	if to.length() < 0.12:
		wp.pop_front()
		p["wp"] = wp
		return
	var dir := to.normalized()
	var step := 1.55 * delta
	if to.length() <= step:
		node.global_position.x = target.x
		node.global_position.z = target.z
		wp.pop_front()
		p["wp"] = wp
		return
	node.global_position += dir * step
	p["walk_phase"] += delta * 7.4
	_pose_walk(p, p["walk_phase"])
	node.global_position.y = move_toward(node.global_position.y, target.y, delta * 1.3) + absf(cos(p["walk_phase"])) * 0.035
	node.rotation.y = atan2(dir.x, dir.z)

func _update_train(delta: float) -> void:
	var lift_a := fmod(lift_start_s - station_s + track_length, track_length)
	var lift_b := fmod(lift_top_s - station_s + track_length, track_length)
	in_lift = travelled > lift_a and travelled < lift_b
	mash_timer += delta
	if pedal_active and ((autotest and not autotest_pedal_pause) or movie_mode):
		_pedal_mash()  # scripted mashing for autotest / movie capture
	# reaching the slope mounts the player on the winch bicycle;
	# cresting it returns them to the control panel
	if not pedal_active and travelled >= lift_a and travelled < lift_b:
		_mount_bicycle()
	elif pedal_active and travelled >= lift_b:
		_dismount_bicycle()
	var remaining := track_length - travelled
	if pedal_active:
		# mashing: smooth constant climb; stop mashing: stops right away,
		# no coasting and no rollback. A short grace creep right after
		# mounting gives the player a moment to start mashing.
		var mashing := mash_timer < MASH_WINDOW
		pedal_grace = maxf(0.0, pedal_grace - delta)
		var target_v := 0.0
		if mashing:
			target_v = LIFT_SPEED
		elif pedal_grace > 0.0:
			target_v = LIFT_SPEED * 0.55
		var rate := 2.6 if target_v > train_v else 7.0
		train_v = move_toward(train_v, target_v, delta * rate)
		pedal_angle += train_v * delta * 2.4
		# stopping on the slope costs rating: a flat hit per stop,
		# then a steady drain while it stays stopped
		if train_v < 0.05 and not mashing and pedal_grace <= 0.0:
			if not lift_stopped:
				lift_stopped = true
				rating = maxf(0.0, rating - 1.0)
				rating_flash = 30.0  # dev shot: keep the flash up until capture
				_show_message("止まった！ 評価ダウン")
			rating = maxf(0.0, rating - delta * 2.0)
		elif train_v >= 0.3:
			lift_stopped = false
	elif travelled < lift_a:
		# auto-run from the station to the foot of the slope
		train_v = move_toward(train_v, 3.2, delta * 1.5)
	else:
		var h := _sample(train_s).y
		var target_v := sqrt(maxf(9.0, 2.0 * 9.8 * 0.55 * (5.2 - h) + 9.0))
		if remaining < 16.0:
			target_v = minf(target_v, maxf(0.9, remaining * 0.30))
		train_v = move_toward(train_v, target_v, delta * 4.5)
	var step := train_v * delta
	travelled += step
	train_s = fmod(train_s + step, track_length)
	_update_train_transform()
	if remaining < 0.25 and travelled > lift_b:
		_arrive()

func _update_train_transform() -> void:
	for ci in cars.size():
		var s: float = train_s + CAR_OFFSETS[ci]
		var p := _sample(s)
		var t := _tangent(s)
		var side := t.cross(Vector3.UP).normalized()
		var up := side.cross(t).normalized()
		cars[ci].global_transform = Transform3D(Basis(side, up, -t), p + up * 0.16)

func _update_player(delta: float) -> void:
	var speed := 4.6 if Input.is_key_pressed(KEY_SHIFT) else 2.9
	var fwd := Vector3(-sin(yaw), 0, -cos(yaw))
	var right := Vector3(cos(yaw), 0, -sin(yaw))
	var move := Vector3.ZERO
	if Input.is_key_pressed(KEY_W): move += fwd
	if Input.is_key_pressed(KEY_S): move -= fwd
	if Input.is_key_pressed(KEY_D): move += right
	if Input.is_key_pressed(KEY_A): move -= right
	if move.length() > 0.0:
		player_pos += move.normalized() * speed * delta
	player_pos.x = clampf(player_pos.x, -11.2, 11.2)
	player_pos.z = clampf(player_pos.z, 1.95, 8.7)
	player_pos.y = PLATFORM_Y
	camera.global_position = player_pos + Vector3(0, 1.62, 0)
	camera.rotation = Vector3(pitch, yaw, 0)

func _unhandled_input(event: InputEvent) -> void:
	if shot_mode > 0 or autotest or movie_mode:
		return
	if event is InputEventMouseButton and event.pressed and not mouse_captured:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		mouse_captured = true
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		mouse_captured = false
	if event is InputEventMouseMotion and mouse_captured:
		yaw -= event.relative.x * 0.0024
		pitch = clampf(pitch - event.relative.y * 0.0024, -1.25, 1.25)
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_E:
			_do_interact()
		if event.keycode == KEY_SPACE and pedal_active:
			_pedal_mash()

func _update_interact() -> void:
	interact_kind = ""
	interact_index = -1
	if pedal_active:
		return
	if shot_mode > 0 and shot_mode > 2:
		return
	var pp := player_pos
	# panel buttons: nearest to the view direction while standing at the panel
	if pp.distance_to(PANEL_POS) < 2.7:
		var cam := pp + Vector3(0, 1.62, 0)
		var fwd := Vector3(-sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch))
		var best_ang := 0.42
		for kind in panel_buttons:
			var to: Vector3 = panel_buttons[kind]["pos"] - cam
			var ang := fwd.angle_to(to.normalized())
			if ang < best_ang:
				best_ang = ang
				interact_kind = kind
		if interact_kind != "":
			return
	if state == State.BAR_CHECK:
		var best := 3.1
		for i in bars.size():
			if bars[i]["checked"]:
				continue
			var ci: int = bars[i]["car"]
			var seat_pos := Vector3(CAR_OFFSETS[ci] - 0.2, PLATFORM_Y, SEAT_X[bars[i]["seat"]])
			var d := pp.distance_to(seat_pos)
			if d < best:
				best = d
				interact_kind = "bar"
				interact_index = i

func _do_interact() -> void:
	if panel_buttons.has(interact_kind):
		panel_buttons[interact_kind]["press"] = 1.0
	match interact_kind:
		"gate_open": _open_gate()
		"gate_close": _close_gate()
		"bar": _check_bar(interact_index)
		"dispatch": _dispatch()

func _update_hud() -> void:
	var obj := ""
	match state:
		State.WAIT_GATE: obj = "目標：操作盤（先頭付近）でゲートを開けて乗車案内"
		State.BOARDING: obj = "目標：乗車が終わるまで待つ"
		State.WAIT_CLOSE: obj = "目標：操作盤でゲートを閉める"
		State.BAR_CHECK:
			var done := 0
			for b in bars:
				if b["checked"]: done += 1
			obj = "目標：列車の横を歩いて安全バーを確認 %d / %d" % [done, bars.size()]
		State.READY: obj = "目標：操作盤で発車ボタン"
		State.RUNNING:
			if pedal_active:
				obj = "目標：Space連打で巻き上げ！ 止まると評価ダウン"
			else:
				obj = "走行中　坂に来たら自転車で巻き上げ"
		State.ALIGHTING: obj = "目標：降車が終わるまで待つ"
		State.WAIT_ALIGHT_OPEN: obj = "目標：操作盤でゲートを開けて降車案内"
		State.WAIT_ALIGHT_CLOSE: obj = "目標：操作盤でゲートを閉める"
	hud_objective.text = obj
	var prompt := ""
	match interact_kind:
		"gate_open": prompt = "[E] ゲートを開ける" + ("" if _panel_button_enabled("gate_open") else "（今は押せません）")
		"gate_close": prompt = "[E] ゲートを閉める" + ("" if _panel_button_enabled("gate_close") else "（今は押せません）")
		"bar": prompt = "[E] 安全バーを確認する"
		"dispatch": prompt = "[E] 発車する" + ("" if _panel_button_enabled("dispatch") else "（今は押せません）")
	if pedal_active:
		prompt = "[Space] 連打！" + ("　止まってる！評価ダウン中" if lift_stopped else "")
	hud_prompt.text = prompt
	hud_pedal_bg.visible = pedal_active
	hud_pedal_fill.size.x = clampf(train_v / LIFT_SPEED, 0.0, 1.0) * 334.0
	hud_pedal_fill.color = Color(0.92, 0.30, 0.24) if lift_stopped else Color(0.38, 0.82, 0.42)
	hud_rating.text = "評価：%d" % int(round(rating))
	hud_rating.modulate = Color(1.0, 0.45, 0.38) if rating < 90.0 else Color.WHITE
	hud_rating_flash.visible = rating_flash > 0.0
	if hud_cross:
		hud_cross.visible = not pedal_active

# ---------- screenshot / autotest ----------
func _setup_seated(bars_closed: bool) -> void:
	gate_open = 0.0
	gate_target = 0.0
	gate_open_alight = 0.0
	gate_target_alight = 0.0
	for p in passengers:
		_seat_passenger(p)
	for b in bars:
		b["checked"] = bars_closed
		b["pivot"].rotation.x = 0.0 if bars_closed else -1.15
		if bars_closed:
			b["lamp_mat"].albedo_color = Color(0.25, 0.85, 0.35)
			b["lamp_mat"].emission = Color(0.25, 0.85, 0.35)

func _setup_shot(n: int) -> void:
	match n:
		1:
			# switchback queue + entrance arch, station behind
			state = State.WAIT_GATE
			gate_open = 0.0
			gate_target = 0.0
			camera.global_position = Vector3(17.5, 6.5, 27.5)
			camera.look_at(Vector3(-2.0, 1.0, 11.5))
		2:
			# boarding platform: air gates open, passengers boarding
			state = State.BOARDING
			gate_open = 1.0
			gate_target = 1.0
			for g in gate_pivots:
				if g["side"] > 0.0:
					g["pivot"].rotation.y = g["sign"] * 1.78
			for i in passengers.size():
				var p: Dictionary = passengers[i]
				var cx: float = CAR_OFFSETS[i / 2]
				if i % 2 == 0:
					p["node"].global_position = Vector3(cx, PLATFORM_Y, 2.72)
					_pose_walk(p, 0.9 + float(i) * 0.7)
				else:
					p["node"].global_position = Vector3(cx - 0.10, PLATFORM_Y, 3.85)
					_pose_walk(p, 2.4 + float(i) * 0.7)
				p["node"].rotation = Vector3(0, PI, 0)
			camera.global_position = Vector3(8.6, 3.6, 10.8)
			camera.look_at(Vector3(-1.2, 1.3, 1.8))
		3:
			# alighting platform + exit ramp toward the shop path
			state = State.ALIGHTING
			gate_open_alight = 1.0
			gate_target_alight = 1.0
			for g in gate_pivots:
				if g["side"] < 0.0:
					g["pivot"].rotation.y = g["sign"] * 1.78
			_setup_seated(true)
			for i in passengers.size():
				var p: Dictionary = passengers[i]
				if i < 5:
					p["node"].reparent(self)
					p["stand"].visible = true
					p["sit"].visible = false
					var cx: float = CAR_OFFSETS[i / 2]
					p["node"].global_position = Vector3(cx - float(i) * 1.15, PLATFORM_Y, -3.95)
					p["node"].rotation = Vector3(0, -PI / 2, 0)
					_pose_walk(p, 0.8 + float(i) * 0.9)
			camera.global_position = Vector3(-16.5, 5.0, 6.5)
			camera.look_at(Vector3(2.0, 1.1, -3.2))
		4:
			# ride through the ruins: drop under the broken arch
			_setup_seated(true)
			state = State.RUNNING
			train_s = curve.get_closest_offset(Vector3(10.5, 3.2, -21))
			travelled = fmod(train_s - station_s + track_length, track_length)
			train_v = 6.0
			_update_train_transform()
			camera.global_position = Vector3(-2.5, 7.5, -3.5)
			camera.look_at(Vector3(9.5, 2.6, -21.5))
		6:
			# entrance arch sign close-up
			state = State.WAIT_GATE
			camera.global_position = Vector3(13.9, 3.5, 24.6)
			camera.look_at(Vector3(10.4, 3.8, 18.8))
		7:
			# station sign from the queue yard
			state = State.WAIT_GATE
			camera.global_position = Vector3(6.8, 3.2, 21.5)
			camera.look_at(Vector3(-0.6, PLATFORM_Y + 4.5, 9.55))
		8:
			# queue switchbacks + wait-time board
			state = State.WAIT_GATE
			camera.global_position = Vector3(17.8, 4.6, 23.4)
			camera.look_at(Vector3(4.0, 1.2, 13.8))
		9, 10:
			# winch bicycle from the gameplay side camera, train mid-slope;
			# 9 = mashing smoothly, 10 = stopped with the rating-down display
			_setup_seated(true)
			state = State.RUNNING
			train_s = curve.get_closest_offset(Vector3(15.5, 4.3, -13.5))
			travelled = fmod(train_s - station_s + track_length, track_length)
			in_lift = true
			pedal_active = true
			pedal_angle = 0.7
			avatar["node"].visible = true
			if n == 9:
				train_v = LIFT_SPEED
				mash_timer = 0.0
				rating = 100.0
				_show_message("坂だ！ Space連打でペダルを漕いで巻き上げろ！")
			else:
				train_v = 0.0
				mash_timer = 99.0
				lift_stopped = true
				rating = 96.4
				rating_flash = 30.0  # dev shot: keep the flash up until capture
				_show_message("止まった！ 評価ダウン")
			_update_train_transform()
			_pose_avatar()
			_update_pedal_camera()
		5:
			# wide: queue, station, ruins, park attractions
			_setup_seated(true)
			state = State.RUNNING
			train_s = curve.get_closest_offset(Vector3(15.5, 4.3, -13.5))
			travelled = fmod(train_s - station_s + track_length, track_length)
			train_v = 2.2
			in_lift = true
			_update_train_transform()
			camera.global_position = Vector3(31, 27, 37)
			camera.look_at(Vector3(-4, 0, -9))
func _capture_shot() -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := shot_out if shot_out != "" else "user://shot%d.png" % shot_mode
	var err := img.save_png(path)
	print("[shot] saved ", path, " err=", err, " size=", img.get_size())
	get_tree().quit()

var _autotest_prev_state := -1
var autotest_pedal_pause := false   # stop scripted mashing to test the stop penalty
var autotest_pedal_phase := 0
var autotest_pause_timer := 0.0
var autotest_saw_pedal := false
var autotest_saw_smooth := false

func _press_panel_button(kind: String) -> bool:
	player_pos = PANEL_POS + Vector3(0, 0, 1.7)
	var dir: Vector3 = panel_buttons[kind]["pos"] - (player_pos + Vector3(0, 1.62, 0))
	yaw = atan2(-dir.x, -dir.z)
	pitch = asin(dir.y / dir.length())
	_update_interact()
	if interact_kind != kind:
		print("[autotest] FAIL aim at ", kind, " got ", interact_kind)
		return false
	_do_interact()
	return true

func _run_autotest(delta: float) -> void:
	autotest_timer += delta
	if state != _autotest_prev_state:
		print("[autotest] t=%.1f state=%d" % [autotest_timer, state])
		_autotest_prev_state = state
	match autotest_step:
		0:
			if autotest_timer > 1.0:
				_press_panel_button("dispatch")  # disabled: must not dispatch
				if state != State.WAIT_GATE:
					print("[autotest] FAIL dispatch while disabled")
					get_tree().quit(1)
					return
				_press_panel_button("gate_open")
				autotest_step = 1
		1:
			if state == State.WAIT_CLOSE:
				_press_panel_button("gate_close")
				autotest_step = 2
		2:
			if state == State.BAR_CHECK:
				_press_panel_button("dispatch")  # bars unchecked: must refuse
				if state != State.BAR_CHECK:
					print("[autotest] FAIL dispatch with unchecked bars")
					get_tree().quit(1)
					return
				for i in bars.size():
					_check_bar(i)
				autotest_step = 3
		3:
			if state == State.READY:
				_press_panel_button("dispatch")
				autotest_step = 4
		4:
			var lift_a := fmod(lift_start_s - station_s + track_length, track_length)
			var lift_b := fmod(lift_top_s - station_s + track_length, track_length)
			if pedal_active:
				autotest_saw_pedal = true
			match autotest_pedal_phase:
				0:
					# mounted and climbing smoothly at constant speed, then
					# stop mashing mid-slope to test the stop + rating penalty
					if pedal_active and travelled > lift_a + 3.0:
						if train_v < LIFT_SPEED - 0.25:
							print("[autotest] FAIL climb not smooth, v=", train_v)
							get_tree().quit(1)
							return
						autotest_saw_smooth = true
						autotest_pedal_pause = true
						autotest_pause_timer = 0.0
						autotest_pedal_phase = 1
						print("[autotest] pedal: stop mashing mid-slope")
				1:
					autotest_pause_timer += delta
					if autotest_pause_timer > 2.0:
						if train_v >= 0.05:
							print("[autotest] FAIL train did not stop, v=", train_v)
							get_tree().quit(1)
							return
						if rating >= 100.0:
							print("[autotest] FAIL no rating penalty, rating=", rating)
							get_tree().quit(1)
							return
						print("[autotest] pedal: stopped, rating=", rating, " resume mashing")
						autotest_pedal_pause = false
						autotest_pedal_phase = 2
				2:
					if not pedal_active and travelled > lift_b:
						if player_pos.distance_to(PANEL_POS + Vector3(0, 0, 1.7)) > 0.01:
							print("[autotest] FAIL player not back at panel, pos=", player_pos)
							get_tree().quit(1)
							return
						print("[autotest] pedal: crested, back at panel, rating=", rating)
						autotest_pedal_phase = 3
			if state == State.WAIT_ALIGHT_OPEN:
				if not autotest_saw_pedal or not autotest_saw_smooth or autotest_pedal_phase != 3:
					print("[autotest] FAIL pedal flow incomplete phase=", autotest_pedal_phase)
					get_tree().quit(1)
					return
				_press_panel_button("gate_open")
				autotest_step = 5
		5:
			if state == State.WAIT_ALIGHT_CLOSE:
				_press_panel_button("gate_close")
				autotest_step = 6
		6:
			if state == State.WAIT_GATE:
				print("[autotest] PASS full cycle via panel in %.1f game-sec" % autotest_timer)
				get_tree().quit()
	if autotest_timer > 300.0:
		print("[autotest] FAIL timeout state=", state)
		get_tree().quit(1)

# ---------- movie capture ----------
# Scripted digest for --write-movie: drives the normal flow (panel buttons,
# bar checks) with camera cuts and per-scene time compression. Assumes
# --fixed-fps 30, so one _process call is one movie frame.
func _movie_cam(desired_pos: Vector3, desired_look: Vector3, speed := 2.4) -> void:
	if movie_snap:
		camera.global_position = desired_pos
		movie_look = desired_look
		movie_snap = false
	else:
		var a := 1.0 - exp(-speed / 30.0)
		camera.global_position = camera.global_position.lerp(desired_pos, a)
		movie_look = movie_look.lerp(desired_look, a)
	camera.look_at(movie_look)

func _movie_next_phase(phase: int) -> void:
	movie_phase = phase
	movie_phase_frame = 0
	movie_snap = true
	print("[movie] t=%.1f phase=%d state=%d" % [movie_frame / 30.0, phase, state])

func _run_movie() -> void:
	movie_frame += 1
	movie_phase_frame += 1
	match movie_phase:
		0:  # station wide shot, then open the air gates from the panel
			Engine.time_scale = 1.0
			var k := clampf(movie_phase_frame / 54.0, 0.0, 1.0)
			_movie_cam(Vector3(13.5, 5.4, 14.5).lerp(Vector3(11.0, 4.3, 12.0), k),
				Vector3(-1.0, 1.2, 1.5))
			if movie_phase_frame >= 54:
				_press_panel_button("gate_open")
				_movie_next_phase(1)
		1:  # boarding through each car's air gate
			Engine.time_scale = 2.3
			var k := clampf(movie_phase_frame / 150.0, 0.0, 1.0)
			_movie_cam(Vector3(9.0, 3.2, 9.5).lerp(Vector3(4.5, 2.7, 8.5), k),
				Vector3(-1.5, 1.2, 1.8))
			if state == State.WAIT_CLOSE:
				_press_panel_button("gate_close")
				movie_bar_index = 0
				_movie_next_phase(2)
		2:  # walk the train checking each safety bar
			Engine.time_scale = 1.25
			var idx := mini(movie_bar_index, bars.size() - 1)
			var cx: float = CAR_OFFSETS[bars[idx]["car"]]
			_movie_cam(Vector3(cx + 2.1, 2.35, 3.7), Vector3(cx - 0.2, 1.45, 0.1), 3.2)
			if movie_phase_frame > 15 and (movie_phase_frame - 15) % 19 == 0 \
					and movie_bar_index < bars.size():
				_check_bar(movie_bar_index)
				movie_bar_index += 1
			if state == State.READY and movie_phase_frame > 30:
				_movie_next_phase(3)
		3:  # dispatch from the control panel, watch the train leave
			Engine.time_scale = 1.0
			var btn: Vector3 = panel_buttons["dispatch"]["pos"]
			_movie_cam(Vector3(7.7, 2.45, 5.1), btn + Vector3(-0.5, 0.25, -0.4))
			if movie_phase_frame == 24:
				_press_panel_button("dispatch")
			if movie_phase_frame >= 72:
				_movie_next_phase(4)
		4:  # ride: wide shot for the lift, tracking shot for the drop
			Engine.time_scale = 1.9
			var tp := _sample(train_s)
			# elevated wide shot the whole ride (a following camera ends up
			# behind the station roof on the return leg); push in slightly
			# and tighten the FOV once the train is over the drop
			var k := clampf(travelled / track_length, 0.0, 1.0)
			if k < 0.70:
				_movie_cam(Vector3(25.0, 12.5, 23.0).lerp(Vector3(20.5, 9.5, 16.5), k),
					tp + Vector3(0, 0.8, 0), 1.8)
			else:
				# return leg passes behind the station roof from the east
				# camera, so cut to a north-west elevated shot for it
				if not movie_ride_cut:
					movie_ride_cut = true
					movie_snap = true
				var k2 := clampf((k - 0.70) / 0.30, 0.0, 1.0)
				_movie_cam(Vector3(-21.0, 10.5, -27.0).lerp(Vector3(-16.0, 8.0, -19.0), k2),
					tp + Vector3(0, 0.8, 0), 1.8)
			camera.fov = move_toward(camera.fov, 58.0 if k > 0.38 else 72.0, 0.25)
			if state == State.WAIT_ALIGHT_OPEN:
				_movie_next_phase(5)
		5:  # arrival: open the gates and let passengers alight
			Engine.time_scale = 1.0
			camera.fov = 72.0
			_movie_cam(Vector3(-15.5, 4.6, 5.5), Vector3(1.5, 1.1, -3.0))
			if movie_phase_frame == 18:
				_press_panel_button("gate_open")
			if movie_phase_frame >= 150:
				print("[movie] done frames=%d sec=%.1f" % [movie_frame, movie_frame / 30.0])
				get_tree().quit()
	if movie_frame > 1800:
		print("[movie] FAIL timeout phase=", movie_phase, " state=", state)
		get_tree().quit(1)
