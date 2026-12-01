extends SceneTree

## test_a11y_keyboard_pass - the keyboard half of #101, as a gate.
##
## A11yService is the keyboard contract: `focus_next`/`focus_prev` step the
## snapshot in tree order, `focus_index` lands on a path, `activate` presses
## what is focused. What no test proved until now is that the CYCLE is total:
## that Tab reaches every actionable the snapshot advertises, that Shift+Tab
## retraces the same ring backwards, that the ring closes, and that a control
## a reader cannot use right now is still LISTED (so it is announced as
## unavailable rather than silently missing from the world).
##
## The service is instantiated directly here: `--script` mode does not boot
## autoloads, and the point is to exercise the real stepping code, not a copy.
##
## Run: godot --headless --path . --script res://tests/test_a11y_keyboard_pass.gd

const A11Y_PATH := "res://core/services/a11y_service.gd"
const MENU_BAR_PATH := "res://ui/components/main_menu_bar.gd"
const MINIMAP_PATH := "res://ui/components/minimap.gd"
const BUFF_BAR_PATH := "res://ui/components/buff_bar.gd"

var _pass := 0
var _fail := 0
var _svc: Node = null

func _initialize() -> void:
	await process_frame
	await _run()
	print("a11y_keyboard_pass: %d passed, %d failed" % [_pass, _fail])
	if _pass == 0:
		print("FAIL: no assertions ran (script did not load or every check was skipped)")
		quit(1)
		return
	quit(0 if _fail == 0 else 1)

func _check(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
		print("PASS: %s" % what)
	else:
		_fail += 1
		print("FAIL: %s" % what)

func _spawn(path: String) -> Node:
	var script = load(path)
	if script == null:
		return null
	var node = script.new()
	root.add_child(node)
	await process_frame
	await process_frame
	return node

func _run() -> void:
	# Prefer the LIVE service (the project boots autoloads even under --script);
	# a probe of the same name would be renamed by the engine and measure a
	# second instance that GameManager never talks to.
	var own_svc := false
	_svc = root.get_node_or_null("A11yService")
	if _svc == null:
		var svc_script = load(A11Y_PATH)
		_check(svc_script != null, "a11y_service.gd loads")
		if svc_script == null:
			return
		_svc = svc_script.new()
		_svc.name = "A11yService"
		root.add_child(_svc)
		own_svc = true
	_check(_svc != null and _svc.has_method("snapshot"), "an A11yService is live at /root/A11yService")
	await process_frame
	await process_frame

	# --- a real surface to walk: the in-world HUD ---------------------------
	await _spawn(MENU_BAR_PATH)
	await _spawn(MINIMAP_PATH)
	await _spawn(BUFF_BAR_PATH)

	var snap: Array = _svc.snapshot()
	_check(snap.size() > 0, "the HUD exposes actionable controls (%d)" % snap.size())

	# --- 1. Every advertised entry is named --------------------------------
	var unnamed: Array = []
	for e in snap:
		var action := str(e.get("action", "")).strip_edges()
		if action == "":
			unnamed.append(str(e.get("path", "?")))
	_check(unnamed.is_empty(), "every actionable announces a name (%d unnamed)" % unnamed.size())
	for u in unnamed:
		print("   unnamed: %s" % u)

	# --- 2. Tab reaches EVERY advertised control ---------------------------
	# The ring is the contract: a control in the snapshot that Tab cannot land
	# on is one a keyboard-only player can never operate, and a screen reader
	# announces a stop the user cannot actually take.
	var reachable := {}
	_svc.focus_index(-1)
	for i in range(snap.size()):
		if not _svc.focus_next():
			break
		for e in _svc.snapshot():
			if bool(e.get("focused", false)):
				reachable[str(e.get("path", ""))] = true
				break
	var unreachable: Array = []
	for e in snap:
		var p := str(e.get("path", ""))
		if not reachable.has(p):
			unreachable.append(p)
	_check(unreachable.is_empty(), "Tab reaches every actionable (%d unreachable)" % unreachable.size())
	for u in unreachable:
		print("   unreachable: %s" % u)

	# --- 3. The ring closes -------------------------------------------------
	# One full lap returns to the first stop; a ring that walks off the end is
	# a dead stop on a keyboard.
	var first_path := ""
	for e in _svc.snapshot():
		if bool(e.get("focused", false)):
			first_path = str(e.get("path", ""))
			break
	var lap := 0
	var closed := false
	for i in range(snap.size()):
		_svc.focus_next()
		lap += 1
		for e in _svc.snapshot():
			if bool(e.get("focused", false)):
				closed = str(e.get("path", "")) == first_path
				break
		if closed:
			break
	_check(closed, "one full lap of Tab returns to the first stop (%d steps of %d)" % [lap, snap.size()])

	# --- 4. Shift+Tab retraces the same ring ------------------------------
	var forward: Array = []
	_svc.focus_index(0)
	for i in range(snap.size()):
		for e in _svc.snapshot():
			if bool(e.get("focused", false)):
				forward.append(str(e.get("path", "")))
				break
		_svc.focus_next()
	var backward: Array = []
	for i in range(forward.size()):
		for e in _svc.snapshot():
			if bool(e.get("focused", false)):
				backward.append(str(e.get("path", "")))
				break
		_svc.focus_prev()
	# backward[k] is the stop k steps BEFORE p0, so the mirror of forward[i]
	# is backward[(n - i) % n] -- one lap back lands on the same start.
	var n := forward.size()
	var mirrored := n > 1
	for i in range(n):
		if forward[i] != backward[(n - i) % n]:
			mirrored = false
			print("   mirror: %d forward=%s backward=%s" % [i, forward[i], backward[(n - i) % n]])
			break
	_check(forward.size() > 1 and mirrored, "Shift+Tab retraces Tab exactly (%d stops)" % forward.size())

	# --- 5. A control a reader cannot use is still LISTED -------------------
	# "Enter World" is disabled until a character is selected. Disabled is not
	# absent: a reader must hear that the action exists and is unavailable,
	# otherwise the screen simply has no way forward.
	var gate := Button.new()
	gate.name = "KeyboardProbeGate"
	gate.text = "Enter World"
	gate.accessibility_name = "Enter World"
	gate.disabled = true
	root.add_child(gate)
	await process_frame
	var gate_entry: Dictionary = {}
	for e in _svc.snapshot():
		if str(e.get("path", "")).ends_with("KeyboardProbeGate"):
			gate_entry = e
			break
	_check(not gate_entry.is_empty(), "a disabled control is still in the snapshot")
	_check(bool(gate_entry.get("disabled", false)), "and it reports disabled, so a reader hears it is unavailable")
	_check(str(gate_entry.get("action", "")) == "Enter World", "and it keeps its spoken name")

	# --- 6. Enabling it is visible without a new snapshot shape ------------
	gate.disabled = false
	await process_frame
	var enabled_entry: Dictionary = {}
	for e in _svc.snapshot():
		if str(e.get("path", "")).ends_with("KeyboardProbeGate"):
			enabled_entry = e
			break
	_check(not bool(enabled_entry.get("disabled", true)), "enabling it flips the announced state")

	# --- 7. Focus lands on the control it names ----------------------------
	var landed: int = _svc.activate_by_action("Enter World")
	_check(landed >= 0, "activate_by_action finds the enabled gate by its spoken name")

	if own_svc:
		_svc.queue_free()
	await process_frame
