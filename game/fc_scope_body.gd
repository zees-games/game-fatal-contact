extends RefCounted

## cl_scope_body: draw a lens-mode scope as the gun's own scope (body, ocular and magnified glass) rather than a
## flat circle over a hidden gun. Its own script, not FcScopePrefs: a static var there would sit in gs-weapon's shared prefs.

const CHANNEL := &"fc.scope"

## On everywhere. On, the lens view keeps the gun and arms drawn and grows the gun about the eye until its own ocular is the
## lens, so a scoped player still sees the weapon. Off, the lens view hides the gun and arms and draws a bare circle.
static var body := default_body(OS.has_feature("web"))

## Scope styles already reported as having no ocular, so the warning prints once per weapon, not every frame.
static var _warned: Dictionary = {}


## The scope-body default for a platform: on for both, so the scoped gun is never hidden behind a bare lens.
static func default_body(_web: bool) -> bool:
	return true


## Told by GSSimFcHands (which gives each view model [member body]) when a scoped lens view wants the gun's own scope but its
## style has no `ocular` (a 6x Scope attachment on a gun with no scope of its own): that view is the full-screen scope, as
## a bare lens would hide the gun and arms. Logged once per style at info level: it is the design, not a fault.
static func tell_full_screen(model: Object) -> void:  # hot-script: hook called when a bare lens view starts, not per frame
	var style: Dictionary = model.call(&"scope_style")
	var key := str(style.hash())
	if not _warned.has(key):
		_warned[key] = true
		GSLog.info(CHANNEL, "scoped lens view with no scope body (no ocular in the scope style): full-screen scope instead", {"style": str(style)})


## Registers `cl_scope_body` on [param local] (a GSConsoleLocal).
static func bind_cvars(local: Object) -> void:
	local.call(&"add_var", &"cl_scope_body", "Scope lens view (cl_scope_mode 1): 1 (default) keeps the rifle drawn with the zoom in its own eyepiece, 0 a flat lens over a hidden gun.",
		func() -> Variant: return 1 if body else 0,
		func(v: Variant) -> Variant:
			body = str(v).to_int() != 0
			return GSResult.success(1 if body else 0)
	)
