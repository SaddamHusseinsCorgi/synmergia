extends SceneTree

## test_webhook_queue - a burst of webhook messages is delivered, not dropped.
##
## WebhookBase owns ONE HTTPRequest node, and an HTTPRequest carries one
## request at a time (a second request() while one is in flight returns
## ERR_BUSY). _process_queue fired the next queued message as soon as the
## previous request had merely STARTED, so in any burst (two security alerts
## in one frame) every message after the first hit ERR_BUSY and was lost.
## The queue must wait for request_completed before sending the next one.
##
## No network: the URL is a closed loopback port, so each request completes
## at once with a connection failure -- which still counts as one attempt.
##
## Run: godot --headless --path . --script res://tests/test_webhook_queue.gd

var _pass := 0
var _fail := 0

func _initialize() -> void:
	await process_frame
	await _run()
	print("webhook_queue: %d passed, %d failed" % [_pass, _fail])
	if _pass == 0:
		print("FAIL: no assertions ran")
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

func _run() -> void:
	var hook = load("res://connectors/webhook/webhook_base.gd").new()
	root.add_child(hook)
	await process_frame
	hook.enabled = true
	hook.webhook_url = "http://127.0.0.1:1/webhook-queue-probe"
	var attempts := [0]
	hook.message_sent.connect(func(_ok: bool, _code: int) -> void: attempts[0] += 1)

	var Msg = hook.get_script().WebhookMessage
	for i in range(3):
		hook.send(Msg.new("burst %d" % i))

	# Poll (bounded) until every message has been attempted.
	var waited := 0.0
	while attempts[0] < 3 and waited < 10.0:
		await create_timer(0.05).timeout
		waited += 0.05
	_check(attempts[0] == 3, "all three burst messages were attempted (%d)" % attempts[0])
	_check((hook.get("_message_queue") as Array).is_empty(), "the queue drains")

	hook.queue_free()
	await process_frame
