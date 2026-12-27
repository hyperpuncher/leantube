package main

import "core:math"
import "core:math/ease"

Anim_Float :: struct {
	from, to, value: f32,
	started_ms:      u64,
	duration_ms:     u64,
	active:          bool,
	initialized:     bool,
}

instant_animations: bool

anim_snap :: proc(a: ^Anim_Float, value: f32) {
	a.from, a.to, a.value = value, value, value
	a.active = false
	a.initialized = true
}

anim_step :: proc(a: ^Anim_Float, target: f32, duration_ms: u64, now: u64) -> f32 {
	if !a.initialized || (target != a.to && (duration_ms == 0 || instant_animations)) {
		anim_snap(a, target)
		return target
	}
	if target != a.to {
		a.from = a.value
		a.to = target
		a.started_ms = now
		a.duration_ms = duration_ms
		a.active = true
	}
	if !a.active {return a.value}
	elapsed := now >= a.started_ms ? now - a.started_ms : 0
	if elapsed >= a.duration_ms {
		a.value = a.to
		a.active = false
		return a.value
	}
	t := f32(elapsed) / f32(a.duration_ms)
	a.value = math.lerp(a.from, a.to, ease.quartic_out(t))
	return a.value
}
