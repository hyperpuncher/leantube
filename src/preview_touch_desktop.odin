#+build linux:default amd64, linux:default arm64
package main

import clay "../vendor/clay"
import "./model"
import "core:math"
import sdl "vendor:sdl3"

@(private = "file")
send_finger :: proc(
	renderer: ^sdl.Renderer,
	kind: sdl.EventType,
	px, py: f32,
	finger: sdl.FingerID = 1,
	timestamp_ns: u64 = 0,
) {
	ev: sdl.Event
	ev.tfinger = {
		type      = kind,
		timestamp = timestamp_ns,
		touchID   = 1,
		fingerID  = finger,
		x         = px / view_width,
		y         = py / view_height,
		pressure  = kind == .FINGER_UP || kind == .FINGER_CANCELED ? 0 : 1,
	}
	_ = handle_event(renderer, ev)
}

check_touch_ui :: proc(renderer: ^sdl.Renderer) {
	saved_selected := selected
	saved_browsing, saved_loaded, saved_paused := browsing, loaded, paused
	saved_duration, saved_timeline := duration_ms, timeline
	saved_controls := controls_until
	saved_touch_mode := touch_mode
	defer {
		stop_touch()
		touch_mode = saved_touch_mode
		close_card_menu()
		browsing, loaded, paused = saved_browsing, saved_loaded, saved_paused
		duration_ms, timeline = saved_duration, saved_timeline
		controls_until = saved_controls
		selected = saved_selected
		clay.SetPointerState({-1, -1}, false)
		assert(render(renderer))
	}

	browsing, loaded, paused = true, false, false
	selected = 0
	if scroll := clay.GetScrollContainerData(clay.ID("library-scroll")); scroll.found {
		scroll.scrollPosition^ = {}
	}
	assert(render(renderer))

	card0 := clay.GetElementData(clay.ID("video", 0)).boundingBox
	cx, cy := card0.x + card0.width / 2, card0.y + card0.height / 2

	// 1. Synthesized mouse events from touch (TOUCH_MOUSEID) must be ignored.
	synth: sdl.Event
	synth.button = {
		type   = .MOUSE_BUTTON_DOWN,
		which  = sdl.TOUCH_MOUSEID,
		button = sdl.BUTTON_LEFT,
		x      = cx,
		y      = cy,
	}
	_ = handle_event(renderer, synth)
	assert(browsing && !loaded, "TOUCH_MOUSEID mouse click must be ignored")

	// 2. Vertical touch drag scrolls the grid directly and flick inertia coasts cleanly.
	t0 := u64(1_000_000_000)
	send_finger(renderer, .FINGER_DOWN, cx, cy + scaled(200), 1, t0)
	send_finger(renderer, .FINGER_MOTION, cx, cy + scaled(200) - scaled(30), 1, t0 + 16_000_000)
	send_finger(renderer, .FINGER_MOTION, cx, cy + scaled(200) - scaled(180), 1, t0 + 48_000_000)
	assert(touch.dragging, "vertical touch motion past slop must start dragging")
	scroll_after_drag := clay.GetScrollContainerData(clay.ID("library-scroll")).scrollPosition^[1]
	assert(scroll_after_drag < -scaled(100), "touch drag must scroll the library")
	send_finger(renderer, .FINGER_UP, cx, cy + scaled(200) - scaled(180), 1, t0 + 56_000_000)
	assert(browsing && !loaded, "touch drag release must not open a video")
	assert(touch.inertia_active, "fast flick must start inertia scrolling")
	dirty = false
	assert(next_event_timeout_ms(sdl.GetTicks()) == 0)
	before_coast := clay.GetScrollContainerData(clay.ID("library-scroll")).scrollPosition^[1]
	apply_touch_inertia(touch.inertia_start_ns + 50_000_000)
	after_coast := clay.GetScrollContainerData(clay.ID("library-scroll")).scrollPosition^[1]
	assert(after_coast < before_coast, "inertia must continue scrolling")

	// Tapping while coasting stops inertia without opening a card.
	send_finger(renderer, .FINGER_DOWN, cx, cy)
	send_finger(renderer, .FINGER_UP, cx, cy)
	assert(
		!touch.inertia_active && browsing && !loaded,
		"tap while coasting must only stop scroll",
	)

	// 3. Touch mode hides idle card selection until long-press opens the card menu.
	if scroll := clay.GetScrollContainerData(clay.ID("library-scroll")); scroll.found {
		scroll.scrollPosition^ = {}
	}
	assert(touch_mode)
	assert(render(renderer))
	card0 = clay.GetElementData(clay.ID("video", 0)).boundingBox
	cx, cy = card0.x + card0.width / 2, card0.y + card0.height / 2
	send_finger(renderer, .FINGER_DOWN, cx, cy)
	assert(touch.hold_armed)
	poll_card_press(touch.started_ms + CARD_HOLD_MS)
	assert(card_menu && touch.long_pressed, "touch long-press must open card menu")
	send_finger(renderer, .FINGER_UP, cx, cy)
	assert(card_menu && browsing && !loaded, "releasing after long-press must keep card menu open")
	close_card_menu()
	assert(render(renderer))

	// 4. FINGER_CANCELED aborts cleanly without opening the card.
	send_finger(renderer, .FINGER_DOWN, cx, cy)
	send_finger(renderer, .FINGER_CANCELED, cx, cy)
	assert(browsing && !loaded && !touch.active)

	// 5. Clean tap on a video card opens playback immediately.
	send_finger(renderer, .FINGER_DOWN, cx, cy)
	send_finger(renderer, .FINGER_UP, cx, cy)
	assert(!browsing && loaded, "touch tap on a video card must open playback")

	// 6. Player touch: first tap reveals hidden controls; second tap on empty video toggles pause.
	duration_ms = 100000
	timeline = {
		position_ms    = 10000,
		seek_target_ms = -1,
	}
	paused = false
	controls_until = 0
	assert(!player_controls_visible())
	send_finger(renderer, .FINGER_DOWN, view_width / 2, view_height / 2)
	send_finger(renderer, .FINGER_UP, view_width / 2, view_height / 2)
	assert(player_controls_visible() && !paused, "first tap in player must reveal controls only")
	assert(render(renderer))
	send_finger(renderer, .FINGER_DOWN, view_width / 2, view_height / 2)
	send_finger(renderer, .FINGER_UP, view_width / 2, view_height / 2)
	assert(paused, "tapping empty video area with controls visible must toggle pause")

	// 7. Horizontal touch drag on timeline scrubs preview and commits one seek on release.
	assert(render(renderer))
	hit := clay.GetElementData(clay.ID("timeline")).boundingBox
	ty := hit.y + hit.height / 2
	send_finger(renderer, .FINGER_DOWN, hit.x + hit.width * 0.25, ty)
	assert(
		touch.scrubbing && timeline.seek_target_ms < 0,
		"scrub must preview without seeking yet",
	)
	send_finger(renderer, .FINGER_MOTION, hit.x + hit.width * 0.60, ty)
	assert(math.abs(shown_position() - 60000) < 500, "scrub must track finger position")
	assert(timeline.seek_target_ms < 0, "scrub motion must not spam seeks")
	send_finger(renderer, .FINGER_UP, hit.x + hit.width * 0.60, ty)
	assert(!touch.scrubbing && math.abs(timeline.seek_target_ms - 60000) < 500)
	model.seek_done(&timeline)
}
