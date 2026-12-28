#+build linux:default amd64, linux:default arm64
package main

import "./model"
import "core:flags"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:terminal"
import sdl "vendor:sdl3"

APP_ID :: #config(APP_ID, "org.hyperpuncher.leantube")
APP_VERSION :: #config(APP_VERSION, "dev")

Desktop_Options :: struct {
	version: bool `usage:"Print version and exit."`,
	url:     string `args:"pos=0" usage:"YouTube URL or video ID to open."`,
}

desktop_interrupted: i32
desktop_stop_signal :: proc "contextless" (_: rawptr) -> bool {
	sync.atomic_store(&desktop_interrupted, 1)
	return true
}
desktop_running :: proc() -> bool {return running && sync.atomic_load(&desktop_interrupted) == 0}

main :: proc() {
	opts: Desktop_Options
	when !UI_TEST && !UI_SHOWCASE {
		flags.parse_or_exit(&opts, os.args, .Unix, allocator = context.temp_allocator)
		if opts.version {
			fmt.println(APP_VERSION)
			return
		}
	} else {
		_ :: flags
		_ :: fmt
		_ = opts
	}
	context.logger = init_logging()
	defer close_logging()
	if os.exists("app/fonts/Geist.ttf") {
		app_directory = "app"
	} else if home := os.get_env("HOME", context.allocator); home != "" {
		app_directory = strings.concatenate({home, "/.local/share/leantube"})
		delete(home)
	} else {
		app_directory = "app"
	}
	when UI_TEST || UI_SHOWCASE {
		auth.directory = "build/ui-test"
	} else {
		if base, err := os.user_config_dir(context.temp_allocator); err == nil && base != "" {
			auth.directory = strings.concatenate({strings.trim_right(base, "/"), "/leantube"})
		}
		if auth.directory == "" {auth.directory = app_directory}
		if base, err := os.user_cache_dir(context.temp_allocator); err == nil && base != "" {
			cache_directory = strings.concatenate(
				{strings.trim_right(base, "/"), "/leantube/images"},
			)
		}
		if base, err := os.user_state_dir(context.temp_allocator); err == nil && base != "" {
			search.state_directory = strings.concatenate(
				{strings.trim_right(base, "/"), "/leantube"},
			)
		}
	}
	window: ^sdl.Window
	surface: ^sdl.Surface
	renderer: ^sdl.Renderer
	defer {
		if renderer != nil {sdl.DestroyRenderer(renderer)}
		if surface != nil {sdl.DestroySurface(surface)}
		if window != nil {sdl.DestroyWindow(window)}
		sdl.Quit()
	}
	when !UI_TEST && !UI_SHOWCASE {
		_ = terminal.set_termination_handler(desktop_stop_signal, nil)
		defer terminal.set_termination_handler(nil, nil)
	} else {
		_ :: terminal
	}
	when !UI_TEST {
		driver: cstring = UI_SHOWCASE ? "offscreen" : "wayland"
		assert(sdl.SetHintWithPriority(sdl.HINT_VIDEO_DRIVER, driver, .OVERRIDE))
		assert(sdl.SetHint(sdl.HINT_RENDER_DRIVER, "opengles2"))
		_ = sdl.SetAppMetadata("LeanTube", APP_VERSION, APP_ID)
		assert(sdl.Init({.VIDEO}), string(sdl.GetError()))
		assert(string(sdl.GetCurrentVideoDriver()) == string(driver))
		is_tv := os.exists(AMLOGIC_VPU_CARD)
		desktop_is_tv = is_tv
		desktop_fullscreen_available = !UI_SHOWCASE && !is_tv
		allow_opus_audio = true
		playback_limits = {
			{codec = "vp9", width = 3840, height = 2160, fps = 60},
			{codec = "hevc", width = 3840, height = 2160, fps = 60},
			{codec = "h264", width = 3840, height = 2160, fps = 60},
			{
				codec = "av1",
				width = is_tv ? 0 : 3840,
				height = is_tv ? 0 : 2160,
				fps = is_tv ? 0 : 60,
			},
		}
		win_flags: sdl.WindowFlags =
			UI_SHOWCASE ? {} : is_tv ? {.FULLSCREEN, .HIGH_PIXEL_DENSITY} : {.RESIZABLE, .HIGH_PIXEL_DENSITY}
		win_w: i32 = UI_SHOWCASE || is_tv ? 1920 : 1280
		win_h: i32 = UI_SHOWCASE || is_tv ? 1080 : 720
		assert(
			sdl.CreateWindowAndRenderer("LeanTube", win_w, win_h, win_flags, &window, &renderer),
			string(sdl.GetError()),
		)
		desktop_window = window
		when !UI_SHOWCASE {
			_ = sdl.SetRenderVSync(renderer, 1)
			if is_tv {_ = sdl.HideCursor()}
		}
	} else {
		width, height: i32 = 1920, 1080
		if os.args[1] == "720p" {width, height = 1280, 720}
		if os.args[1] == "1440p" {width, height = 2560, 1440}
		if os.args[1] == "4k" {width, height, view.scale = 3840, 2160, 2}
		surface = sdl.CreateSurface(width, height, .RGBA32)
		assert(surface != nil)
		renderer = sdl.CreateSoftwareRenderer(surface)
		assert(renderer != nil)
	}
	assert(sdl.SetRenderDrawBlendMode(renderer, sdl.BLENDMODE_BLEND))
	when UI_TEST {check_rounded_edges(renderer, surface)}
	assert(open_text(renderer), string(sdl.GetError()))
	defer close_text()
	defer close_fade()
	defer close_icons()
	defer clear_catalog()
	defer {
		close_login_screen()
		stop_network(); close_search(); clear_recent_searches(); delete(sponsor_segments)
		clear_browse_history()
		delete(browse_id); delete(browse_params); delete(browse_filter)
	}
	when UI_TEST {seed_ui_test_catalog(renderer)}
	memory := open_clay()
	defer delete(memory)
	when UI_SHOWCASE {
		run_showcase(renderer)
	} else when UI_TEST {
		instant_animations = true
		check_layout(renderer, surface)
		instant_animations = false
	} else {
		_ = load_config()
		_ = load_recent_searches()
		if start_network() {
			if opts.url == "" || !open_youtube_link(opts.url, window) {
				start_default_section(window)
			}
		} else {
			show_notice("Network unavailable")
		}
		run_desktop(renderer)
		if window != nil {_ = sdl.HideWindow(window)}
	}
}

window_hidden :: proc(window: ^sdl.Window) -> bool {
	return window != nil && sdl.GetWindowFlags(window) & {.HIDDEN, .MINIMIZED, .OCCLUDED} != {}
}

toggle_window_fullscreen :: proc(window: ^sdl.Window, ev: sdl.KeyboardEvent) -> bool {
	if window == nil || ev.repeat {return false}
	if ev.mod & (sdl.KMOD_CTRL | sdl.KMOD_ALT | sdl.KMOD_GUI) != {} {return false}
	code := input_key(ev.raw, ev.key)
	if code != sdl.K_F11 && (code != sdl.K_F || search.editing) {return false}
	return player_toggle_fullscreen(window)
}

run_desktop :: proc(renderer: ^sdl.Renderer) {
	assert(render(renderer), string(sdl.GetError()))
	dirty = false
	window := sdl.GetRenderWindow(renderer)
	for desktop_running() {
		defer free_all(context.temp_allocator)
		hidden := window_hidden(window)
		wheel: f32
		event: sdl.Event
		wait_ms := next_event_timeout_ms(sdl.GetTicks(), -1, hidden)
		if sdl.WaitEventTimeout(&event, wait_ms) {
			for {
				handled := false
				#partial switch event.type {
				case .KEY_DOWN:
					_ = sdl.HideCursor()
					handled = toggle_window_fullscreen(window, event.key)
				case .WINDOW_MOUSE_ENTER, .FINGER_DOWN:
					_ = sdl.HideCursor()
				case .MOUSE_MOTION:
					if event.motion.which != sdl.TOUCH_MOUSEID &&
					   (event.motion.xrel != 0 || event.motion.yrel != 0) {
						_ = sdl.ShowCursor()
					}
				}
				if !handled {wheel += handle_event(renderer, event)}
				if !sdl.PollEvent(&event) {break}
			}
		}
		if return_to_grid {stop_playback()}
		poll_app_tick(renderer, sdl.GetTicks())
		if timeline.seek_target_ms >= 0 {
			timeline.position_ms = timeline.seek_target_ms
			model.seek_done(&timeline)
		}
		hidden = window_hidden(window)
		if !hidden && (dirty || loading_active() || scroll_animating()) {
			assert(render(renderer, wheel), string(sdl.GetError()))
			dirty = false
		}
	}
}
