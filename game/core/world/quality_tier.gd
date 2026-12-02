## QualityTier - the runtime quality band the prop layer multiplies by.
##
## A static reader (no autoload, no scene dependency) so script-mode probes
## can preload it, the same shape as ScopeBand: DataService loads the
## QualityProfile records and INSTALLS the one this client should run;
## everything else asks for a multiplier by name and gets 1.0 when nothing
## was installed.
##
## DO NOT re-inline tier numbers in a consumer. If a family needs to scale,
## read `QualityTier.mult("<family>")` and author the value in data/quality.
extends RefCounted
class_name QualityTier

const LOW := "low"
const MEDIUM := "medium"
const HIGH := "high"

## The tier currently installed (default: the authored world).
static var _id: String = HIGH
static var _mult: Dictionary = {}
## Why this tier was chosen (shown by the boot log / debug overlay).
static var _reason: String = "default"


static func install(id: String, mults: Dictionary, reason: String = "installed") -> void:
	_id = id if not id.is_empty() else HIGH
	_mult = mults.duplicate()
	_reason = reason


static func id() -> String:
	return _id


static func reason() -> String:
	return _reason


## A family's multiplier. 1.0 (the authored band) when nothing is installed.
static func mult(family: String) -> float:
	return float(_mult.get(family, 1.0))


## Pick the tier from the draw surface the client actually has. Pixel count
## is the honest signal available at boot in every build (desktop window,
## browser canvas, phone); the OS mobile hint wins over size, because a
## 1170x2532 phone reports more pixels than a small desktop window and is
## still the weaker GPU.
static func auto_select(width: int, height: int, is_mobile: bool) -> String:
	var px: int = maxi(width, 0) * maxi(height, 0)
	if is_mobile:
		return LOW if px <= 1_000_000 else MEDIUM
	if px <= 640_000:
		return LOW
	if px <= 2_000_000:
		return MEDIUM
	return HIGH
