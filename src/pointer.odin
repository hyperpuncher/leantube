package main

import clay "../vendor/clay"
import "./model"
import sdl "vendor:sdl3"

pointer_press: Maybe(clay.Vector2)
mouse_scrubbing: bool

clear_pointer_press :: proc() {
	pointer_press = nil
	if mouse_scrubbing {
		mouse_scrubbing = false
		seek_preview = {}
	}
}

point_in_box :: proc(p: clay.Vector2, box: clay.BoundingBox) -> bool {
	return p[0] >= box.x && p[0] < box.x + box.width && p[1] >= box.y && p[1] < box.y + box.height
}

press_over :: proc(id: clay.ElementId) -> bool {
	press, ok := pointer_press.?
	if !ok {return false}
	data := clay.GetElementData(id)
	return data.found && point_in_box(press, data.boundingBox)
}

// A click or touch tap activates a control only when both press and release land
// inside it, so dragging off or onto another control cancels cleanly.
pointer_hit :: proc(id: clay.ElementId) -> bool {
	return clay.PointerOver(id) && (pointer_press == nil || press_over(id))
}

// True when neither the current pointer nor the press origin is inside id.
pointer_outside :: proc(id: clay.ElementId) -> bool {
	return !clay.PointerOver(id) && !press_over(id)
}

// Desktop hover/hold, or touch strictly while a finger is actively pressed inside id
// (clears immediately on drag past slop or release so hover never sticks).
pointer_hovered :: proc(id: clay.ElementId) -> bool {
	if touch_mode {
		if !touch.active || touch.dragging || touch.tap_suppressed || touch.long_pressed {
			return false
		}
		data := clay.GetElementData(id)
		return(
			clay.PointerOver(id) &&
			data.found &&
			point_in_box(touch.start_pos, data.boundingBox) \
		)
	}
	return pointer_hit(id)
}

timeline_point_target :: proc(x: f32) -> (target: f64, ok: bool) {
	if duration_ms <= 0 {return 0, false}
	box := clay.GetElementData(clay.ID("timeline")).boundingBox
	if box.width <= 0 {return 0, false}
	fraction := clamp((x - box.x) / box.width, 0, 1)
	return f64(fraction) * duration_ms, true
}

mouse_scrub_update :: proc(renderer: ^sdl.Renderer, x, y: f32) {
	point: clay.Vector2
	if !sdl.RenderCoordinatesFromWindow(renderer, x, y, &point[0], &point[1]) {return}
	clay.SetPointerState(point, true)
	if !browsing {show_player_controls()}
	if target, ok := timeline_point_target(point[0]); ok {
		seek_preview = {target, true}
	}
	dirty = true
}

// Direct manipulation and popup dismissal start on mouse down; buttons, links,
// cards, chips, and menu items activate on mouse up when release stays inside
// the pressed control.
pointer_down :: proc(renderer: ^sdl.Renderer, x, y: f32) {
	point: clay.Vector2
	if !sdl.RenderCoordinatesFromWindow(renderer, x, y, &point[0], &point[1]) {return}
	clear_pointer_press()
	clay.SetPointerState(point, true)
	dirty = true
	if auth.login_screen {
		pointer_press = point
		return
	}
	if !browsing {show_player_controls()}
	if browsing {
		if card_menu.open {
			if !clay.PointerOver(clay.ID("card-menu")) {dismiss_card_menu(); return}
			pointer_press = point
			card_menu_pointer(false)
			return
		}
		if settings.open &&
		   (settings.picker != .None || clay.PointerOver(clay.ID("settings-menu"))) {
			if settings.picker != .None && !clay.PointerOver(clay.ID("settings-picker")) {
				settings.picker = .None
				dirty = true
				return
			}
			pointer_press = point
			settings_pointer(false)
			return
		}
		if auth.menu_open {
			if !clay.PointerOver(clay.ID("account-menu")) &&
			   !clay.PointerOver(clay.ID("account")) {
				auth.menu_open = false
				return
			}
			pointer_press = point
			controls_pointer(renderer, x, y, true, false)
			return
		}
		if search.editing {
			search_controls_press(renderer, point)
			return
		}
		if channel_sort_open {
			if !clay.PointerOver(clay.ID("channel-sort-menu")) &&
			   !clay.PointerOver(clay.ID("channel-sort")) {
				close_channel_sort()
				return
			}
			pointer_press = point
			_ = channel_pointer(false)
			return
		}
		if POINTER_CARD_HOLD {
			first, last := visible_rows()
			for i in first * view.grid_columns ..< min(last * view.grid_columns, len(catalog.videos)) {
				video := catalog.videos[i]
				if clay.PointerOver(clay.ID("watch-later", u32(i))) ||
				   clay.PointerOver(clay.ID("card-avatar", u32(i))) {break}
				if clay.PointerOver(clay.ID("video", u32(i))) && !model.video_is_channel(video) {
					selected = i
					rail_focus = false
					channel_focus = false
					begin_card_press(true, sdl.GetTicks())
					return
				}
			}
		}
		pointer_press = point
		controls_pointer(renderer, x, y, true, false)
		return
	}
	if player_menu_open() {
		if !clay.PointerOver(clay.ID("player-menu")) {close_player_menu(); return}
		pointer_press = point
		player_menu_pointer(renderer, false)
		return
	}
	if duration_ms > 0 && timeline_pointer_hit() {
		if target, ok := timeline_point_target(point[0]); ok {
			mouse_scrubbing = true
			seek_pending = {}
			seek_preview = {target, true}
			return
		}
	}
	pointer_press = point
}

pointer_up :: proc(renderer: ^sdl.Renderer, x, y: f32, clicks: u8 = 1) {
	if mouse_scrubbing {
		mouse_scrubbing = false
		point: clay.Vector2
		target := seek_preview.target_ms
		if sdl.RenderCoordinatesFromWindow(renderer, x, y, &point[0], &point[1]) {
			clay.SetPointerState(point, false)
			if t, ok := timeline_point_target(point[0]); ok {target = t}
		}
		seek_preview = {}
		_ = seek_to(target)
		if !browsing {show_player_controls()}
		dirty = true
		return
	}
	if card_press.active && card_press.pointer {
		controls_pointer(renderer, x, y, false, false)
		finish_card_press(true, sdl.GetTicks())
		return
	}
	if pointer_press != nil {
		defer pointer_press = nil
		controls_pointer(renderer, x, y, false, true, clicks = clicks)
		return
	}
	controls_pointer(renderer, x, y, false, false)
}

controls_pointer :: proc(
	renderer: ^sdl.Renderer,
	x, y: f32,
	down, activate: bool,
	right_click: bool = false,
	immediate_card: bool = false,
	clicks: u8 = 1,
) {
	point: clay.Vector2
	if !sdl.RenderCoordinatesFromWindow(renderer, x, y, &point[0], &point[1]) {return}
	clay.SetPointerState(point, down)
	dirty = true
	if auth.login_screen {
		if activate {
			if pointer_hit(clay.ID("login-code")) {copy_login_code()}
			if pointer_hit(clay.ID("login-browser")) {open_login_browser()}
			if pointer_hit(clay.ID("login-search")) {
				leave_login(sdl.GetRenderWindow(renderer))
			}
			if pointer_hit(clay.ID("login-retry")) {retry_login()}
		}
		return
	}
	if !browsing {show_player_controls()}
	if browsing {
		if card_press.active &&
		   card_press.pointer &&
		   !clay.PointerOver(clay.ID("video", u32(card_press.index))) {
			card_press.active = false
		}
		if card_menu.open {card_menu_pointer(activate); return}
		if settings.open &&
		   (settings.picker != .None ||
				   clay.PointerOver(clay.ID("settings-menu")) ||
				   press_over(clay.ID("settings-menu"))) {
			settings_pointer(activate)
			return
		}
		if auth.menu_open {
			if pointer_hit(clay.ID("account")) || pointer_hit(clay.ID("account-close")) {
				if activate {auth.menu_open = false; dirty = true}
				return
			}
			for _, i in auth.accounts {
				if pointer_hit(clay.ID("account-row", u32(i))) {
					auth.menu_selected = i
					if activate {activate_account(i)}
					return
				}
			}
			if pointer_hit(clay.ID("add-account")) {
				auth.menu_selected = len(auth.accounts)
				if activate {auth.menu_open = false; start_login(true)}
				return
			}
			if pointer_hit(clay.ID("sign-out")) {
				auth.menu_selected = len(auth.accounts) + int(len(auth.accounts) < MAX_ACCOUNTS)
				if activate {sign_out()}
				return
			}
			if activate &&
			   pointer_outside(clay.ID("account-menu")) &&
			   pointer_outside(clay.ID("account")) {
				auth.menu_open = false
				dirty = true
			}
			return
		}
		if search.editing {
			search_controls_pointer(renderer, point, activate)
			return
		}
		if channel_sort_open {
			_ = channel_pointer(activate)
			return
		}
		rail_buf: [len(Navigation)]Navigation
		for item in config_visible_rail(&rail_buf) {
			if pointer_hit(clay.ID("navigation-item", u32(item))) {
				if activate {
					rail_focus = !touch_mode
					activate_navigation(item, sdl.GetRenderWindow(renderer))
				}
				return
			}
		}
		if channel_pointer(activate) {return}
		first, last := visible_rows()
		for i in first * view.grid_columns ..< min(last * view.grid_columns, len(catalog.videos)) {
			video := catalog.videos[i]
			wl_id := clay.ID("watch-later", u32(i))
			av_id := clay.ID("card-avatar", u32(i))
			card_id := clay.ID("video", u32(i))
			if pointer_hit(wl_id) {
				card_press.active = false
				selected = i
				rail_focus, channel_focus = false, false
				if activate {
					if search.editing {finish_search_input(sdl.GetRenderWindow(renderer))}
					toggle_watch_later(video.id)
				}
				return
			}
			if pointer_hit(av_id) {
				card_press.active = false
				selected = i
				rail_focus, channel_focus = false, false
				if activate {start_browse(model.video_channel_id(video))}
				return
			}
			if pointer_hit(card_id) && !press_over(wl_id) && !press_over(av_id) {
				selected = i
				rail_focus = false
				channel_focus = false
				if right_click {
					if search.editing {finish_search_input(sdl.GetRenderWindow(renderer))}
					if !model.video_is_channel(video) {open_card_menu()}
				} else if activate {
					if search.editing {finish_search_input(sdl.GetRenderWindow(renderer))}
					if !POINTER_CARD_HOLD || immediate_card || model.video_is_channel(video) {
						open_selected()
					} else {
						begin_card_press(true, sdl.GetTicks())
					}
				}
				break
			}
		}
		return
	}
	if player_menu_open() {
		player_menu_pointer(renderer, activate)
		return
	}
	if activate {
		if pointer_hit(clay.ID("player-channel")) {open_player_channel(); return}
		if pointer_hit(clay.ID("player-toggle")) {
			_ = player_pause(!paused)
			return
		}
		if pointer_hit(clay.ID("rate")) {open_player_menu(.Speed); return}
		if pointer_hit(clay.ID("player-audio")) {open_player_menu(.Audio); return}
		if pointer_hit(clay.ID("player-subtitles")) {open_player_menu(.Subtitles); return}
		if pointer_hit(clay.ID("quality")) {open_player_menu(.Quality); return}
		if pointer_hit(clay.ID("player-fullscreen")) {
			_ = player_toggle_fullscreen(sdl.GetRenderWindow(renderer))
			return
		}
		if pointer_press == nil && duration_ms > 0 && timeline_pointer_hit() {
			if target, ok := timeline_point_target(point[0]); ok {
				seek_to(target)
				return
			}
		}
		if !touch_mode &&
		   pointer_outside(clay.ID("controls")) &&
		   pointer_outside(clay.ID("player-header")) {
			_ = player_pause(!paused)
			if clicks >= 2 {_ = player_toggle_fullscreen(sdl.GetRenderWindow(renderer))}
		}
	}
}

// Reserve the slot before the stream reports the channel, so the title
// keeps its height and line breaks when the avatar appears.
