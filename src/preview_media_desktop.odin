#+build linux:default amd64, linux:default arm64
package main

import "./model"
import yt "./youtube"
import "core:fmt"
import sdl "vendor:sdl3"

DEV_SMOKE :: #config(DEV_SMOKE, false)

start_text_input :: proc(window: ^sdl.Window) -> bool {return(
		window == nil ||
		sdl.StartTextInput(window) \
	)}
stop_text_input :: proc(window: ^sdl.Window) {if window != nil {_ = sdl.StopTextInput(window)}}
update_text_input :: proc() {}

player_pause :: proc(value: bool) -> bool {
	if active_mpv != nil {
		_ = mpv_set_property_string(active_mpv, "pause", value ? "yes" : "no")
	}
	paused = value
	return true
}
player_rate_supported :: proc() -> bool {return true}
player_rate :: proc(value: f64) -> bool {
	if active_mpv != nil {
		_ = mpv_set_property_string(active_mpv, "speed", fmt.ctprintf("%.2f", value))
	}
	return true
}
player_seek :: proc(ms: f64) -> bool {
	if active_mpv != nil {
		mpv_cmd(active_mpv, "seek", fmt.ctprintf("%.3f", ms / 1000.0), "absolute")
	}
	return true
}

load_video :: proc(
	stream: yt.Stream,
	renderer: ^sdl.Renderer,
	position_ms: f64 = 0,
	start_paused: bool = false,
) {
	when !UI_TEST && !DEV_SMOKE {
		if stream.url != "" {
			resolving = false
			video_id :=
				selected >= 0 && selected < len(catalog.videos) ? catalog.videos[selected].id : ""
			final_ms, finished, err_msg := play_mpv_stream(renderer, stream, position_ms)
			if signed_in && video_id != "" && err_msg == "" && final_ms >= 0 {
				dur_ms := duration_ms > 0 ? duration_ms : stream.duration_ms
				if dur_ms > 0 {
					for &video in catalog.videos {
						if video.id == video_id {
							video.watched_percent =
								finished ? 100 : f32(clamp(final_ms / dur_ms * 100, 0, 100))
							video.resume_ms = finished ? 0 : final_ms
						}
					}
				}
				_ = queue_watch_history(
					video_id,
					position_ms / 1000,
					final_ms / 1000,
					account_revision,
					playback,
					finished,
				)
			}
			stale: sdl.Event
			for sdl.PollEvent(&stale) {}
			stop_playback()
			if err_msg != "" {show_notice(err_msg)}
			return
		}
	}
	start_video()
	if stream.duration_ms > 0 {duration_ms = stream.duration_ms}
	timeline.position_ms = position_ms
	paused = start_paused
}

start_video :: proc() {
	if selected < 0 || selected >= len(catalog.videos) {return}
	when !ODIN_TEST && !UI_TEST && !DEV_SMOKE {
		resolve_selected(model.video_resume_position(catalog.videos[selected]))
		return
	}
	browsing = false
	loaded = true
	paused = true
	duration_ms = catalog.videos[selected].duration_ms
	// The host has no stream. Show a typical label so the layout reserves it.
	stream_width, stream_height = 3840, 2160
	timeline = {
		position_ms    = model.video_resume_position(catalog.videos[selected]),
		seek_target_ms = -1,
	}
	rate = 1
	dirty = true
}

stop_playback :: proc() {
	browsing = true
	resolving = false
	delete(sponsor_segments); sponsor_segments = nil
	return_to_grid = false
	seek_pending = {}
	library_focus_pending = true
	dirty = true
}

@(private = "file")
window_hidden :: proc(window: ^sdl.Window) -> bool {
	return window != nil && sdl.GetWindowFlags(window) & {.HIDDEN, .MINIMIZED, .OCCLUDED} != {}
}

run_dev :: proc(renderer: ^sdl.Renderer) {

	assert(render(renderer), string(sdl.GetError()))
	dirty = false
	started := sdl.GetTicks()
	window := sdl.GetRenderWindow(renderer)
	for running {
		hidden := window_hidden(window)
		wheel: f32
		event: sdl.Event
		wait_ms := next_event_timeout_ms(sdl.GetTicks(), DEV_SMOKE ? 100 : -1, hidden)
		if sdl.WaitEventTimeout(&event, wait_ms) {
			for {
				#partial switch event.type {
				case .KEY_DOWN, .WINDOW_MOUSE_ENTER:
					_ = sdl.HideCursor()
				case .MOUSE_MOTION:
					if event.motion.xrel != 0 || event.motion.yrel != 0 {
						_ = sdl.ShowCursor()
					}
				}
				wheel += handle_event(renderer, event)
				if !sdl.PollEvent(&event) {break}
			}
		}
		if return_to_grid {stop_playback()}
		poll_network(renderer)
		poll_card_press(sdl.GetTicks())
		poll_login_tick()
		apply_pending_seek(sdl.GetTicks())
		expire_player_controls()
		expire_toast(sdl.GetTicks())
		if timeline.seek_target_ms >= 0 {
			timeline.position_ms = timeline.seek_target_ms
			model.seek_done(&timeline)
		}
		hidden = window_hidden(window)
		if !hidden && (dirty || loading_active()) {
			assert(render(renderer, wheel), string(sdl.GetError()))
			dirty = false
		}
		if DEV_SMOKE {
			assert(sdl.GetTicks() - started < 15000, "native search UI startup timed out")
			if !search_loading {
				assert(len(catalog.videos) > 0, "native search returned no videos")
				for texture in textures {
					if texture !=
					   nil {fmt.println("native search, cover upload, and Wayland UI passed"); return}
				}
			}
		}
	}
}
