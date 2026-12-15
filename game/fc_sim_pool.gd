extends RefCounted

## gs-sim's thread pool (GSSimPool, gs-sim v0.2.52+): how many threads a native batch may use and how long an idle helper spins before it sleeps.
## Both are 0 by default: 0 threads = every hardware thread, 0 spin = sleep at once. Cvars `sv_native_pool_threads` and `sv_native_pool_spin_usec`.
## A library without the class or the methods (older gs-sim, no library, the web build) is left as it is; the calls do nothing.

const CLASS := &"GSSimPool"

## The cvars' values; 0 = the library's own default.
static var threads: int = 0
static var spin_usec: int = 0

static var _pool: Object = null


## Whether the loaded library has the pool's knobs.
static func available() -> bool:
	return ClassDB.class_exists(CLASS) and ClassDB.class_has_method(CLASS, &"set_max_threads") \
			and ClassDB.class_has_method(CLASS, &"set_spin_usec")


## Sends [member threads] and [member spin_usec] to the library; false (and nothing sent) without the knobs.
static func apply() -> bool:
	if not available():
		return false
	if _pool == null:
		_pool = ClassDB.instantiate(CLASS)
	_pool.call(&"set_max_threads", maxi(0, threads))
	_pool.call(&"set_spin_usec", maxi(0, spin_usec))
	return true
