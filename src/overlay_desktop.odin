#+build linux:default amd64, linux:default arm64
package main

import sdl "vendor:sdl3"
import ttf "vendor:sdl3/ttf"

Overlay_State :: struct {
	surface:       ^sdl.Surface,
	renderer:      ^sdl.Renderer,
	saved_assets:  Render_Assets,
	saved_avatar:  ^sdl.Texture,
	saved_scale:   f32,
	fade_top:      [dynamic]u8,
	fade_bot:      [dynamic]u8,
	static_pushed: bool,
	toast_pushed:  bool,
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

	ov.saved_assets = render_assets
	ov.saved_avatar = player_channel_avatar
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
	view_width, view_height, ui_scale = 0, 0, ov.saved_scale

	sdl.DestroyRenderer(ov.renderer)
	sdl.DestroySurface(ov.surface)
	ov^ = {}
}
