## test_audit_log_persist.gd - the admin audit log survives a restart.
##
## PermissionManager flushed its log every 30 s as an ARRAY into
## DictStore.set_batch, whose contract erases any key whose value is not a
## non-empty Dictionary: every flush DELETED its bucket, so not one audit
## entry was ever persisted. Underneath that, the old flush wrote the whole
## in-memory log into the current hour's bucket on every flush (each entry
## duplicated into every hour it stayed in memory) and the loader reversed
## the newest-first order. The pins: entries round-trip, newest first, each
## exactly once, across hour buckets and repeated flushes.
##
##   cd game && godot --headless --path . --script res://tests/test_audit_log_persist.gd
##
## Exit 0 = all pass.
extends SceneTree

const DictStore = preload("res://adapters/persistence/dict_store.gd")

var _pass := 0
var _fail := 0


func _initialize() -> void:
	await process_frame
	_run()
	print("AuditLogPersist: %d passed, %d failed" % [_pass, _fail])
	quit(0 if _fail == 0 and _pass > 0 else 1)


func _run() -> void:
	# Loaded at runtime: the script names autoloads (GameLog, SecurityService)
	# that only resolve once the tree is up.
	var PMScript = load("res://core/admin/permission_manager.gd")
	var prefix := "audit:log:"
	_wipe(prefix)

	# Three entries across two hour buckets, logged oldest first.
	var pm = PMScript.new()
	pm._audit("audit_probe_admin", "MUTE", "target_1")
	pm._audit("audit_probe_admin", "KICK", "target_2")
	pm._audit("audit_probe_admin", "BAN", "target_3")
	var base: float = floorf(Time.get_unix_time_from_system() / 3600.0) * 3600.0 - 7200.0
	pm._audit_log[2].timestamp = base + 10.0
	pm._audit_log[1].timestamp = base + 20.0
	pm._audit_log[0].timestamp = base + 3600.0 + 5.0
	pm._flush_audit_log()
	_assert(_bucket_keys(prefix).size() >= 1, "a flush leaves an audit bucket in the store")

	var pm2 = PMScript.new()
	pm2._load_audit_log()
	var log2: Array = pm2.get_audit_log(10)
	_assert(log2.size() == 3, "all three entries survive a restart (got %d)" % log2.size())
	_assert(_targets(log2) == ["target_3", "target_2", "target_1"],
		"the reloaded log is newest first (got %s)" % str(_targets(log2)))

	# A second flush with nothing new, then another restart: no duplicates.
	pm2._flush_audit_log()
	pm._flush_audit_log()
	var pm3 = PMScript.new()
	pm3._load_audit_log()
	_assert(pm3.get_audit_log(10).size() == 3, "re-flushing does not duplicate entries (got %d)" % pm3.get_audit_log(10).size())

	# A new entry after the restart joins the persisted ones.
	pm3._audit("audit_probe_admin", "UNMUTE", "target_4")
	pm3._flush_audit_log()
	var pm4 = PMScript.new()
	pm4._load_audit_log()
	var log4: Array = pm4.get_audit_log(10)
	_assert(_targets(log4) == ["target_4", "target_3", "target_2", "target_1"],
		"a post-restart entry persists ahead of the older ones (got %s)" % str(_targets(log4)))

	for p in [pm, pm2, pm3, pm4]:
		p.free()
	_wipe(prefix)


func _bucket_keys(prefix: String) -> Array:
	var out: Array = []
	for k in DictStore.new().all_keys():
		if str(k).begins_with(prefix):
			out.append(k)
	return out


func _wipe(prefix: String) -> void:
	var store := DictStore.new()
	for k in _bucket_keys(prefix):
		store.erase(k)


func _targets(log: Array) -> Array:
	var out: Array = []
	for row in log:
		out.append(str(row.get("target_id", "")))
	return out


func _assert(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
		print("  PASS: %s" % msg)
	else:
		_fail += 1
		print("  FAIL: %s" % msg)
