package main

import clay "../vendor/clay"
import "core:math"
import sdl "vendor:sdl3"

AUTOSCROLL_DEADZONE :: 12
AUTOSCROLL_MAX_SPEED :: 9000
ROW_SCROLL_MS :: u64(160)

row_scroll_anim: Anim_Float
library_scroll_animate: bool

autoscroll: struct {
	active:         bool,
	anchor, cursor: clay.Vector2,
	last_ms:        u64,
}

library_interactive :: proc() -> bool {
	return(
		browsing &&
		!card_menu.open &&
		!settings.open &&
		!auth.menu_open &&
		!channel_sort_open &&
		!auth.login_screen &&
		!search.editing \
	)
}

rounded_scroll_offset :: proc() -> clay.Vector2 {
	offset := clay.GetScrollOffset()
	return {math.round(offset.x), math.round(offset.y)}
}

scroll_bounds :: proc(id: clay.ElementId) -> (pos: ^f32, limit: f32, ok: bool) {
	if id.id == 0 {return}
	scroll := clay.GetScrollContainerData(id)
	if !scroll.found || scroll.scrollPosition == nil {return}
	limit = max(f32(0), scroll.contentDimensions.height - scroll.scrollContainerDimensions.height)
	if limit <= 0 {return}
	return &scroll.scrollPosition^[1], limit, true
}

begin_autoscroll :: proc(renderer: ^sdl.Renderer, x, y: f32) {
	if !library_interactive() {return}
	if _, _, ok := scroll_bounds(clay.ID("library-scroll")); !ok {return}
	point: clay.Vector2
	if !sdl.RenderCoordinatesFromWindow(renderer, x, y, &point[0], &point[1]) {return}
	clay.SetPointerState({-1, -1}, false)
	autoscroll = {
		active  = true,
		anchor  = point,
		cursor  = point,
		last_ms = sdl.GetTicks(),
	}
	dirty = true
}

autoscroll_moving :: proc() -> bool {
	return(
		autoscroll.active &&
		abs(autoscroll.cursor[1] - autoscroll.anchor[1]) > scaled(AUTOSCROLL_DEADZONE) \
	)
}

stop_row_scroll :: proc() {
	row_scroll_anim = {}
	library_scroll_animate = false
}

apply_row_scroll :: proc(now: u64) {
	if !row_scroll_anim.active {return}
	pos, limit, ok := scroll_bounds(clay.ID("library-scroll"))
	if !ok {stop_row_scroll(); return}
	target := clamp(row_scroll_anim.to, -limit, 0)
	pos^ = clamp(anim_step(&row_scroll_anim, target, ROW_SCROLL_MS, now), -limit, 0)
}

scroll_animating :: proc() -> bool {return(
		autoscroll_moving() ||
		row_scroll_anim.active ||
		touch.inertia_active ||
		view.settle_frames > 0 ||
		timeline_animating() ||
		settings_animating() \
	)}

update_autoscroll_cursor :: proc(renderer: ^sdl.Renderer, x, y: f32) {
	if !autoscroll.active {return}
	point: clay.Vector2
	if !sdl.RenderCoordinatesFromWindow(renderer, x, y, &point[0], &point[1]) {return}
	was_moving := autoscroll_moving()
	autoscroll.cursor = point
	if autoscroll_moving() {
		if !was_moving {autoscroll.last_ms = sdl.GetTicks()}
		dirty = true
	}
}

stop_autoscroll :: proc() {
	if !autoscroll.active {return}
	autoscroll.active = false
	dirty = true
}

apply_autoscroll :: proc(now: u64) {
	if !autoscroll.active {return}
	if !library_interactive() {autoscroll.active = false; return}
	pos, limit, ok := scroll_bounds(clay.ID("library-scroll"))
	if !ok {autoscroll.active = false; return}
	dt := f32(min(now - autoscroll.last_ms, 50)) / 1000
	autoscroll.last_ms = now
	if dt <= 0 {return}
	dy := autoscroll.cursor[1] - autoscroll.anchor[1]
	deadzone := scaled(AUTOSCROLL_DEADZONE)
	if abs(dy) <= deadzone {return}
	excess := (abs(dy) - deadzone) / max(view.scale, 0.25)
	speed := min(scaled(excess * 8.0 + excess * excess * 0.04), scaled(AUTOSCROLL_MAX_SPEED))
	delta := (dy > 0 ? -speed : speed) * dt
	pos^ = clamp(pos^ + delta, -limit, 0)
}

render_autoscroll_indicator :: proc(renderer: ^sdl.Renderer) -> bool {
	if !autoscroll.active || !browsing {return true}
	size := scaled(36)
	outer := sdl.FRect {
		math.round(autoscroll.anchor[0] - size / 2),
		math.round(autoscroll.anchor[1] - size / 2),
		size,
		size,
	}
	bg := clay.Color{24, 24, 24, 215}
	if !rounded_shape(renderer, outer, clay.CornerRadiusAll(size / 2), bg) {return false}
	glyph := render_assets.icons[.Move_Vertical]
	if glyph == nil {return true}
	icon_size := scaled(22)
	dst := sdl.FRect {
		math.round(autoscroll.anchor[0] - icon_size / 2),
		math.round(autoscroll.anchor[1] - icon_size / 2),
		icon_size,
		icon_size,
	}
	return sdl.RenderTexture(renderer, glyph, nil, &dst)
}

// Rows are virtualized, so reveal from row geometry instead of element bounds.
reveal_selected_video :: proc(animate := false) -> bool {
	scroll := clay.GetScrollContainerData(clay.ID("library-scroll"))
	if !scroll.found || scroll.scrollPosition == nil {return false}
	row := selected / view.grid_columns
	if row >= len(row_heights) {return false}
	metrics := grid_metrics()
	top := row_offsets[row]
	bottom := top + row_heights[row]
	current := scroll.scrollPosition^[1]
	height := scroll.scrollContainerDimensions.height
	content := scroll.contentDimensions.height
	// Keep vertical breathing room without exposing a sliver of an adjacent row.
	slack := max(f32(0), (height - row_heights[row]) / 2)
	top_inset := min(row == 0 ? metrics.leading : metrics.gap, slack)
	bottom_inset := min(metrics.trailing, slack)
	position := current
	if top - top_inset < -current {
		position = -(top - top_inset)
	} else if bottom + bottom_inset > -current + height {
		position = -(bottom + bottom_inset - height)
	}
	position = content > height ? clamp(position, height - content, 0) : 0
	if math.abs(position - current) < 0.5 {
		stop_row_scroll()
		return false
	}
	if !animate || instant_animations {
		stop_row_scroll()
		scroll.scrollPosition^[1] = position
		return true
	}
	if !row_scroll_anim.active {anim_snap(&row_scroll_anim, current)}
	scroll.scrollPosition^[1] = anim_step(
		&row_scroll_anim,
		position,
		ROW_SCROLL_MS,
		sdl.GetTicks(),
	)
	return true
}

consume_library_focus :: proc() -> bool {
	animate := library_scroll_animate
	library_focus_pending = false
	library_scroll_animate = false
	return reveal_selected_video(animate)
}

reveal_scroll_item :: proc(
	scroll_id, item_id: clay.ElementId,
	center := false,
	pad_top: f32 = 0,
	pad_bot: f32 = 0,
) -> bool {
	scroll := clay.GetScrollContainerData(scroll_id)
	viewport := clay.GetElementData(scroll_id)
	item := clay.GetElementData(item_id)
	if !scroll.found || !viewport.found || !item.found {return false}
	max_scroll := max(0, scroll.contentDimensions.height - scroll.scrollContainerDimensions.height)
	if center {
		item_center := item.boundingBox.y + item.boundingBox.height / 2
		view_center := viewport.boundingBox.y + viewport.boundingBox.height / 2
		next := clamp(scroll.scrollPosition^[1] + (view_center - item_center), -max_scroll, 0)
		if next == scroll.scrollPosition^[1] {return false}
		scroll.scrollPosition^[1] = next
		return true
	}
	offset: f32
	if top_limit := viewport.boundingBox.y + pad_top; item.boundingBox.y < top_limit {
		offset = top_limit - item.boundingBox.y
	} else if bottom := item.boundingBox.y + item.boundingBox.height;
	   bottom > viewport.boundingBox.y + viewport.boundingBox.height - pad_bot {
		offset = viewport.boundingBox.y + viewport.boundingBox.height - pad_bot - bottom
	}
	next := clamp(scroll.scrollPosition^[1] + offset, -max_scroll, 0)
	if next == scroll.scrollPosition^[1] {return false}
	scroll.scrollPosition^[1] = next
	return true
}
