#+build linux:default amd64, linux:default arm64
package main

import "core:c"
import sdl "vendor:sdl3"
import ttf "vendor:sdl3/ttf"

Overlay_State :: struct {
	surface:           ^sdl.Surface,
	renderer:          ^sdl.Renderer,
	saved_engine:      ^ttf.TextEngine,
	saved_text:        [dynamic]^ttf.Text,
	saved_icons:       [Icon]^sdl.Texture,
	saved_icon_pixels: c.int,
	saved_fades:       [2]^sdl.Texture,
	saved_fade_h:      [2]i32,
	saved_avatar:      ^sdl.Texture,
	saved_w:           f32,
	saved_h:           f32,
	saved_scale:       f32,
	fade_top:          [dynamic]u8,
	fade_bot:          [dynamic]u8,
	static_pushed:     bool,
	toast_pushed:      bool,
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
		tex := upload_surface(ov.renderer, surface)
		sdl.DestroySurface(surface)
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

	ov.saved_engine = text_engine
	ov.saved_text = rendered_text
	ov.saved_icons = icons
	ov.saved_icon_pixels = icon_pixels
	ov.saved_fades = fade_textures
	ov.saved_fade_h = fade_heights
	ov.saved_avatar = player_channel_avatar
	ov.saved_w = view_width
	ov.saved_h = view_height
	ov.saved_scale = ui_scale

	text_engine = ttf.CreateRendererTextEngine(ov.renderer)
	if text_engine == nil {
		text_engine = ov.saved_engine
		sdl.DestroyRenderer(ov.renderer)
		sdl.DestroySurface(ov.surface)
		return {}, false
	}
	rendered_text = nil
	icons = {}
	icon_pixels = 0
	fade_textures = {}
	fade_heights = {}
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
	for slot in rendered_text {ttf.DestroyText(slot)}
	delete(rendered_text)
	delete(ov.fade_top)
	delete(ov.fade_bot)
	close_icons()
	close_fade()
	if player_channel_avatar != nil {
		sdl.DestroyTexture(player_channel_avatar)
		player_channel_avatar = nil
	}
	if text_engine != nil {ttf.DestroyRendererTextEngine(text_engine)}

	text_engine = ov.saved_engine
	rendered_text = ov.saved_text
	icons = ov.saved_icons
	icon_pixels = ov.saved_icon_pixels
	fade_textures = ov.saved_fades
	fade_heights = ov.saved_fade_h
	player_channel_avatar = ov.saved_avatar
	view_width, view_height, ui_scale = 0, 0, ov.saved_scale

	sdl.DestroyRenderer(ov.renderer)
	sdl.DestroySurface(ov.surface)
	ov^ = {}
}
