package main

import clay "../vendor/clay"
import "core:c"
import "core:math"
import sdl "vendor:sdl3"

View_State :: struct {
	width, height:                                f32,
	safe_left, safe_top, safe_right, safe_bottom: f32,
	scale:                                        f32,
	grid_columns:                                 int,
	settle_frames:                                int,
	mobile:                                       bool,
}

view := View_State {
	scale        = 1,
	grid_columns = 3,
}

mobile_portrait :: proc() -> bool {return view.mobile && view.width < view.height}
mobile_landscape :: proc() -> bool {return view.mobile && view.width >= view.height}
safe_width :: proc() -> f32 {return max(0, view.width - view.safe_left - view.safe_right)}
safe_height :: proc() -> f32 {return max(0, view.height - view.safe_top - view.safe_bottom)}
video_viewport_height :: proc() -> f32 {
	return view.width > 0 ? min(view.height, view.width * 9 / 16) : view.height
}

// Design spacing is in display units. Clay and SDL draw in native pixels.
scaled :: proc(value: f32) -> f32 {return value * view.scale}
spacing :: proc(value: u16) -> u16 {return u16(math.round(f32(value) * view.scale))}
padding :: proc(left, right, top, bottom: u16) -> clay.Padding {
	return {spacing(left), spacing(right), spacing(top), spacing(bottom)}
}
safe_padding :: proc(left, right, top, bottom: u16) -> clay.Padding {
	return {
		u16(view.safe_left) + spacing(left),
		u16(view.safe_right) + spacing(right),
		u16(view.safe_top) + spacing(top),
		u16(view.safe_bottom) + spacing(bottom),
	}
}

refresh_view :: proc(renderer: ^sdl.Renderer) -> bool {
	width, height: c.int
	if !sdl.GetRenderOutputSize(renderer, &width, &height) {return false}
	scale := view.scale // Offscreen tests provide the display scale explicitly.
	inset_l, inset_t, inset_r, inset_b: f32
	compact := false
	when ODIN_PLATFORM_SUBTARGET == .Android {
		short_edge := min(width, height)
		density: f32 = 1
		if window := sdl.GetRenderWindow(renderer); window != nil {
			if d := sdl.GetWindowDisplayScale(window); d > 0 {density = d}
			safe: sdl.Rect
			if sdl.GetWindowSafeArea(window, &safe) && safe.w > 0 && safe.h > 0 {
				inset_l = max(0, f32(safe.x))
				inset_t = max(0, f32(safe.y))
				inset_r = max(0, f32(width) - f32(safe.x + safe.w))
				inset_b = max(0, f32(height) - f32(safe.y + safe.h))
			}
		}
		shortest_dp := density > 0 ? f32(short_edge) / density : 1080
		compact = !sdl.IsTV() && shortest_dp < 600
		// Phones scale from Android display density for readable dp typography and
		// 48dp touch targets; tablets and Android TV keep short_edge / 1080.
		scale = compact ? density * 0.63 : (short_edge > 0 ? f32(short_edge) / 1080 : 1)
	} else {
		if window := sdl.GetRenderWindow(renderer); window != nil {
			scale = sdl.GetWindowDisplayScale(window)
			if scale <= 0 {return false}
		}
	}
	density_changed := view.width == 0 || view.scale != scale
	size_changed := view.width != f32(width) || view.height != f32(height)
	insets_changed :=
		view.safe_left != inset_l ||
		view.safe_top != inset_t ||
		view.safe_right != inset_r ||
		view.safe_bottom != inset_b ||
		view.mobile != compact
	changed := size_changed || density_changed || insets_changed
	view.width, view.height, view.scale = f32(width), f32(height), scale
	view.safe_left, view.safe_top, view.safe_right, view.safe_bottom =
		inset_l, inset_t, inset_r, inset_b
	became_mobile := compact && !view.mobile
	view.mobile = compact
	if became_mobile {config_enforce_mobile_limit()}
	clay.SetLayoutDimensions({view.width, view.height})
	if density_changed {
		if !resize_text() {return false}
		clay.ResetMeasureTextCache()
	} else if size_changed && style_font_size(.Subtitle) != text_sizes[.Subtitle] {
		clear_subtitle_texture()
		if !resize_text_style(.Subtitle) {return false}
	}
	if changed {
		clear_pointer_press()
		if !open_icons(renderer) {return false}
		usable_w := safe_width()
		// Phones use 1 full-width column in portrait; tablets and tall windows use 2+.
		if mobile_portrait() {
			view.grid_columns = 1
		} else if view.width < view.height {
			view.grid_columns = max(
				2,
				int((usable_w - scaled(208) + scaled(32)) / scaled(400 + 32)),
			)
		} else {
			view.grid_columns = max(
				1,
				int((usable_w - scaled(208) + scaled(32)) / scaled(480 + 32)),
			)
		}
		stop_row_scroll()
		library_focus_pending = true
		view.settle_frames = max(view.settle_frames, 2)
	}
	return true
}
