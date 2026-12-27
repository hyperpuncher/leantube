#+build linux:default amd64, linux:default arm64
package main

import clay "../vendor/clay"
import "core:fmt"
import "core:math"
import "core:mem"
import sdl "vendor:sdl3"
import ttf "vendor:sdl3/ttf"

Overlay_State :: struct {
	surface:        ^sdl.Surface,
	renderer:       ^sdl.Renderer,
	saved_assets:   Render_Assets,
	saved_avatar:   ^sdl.Texture,
	saved_w:        f32,
	saved_h:        f32,
	saved_scale:    f32,
	fade_top:       [dynamic]u8,
	fade_bot:       [dynamic]u8,
	static_pushed:  bool,
	toast_pushed:   bool,
	menu_pushed:    bool,
	sub_pushed:     bool,
	tooltip_pushed: bool,
	sub_key:        u64,
	sub_rect:       sdl.Rect,
}

@(private = "file")
mask_circle_surface :: proc(src: ^sdl.Surface) -> ^sdl.Surface {
	surf := sdl.ConvertSurface(src, .RGBA32)
	if surf == nil {return nil}
	if sdl.MUSTLOCK(surf) && !sdl.LockSurface(surf) {
		sdl.DestroySurface(surf)
		return nil
	}
	defer if sdl.MUSTLOCK(surf) {sdl.UnlockSurface(surf)}
	cx := f32(surf.w) * 0.5
	cy := f32(surf.h) * 0.5
	r := min(cx, cy) - 0.5
	pixels := ([^]u8)(surf.pixels)
	pitch := int(surf.pitch)
	for py in 0 ..< surf.h {
		dy := f32(py) + 0.5 - cy
		row := pixels[int(py) * pitch:]
		for px in 0 ..< surf.w {
			dx := f32(px) + 0.5 - cx
			d := math.sqrt(dx * dx + dy * dy) - r
			cov := clamp(0.5 - d, 0, 1)
			off := int(px) * 4 + 3
			row[off] = u8(math.round(f32(row[off]) * cov))
		}
	}
	return surf
}

overlay_sync_avatar :: proc(ov: ^Overlay_State) -> bool {
	if ov.renderer == nil || player_channel_avatar != nil {return false}
	sources := [2]string {
		player_channel_id,
		selected >= 0 && selected < len(catalog.videos) ? catalog.videos[selected].avatar_url : "",
	}
	for source in sources {
		if source == "" || !cached_image_exists(image_loader.cache, source) {continue}
		surface := read_cached_image(image_loader.cache, source, 2 * PLAYER_AVATAR_SIZE)
		if surface == nil {continue}
		masked := mask_circle_surface(surface)
		sdl.DestroySurface(surface)
		if masked == nil {continue}
		tex := upload_surface(ov.renderer, masked)
		sdl.DestroySurface(masked)
		if tex != nil {
			player_channel_avatar = tex
			return true
		}
	}
	return false
}

overlay_begin :: proc(w, h: i32, scale: f32) -> (ov: Overlay_State, ok: bool) {
	ov.surface = sdl.CreateSurface(w, h, .BGRA32)
	if ov.surface == nil {return {}, false}
	ov.renderer = sdl.CreateSoftwareRenderer(ov.surface)
	if ov.renderer == nil {
		sdl.DestroySurface(ov.surface)
		return {}, false
	}
	_ = sdl.SetRenderDrawBlendMode(ov.renderer, sdl.BLENDMODE_BLEND)

	ov.saved_assets = render_assets
	ov.saved_avatar = player_channel_avatar
	ov.saved_w = view_width
	ov.saved_h = view_height
	ov.saved_scale = ui_scale

	engine := ttf.CreateRendererTextEngine(ov.renderer)
	if engine == nil {
		sdl.DestroyRenderer(ov.renderer)
		sdl.DestroySurface(ov.surface)
		return {}, false
	}
	render_assets = {
		text_engine = engine,
	}
	player_channel_avatar = nil
	overlay_external_fades = true
	overlay_surface = ov.surface
	view_width, view_height, ui_scale = 0, 0, scale
	_ = overlay_sync_avatar(&ov)
	return ov, true
}

overlay_end :: proc(ov: ^Overlay_State) {
	if ov.renderer == nil {return}
	overlay_external_fades = false
	overlay_surface = nil
	clear_text_cache()
	delete(ov.fade_top)
	delete(ov.fade_bot)
	close_icons()
	close_fade()
	if player_channel_avatar != nil {
		sdl.DestroyTexture(player_channel_avatar)
		player_channel_avatar = nil
	}
	if render_assets.text_engine != nil {
		ttf.DestroyRendererTextEngine(render_assets.text_engine)
	}

	render_assets = ov.saved_assets
	player_channel_avatar = ov.saved_avatar
	if ov.saved_w > 0 &&
	   ov.saved_h > 0 &&
	   ov.saved_scale == ui_scale &&
	   i32(ov.saved_h) == ov.surface.h {
		view_width, view_height, ui_scale = ov.saved_w, ov.saved_h, ov.saved_scale
	} else {
		view_width, view_height, ui_scale = 0, 0, ov.saved_scale
	}

	sdl.DestroyRenderer(ov.renderer)
	sdl.DestroySurface(ov.surface)
	ov^ = {}
}

@(private)
push_overlay_fade :: proc(
	mpv: ^MPV_Handle,
	ov: ^Overlay_State,
	buf: ^[dynamic]u8,
	id: cstring,
	y, h: i32,
	flip: bool,
	osd_w, osd_h: i64,
) {
	if h < 2 {
		mpv_cmd(mpv, "overlay-remove", id)
		return
	}
	// 64 samples of cubic smoothstep stretched via GPU linear filtering (256 bytes).
	// Keeps mpv's OSD atlas height <= 512px instead of jumping to 1024px.
	FADE_SAMPLES :: 64
	if len(buf) != FADE_SAMPLES * 4 {
		resize(buf, FADE_SAMPLES * 4)
		for row in 0 ..< FADE_SAMPLES {
			src_y := flip ? FADE_SAMPLES - 1 - row : row
			t := f32(src_y) / f32(FADE_SAMPLES - 1)
			alpha := u8(clamp(t * t * (3 - 2 * t) * f32(PLAYER_FADE_ALPHA), 0, 255))
			base := row * 4
			buf[base + 0] = 0
			buf[base + 1] = 0
			buf[base + 2] = 0
			buf[base + 3] = alpha
		}
	}
	sh := i64(ov.surface.h)
	dy := i64(y) * osd_h / sh
	dh := max(i64(1), i64(h) * osd_h / sh)
	mpv_cmd(
		mpv,
		"overlay-add",
		id,
		"0",
		fmt.ctprintf("%d", dy),
		fmt.ctprintf("&0x%x", uintptr(raw_data(buf^))),
		"0",
		"bgra",
		"1",
		"64",
		"4",
		fmt.ctprintf("%d", osd_w),
		fmt.ctprintf("%d", dh),
	)
}

@(private)
push_overlay_rect :: proc(
	mpv: ^MPV_Handle,
	ov: ^Overlay_State,
	id: cstring,
	x, y, w, h: i32,
	osd_w, osd_h: i64,
) {
	rx := clamp(x, 0, ov.surface.w)
	ry := clamp(y, 0, ov.surface.h)
	rw := clamp(w, 0, ov.surface.w - rx)
	rh := clamp(h, 0, ov.surface.h - ry)
	if rw <= 0 || rh <= 0 {
		mpv_cmd(mpv, "overlay-remove", id)
		return
	}
	sw, sh := i64(ov.surface.w), i64(ov.surface.h)
	dx := i64(rx) * osd_w / sw
	dy := i64(ry) * osd_h / sh
	dw := max(i64(1), i64(rw) * osd_w / sw)
	dh := max(i64(1), i64(rh) * osd_h / sh)
	off := int(ry) * int(ov.surface.pitch) + int(rx) * 4
	ptr := rawptr(uintptr(ov.surface.pixels) + uintptr(off))
	// mpv blends BGRA overlays as premultiplied alpha (GL_ONE, GL_ONE_MINUS_SRC_ALPHA),
	// while SDL's software renderer outputs straight alpha.
	_ = sdl.PremultiplyAlpha(
		rw,
		rh,
		.BGRA32,
		ptr,
		ov.surface.pitch,
		.BGRA32,
		ptr,
		ov.surface.pitch,
		false,
	)
	mpv_cmd(
		mpv,
		"overlay-add",
		id,
		fmt.ctprintf("%d", dx),
		fmt.ctprintf("%d", dy),
		fmt.ctprintf("&0x%x", uintptr(ov.surface.pixels)),
		fmt.ctprintf("%d", off),
		"bgra",
		fmt.ctprintf("%d", rw),
		fmt.ctprintf("%d", rh),
		fmt.ctprintf("%d", ov.surface.pitch),
		fmt.ctprintf("%d", dw),
		fmt.ctprintf("%d", dh),
	)
}

@(private)
push_leantube_osd :: proc(
	mpv: ^MPV_Handle,
	ov: ^Overlay_State,
	visible: bool,
	static_dirty: bool,
) {
	osd_w, osd_h: i64
	_ = mpv_get_property(mpv, "osd-width", .INT64, &osd_w)
	_ = mpv_get_property(mpv, "osd-height", .INT64, &osd_h)
	if osd_w <= 0 || osd_h <= 0 {osd_w, osd_h = i64(ov.surface.w), i64(ov.surface.h)}

	sync_subtitle_overlay :: proc(mpv: ^MPV_Handle, ov: ^Overlay_State, osd_w, osd_h: i64) {
		if subtitle_bounds.w > 0 && subtitle_bounds.h > 0 {
			if !ov.sub_pushed ||
			   ov.sub_key != render_assets.sub_key ||
			   ov.sub_rect != subtitle_bounds {
				push_overlay_rect(
					mpv,
					ov,
					"7",
					subtitle_bounds.x,
					subtitle_bounds.y,
					subtitle_bounds.w,
					subtitle_bounds.h,
					osd_w,
					osd_h,
				)
				ov.sub_pushed = true
				ov.sub_key = render_assets.sub_key
				ov.sub_rect = subtitle_bounds
			}
		} else if ov.sub_pushed {
			mpv_cmd(mpv, "overlay-remove", "7")
			ov.sub_pushed = false
			ov.sub_key = 0
			ov.sub_rect = {}
		}
	}

	if !visible {
		if ov.static_pushed || ov.toast_pushed || ov.menu_pushed || ov.tooltip_pushed {
			for id in ([?]cstring{"8", "6", "5", "4", "3", "2", "1"}) {
				mpv_cmd(mpv, "overlay-remove", id)
			}
			ov.static_pushed = false
			ov.toast_pushed = false
			ov.menu_pushed = false
			ov.tooltip_pushed = false
		}
		subtitle_bounds = {}
		if player_subtitle_index >= 0 {
			saved_dismissed := player_controls_dismissed
			player_controls_dismissed = true
			if !render(ov.renderer) {subtitle_bounds = {}}
			player_controls_dismissed = saved_dismissed
		}
		sync_subtitle_overlay(mpv, ov, osd_w, osd_h)
		return
	}
	// Prevent player_controls_visible() from expiring mid-render and flashing blank.
	saved_until := controls_until
	saved_dismissed := player_controls_dismissed
	player_controls_dismissed = false
	if min_until := sdl.GetTicks() + 1000; controls_until < min_until {
		controls_until = min_until
	}
	fast_bottom :=
		ov.static_pushed &&
		!static_dirty &&
		!player_menu_open() &&
		!ov.menu_pushed &&
		!ov.toast_pushed &&
		notice == "" &&
		player_subtitle_index < 0 &&
		!ov.sub_pushed
	ok: bool
	if fast_bottom {
		// Only clear and rasterize the bottom controls + tooltip band (~10% of a 4K surface)
		// so seek and hover animations stay within a 16ms CPU budget on ARM.
		band_h := clamp(i32(math.ceil(scaled(320))), 0, ov.surface.h)
		band_y := ov.surface.h - band_h
		band_rect := sdl.Rect{0, band_y, ov.surface.w, band_h}
		if sdl.MUSTLOCK(ov.surface) {_ = sdl.LockSurface(ov.surface)}
		row_off := int(band_y) * int(ov.surface.pitch)
		mem.zero(
			rawptr(uintptr(ov.surface.pixels) + uintptr(row_off)),
			int(band_h) * int(ov.surface.pitch),
		)
		if sdl.MUSTLOCK(ov.surface) {sdl.UnlockSurface(ov.surface)}
		_ = sdl.SetRenderClipRect(ov.renderer, &band_rect)
		ok = render(ov.renderer, clear_background = false)
		_ = sdl.SetRenderClipRect(ov.renderer, nil)
	} else {
		ok = render(ov.renderer)
	}
	controls_until = saved_until
	player_controls_dismissed = saved_dismissed
	if !ok {return}

	hdr := clay.GetElementData(clay.ID("player-header"))
	ctrl := clay.GetElementData(clay.ID("controls"))
	toast := clay.GetElementData(clay.ID("toast"))
	qmenu := clay.GetElementData(clay.ID("player-menu"))
	tip := clay.GetElementData(clay.ID("timeline-tooltip"))

	// Upload GPU-stretched 1px fades + static header only when opened or changed.
	if !ov.static_pushed || static_dirty {
		if hdr.found && hdr.boundingBox.height > 0 {
			top_fade_h := clamp(
				i32(math.ceil(hdr.boundingBox.y + hdr.boundingBox.height + scaled(32))),
				0,
				ov.surface.h,
			)
			push_overlay_fade(mpv, ov, &ov.fade_top, "1", 0, top_fade_h, true, osd_w, osd_h)
			// Trim empty Clay padding(48,48,32,32) to keep atlas height <= 512px at 4K.
			hpx := i32(math.floor(scaled(44)))
			hpy := i32(math.floor(scaled(28)))
			push_overlay_rect(
				mpv,
				ov,
				"3",
				i32(math.floor(hdr.boundingBox.x)) + hpx,
				i32(math.floor(hdr.boundingBox.y)) + hpy,
				i32(math.ceil(hdr.boundingBox.width)) - 2 * hpx,
				i32(math.ceil(hdr.boundingBox.height)) - 2 * hpy,
				osd_w,
				osd_h,
			)
		} else {
			mpv_cmd(mpv, "overlay-remove", "1")
			mpv_cmd(mpv, "overlay-remove", "3")
		}
		if ctrl.found && ctrl.boundingBox.height > 0 {
			bot_y := clamp(i32(math.floor(ctrl.boundingBox.y - scaled(80))), 0, ov.surface.h)
			push_overlay_fade(
				mpv,
				ov,
				&ov.fade_bot,
				"2",
				bot_y,
				ov.surface.h - bot_y,
				false,
				osd_w,
				osd_h,
			)
		} else {
			mpv_cmd(mpv, "overlay-remove", "2")
		}
		ov.static_pushed = true
	}

	// Only the compact controls bar updates on 1s ticks (~1.6 MB at native 4K).
	// Trim empty Clay padding(48,48,24,32) so header + controls stay <= 512px tall.
	if ctrl.found && ctrl.boundingBox.height > 0 {
		cpx := i32(math.floor(scaled(44)))
		cpt := i32(math.floor(scaled(20)))
		cpb := i32(math.floor(scaled(28)))
		push_overlay_rect(
			mpv,
			ov,
			"4",
			i32(math.floor(ctrl.boundingBox.x)) + cpx,
			i32(math.floor(ctrl.boundingBox.y)) + cpt,
			i32(math.ceil(ctrl.boundingBox.width)) - 2 * cpx,
			i32(math.ceil(ctrl.boundingBox.height)) - cpt - cpb,
			osd_w,
			osd_h,
		)
	} else {
		mpv_cmd(mpv, "overlay-remove", "4")
	}

	push_padded_overlay :: proc(
		mpv: ^MPV_Handle,
		ov: ^Overlay_State,
		id: cstring,
		elem: clay.ElementData,
		pushed: ^bool,
		pad_dp: f32,
		max_bottom: i32,
		osd_w, osd_h: i64,
	) {
		if elem.found && elem.boundingBox.height > 0 {
			pad := i32(math.ceil(scaled(pad_dp)))
			rx := i32(math.floor(elem.boundingBox.x)) - pad
			ry := i32(math.floor(elem.boundingBox.y)) - pad
			rw := i32(math.ceil(elem.boundingBox.width)) + 2 * pad
			rh := i32(math.ceil(elem.boundingBox.height)) + 2 * pad
			if max_bottom > 0 && ry + rh > max_bottom {
				rh = max(0, max_bottom - ry)
			}
			push_overlay_rect(mpv, ov, id, rx, ry, rw, rh, osd_w, osd_h)
			pushed^ = true
		} else if pushed^ {
			mpv_cmd(mpv, "overlay-remove", id)
			pushed^ = false
		}
	}

	ctrl_top :=
		ctrl.found && ctrl.boundingBox.height > 0 ? i32(math.floor(ctrl.boundingBox.y)) + i32(math.floor(scaled(20))) : 0
	push_padded_overlay(mpv, ov, "5", toast, &ov.toast_pushed, 24, 0, osd_w, osd_h)
	push_padded_overlay(mpv, ov, "6", qmenu, &ov.menu_pushed, 24, ctrl_top, osd_w, osd_h)
	push_padded_overlay(mpv, ov, "8", tip, &ov.tooltip_pushed, 12, ctrl_top, osd_w, osd_h)

	sync_subtitle_overlay(mpv, ov, osd_w, osd_h)
}
