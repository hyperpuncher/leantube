#+build linux:default amd64, linux:default arm64
package main

import clay "../vendor/clay"
import "./model"
import sb "./sponsorblock"
import yt "./youtube"
import "core:c"
import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import "core:sys/posix"
import "core:time"
import sdl "vendor:sdl3"

AMLOGIC_VPU_CARD :: "/dev/dri/by-path/platform-ff900000.vpu-card"
AMLOGIC_HDMI_AUDIO :: "alsa/hdmi:CARD=ODROIDN2,DEV=0"

active_mpv: ^MPV_Handle

MPV_Handle :: struct {}

MPV_Format :: enum c.int {
	NONE       = 0,
	STRING     = 1,
	OSD_STRING = 2,
	FLAG       = 3,
	INT64      = 4,
	DOUBLE     = 5,
}

MPV_Event_ID :: enum c.int {
	NONE             = 0,
	SHUTDOWN         = 1,
	LOG_MESSAGE      = 2,
	END_FILE         = 7,
	FILE_LOADED      = 8,
	CLIENT_MESSAGE   = 16,
	VIDEO_RECONFIG   = 17,
	PLAYBACK_RESTART = 21,
	PROPERTY_CHANGE  = 22,
}

MPV_Event_Property :: struct {
	name:   cstring,
	format: MPV_Format,
	data:   rawptr,
}

@(private = "file")
MPV_Action :: enum {
	None,
	Stop,
	Toggle,
	Play,
	Pause,
	Back,
	Fwd,
	Faster,
	Slower,
	Osd,
}

MPV_Event_Client_Message :: struct {
	num_args: c.int,
	args:     [^]cstring,
}

MPV_End_File_Reason :: enum c.int {
	EOF      = 0,
	STOP     = 2,
	QUIT     = 3,
	ERROR    = 4,
	REDIRECT = 5,
}

MPV_Event :: struct {
	event_id:       MPV_Event_ID,
	error:          c.int,
	reply_userdata: u64,
	data:           rawptr,
}

MPV_Event_Log_Message :: struct {
	prefix: cstring,
	level:  cstring,
	text:   cstring,
}

MPV_Event_End_File :: struct {
	reason:                   MPV_End_File_Reason,
	error:                    c.int,
	playlist_entry_id:        i64,
	playlist_insert_id:       i64,
	playlist_insert_num_ents: c.int,
}

foreign import libmpv "system:mpv"
foreign libmpv {
	mpv_create :: proc() -> ^MPV_Handle ---
	mpv_initialize :: proc(ctx: ^MPV_Handle) -> c.int ---
	mpv_terminate_destroy :: proc(ctx: ^MPV_Handle) ---
	mpv_set_option_string :: proc(ctx: ^MPV_Handle, name: cstring, data: cstring) -> c.int ---
	mpv_set_property_string :: proc(ctx: ^MPV_Handle, name: cstring, data: cstring) -> c.int ---
	mpv_command :: proc(ctx: ^MPV_Handle, args: [^]cstring) -> c.int ---
	mpv_get_property :: proc(ctx: ^MPV_Handle, name: cstring, format: MPV_Format, data: rawptr) -> c.int ---
	mpv_observe_property :: proc(ctx: ^MPV_Handle, reply_userdata: u64, name: cstring, format: MPV_Format) -> c.int ---
	mpv_get_property_string :: proc(ctx: ^MPV_Handle, name: cstring) -> cstring ---
	mpv_free :: proc(data: rawptr) ---
	mpv_wait_event :: proc(ctx: ^MPV_Handle, timeout: f64) -> ^MPV_Event ---
	mpv_error_string :: proc(err: c.int) -> cstring ---
	mpv_request_log_messages :: proc(ctx: ^MPV_Handle, min_level: cstring) -> c.int ---
	mpv_stream_cb_add_ro :: proc(ctx: ^MPV_Handle, protocol: cstring, user_data: rawptr, open_fn: MPV_Stream_CB_Open_Ro_Fn) -> c.int ---
}

@(private)
run_chvt :: proc(vt: string) {
	if p, err := os.process_start({command = {"sudo", "-n", "/usr/bin/chvt", vt}}); err == nil {
		_, _ = os.process_wait(p)
	}
}

@(private)
mpv_cmd :: proc(mpv: ^MPV_Handle, args: ..cstring) {
	buf: [14]cstring
	n := min(len(args), len(buf) - 1)
	for i in 0 ..< n {buf[i] = args[i]}
	buf[n] = nil
	_ = mpv_command(mpv, raw_data(buf[:]))
}

@(private)
mpv_prop_str :: proc(mpv: ^MPV_Handle, name: cstring) -> string {
	s := mpv_get_property_string(mpv, name)
	if s == nil {return ""}
	defer mpv_free(rawptr(s))
	return strings.clone(string(s))
}

@(private)
display_native_size :: proc() -> (w, h: i32, density: f32) {
	if mode := sdl.GetDesktopDisplayMode(sdl.GetPrimaryDisplay());
	   mode != nil && mode.w > 0 && mode.h > 0 {
		d := mode.pixel_density > 0 ? mode.pixel_density : 1
		return i32(math.round(f32(mode.w) * d)), i32(math.round(f32(mode.h) * d)), d
	}
	return 1920, 1080, 1
}

@(private)
pick_drm_rate :: proc(fps: f64) -> string {
	if fps <= 0 {return "60"}
	if fps < 23.99 {return "23.98"}
	if fps < 24.5 {return "24"}
	if fps < 27.5 {return "25"}
	if fps < 29.99 {return "29.97"}
	if fps < 40.0 {return "30"}
	if fps < 55.0 {return "50"}
	if fps < 59.97 {return "59.94"}
	return "60"
}

@(private)
probe_stream :: proc(sources: ^MPV_Stream_Sources) -> (fps: f64, is_pq: bool) {
	mpv := mpv_create()
	if mpv == nil {return 0, false}
	defer mpv_terminate_destroy(mpv)
	_ = mpv_set_option_string(mpv, "config", "no")
	_ = mpv_set_option_string(mpv, "terminal", "no")
	_ = mpv_set_option_string(mpv, "vo", "null")
	_ = mpv_set_option_string(mpv, "ao", "null")
	_ = mpv_set_option_string(mpv, "pause", "yes")
	if mpv_initialize(mpv) < 0 {return 0, false}
	if mpv_stream_cb_add_ro(mpv, "leantube", sources, mpv_stream_open) < 0 {return 0, false}
	mpv_cmd(mpv, "loadfile", "leantube://video")
	loaded := false
	for _ in 0 ..< 80 {
		ev := mpv_wait_event(mpv, 0.05)
		if ev == nil {
			if loaded {break}
			continue
		}
		#partial switch ev.event_id {
		case .FILE_LOADED:
			loaded = true
			_ = mpv_get_property(mpv, "container-fps", .DOUBLE, &fps)
			gamma := mpv_prop_str(mpv, "video-params/gamma")
			if gamma == "pq" {is_pq = true}
			delete(gamma)
		case .VIDEO_RECONFIG:
			if fps <= 0 {_ = mpv_get_property(mpv, "container-fps", .DOUBLE, &fps)}
			gamma := mpv_prop_str(mpv, "video-params/gamma")
			if gamma == "pq" {is_pq = true}
			delete(gamma)
			return fps, is_pq
		case .END_FILE, .SHUTDOWN:
			return fps, is_pq
		}
	}
	return fps, is_pq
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
	if !visible {
		mpv_cmd(mpv, "overlay-remove", "5")
		mpv_cmd(mpv, "overlay-remove", "4")
		mpv_cmd(mpv, "overlay-remove", "3")
		mpv_cmd(mpv, "overlay-remove", "2")
		mpv_cmd(mpv, "overlay-remove", "1")
		ov.static_pushed = false
		ov.toast_pushed = false
		return
	}
	// Prevent player_controls_visible() from expiring mid-render and flashing blank.
	saved_until := controls_until
	if min_until := sdl.GetTicks() + 1000; controls_until < min_until {
		controls_until = min_until
	}
	ok := render(ov.renderer)
	controls_until = saved_until
	if !ok {return}
	osd_w, osd_h: i64
	_ = mpv_get_property(mpv, "osd-width", .INT64, &osd_w)
	_ = mpv_get_property(mpv, "osd-height", .INT64, &osd_h)
	if osd_w <= 0 || osd_h <= 0 {osd_w, osd_h = i64(ov.surface.w), i64(ov.surface.h)}

	hdr := clay.GetElementData(clay.ID("player-header"))
	ctrl := clay.GetElementData(clay.ID("controls"))
	toast := clay.GetElementData(clay.ID("toast"))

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

	if toast.found && toast.boundingBox.height > 0 {
		pad := i32(math.ceil(scaled(24)))
		push_overlay_rect(
			mpv,
			ov,
			"5",
			i32(math.floor(toast.boundingBox.x)) - pad,
			i32(math.floor(toast.boundingBox.y)) - pad,
			i32(math.ceil(toast.boundingBox.width)) + 2 * pad,
			i32(math.ceil(toast.boundingBox.height)) + 2 * pad,
			osd_w,
			osd_h,
		)
		ov.toast_pushed = true
	} else if ov.toast_pushed {
		mpv_cmd(mpv, "overlay-remove", "5")
		ov.toast_pushed = false
	}
}

play_mpv_stream :: proc(
	ui_renderer: ^sdl.Renderer,
	stream: yt.Stream,
	start_ms: f64,
) -> (
	final_ms: f64,
	finished: bool,
	err_msg: string,
) {
	final_ms = start_ms
	kms := os.exists(AMLOGIC_VPU_CARD)

	ua_cstr: cstring
	if stream.client == "android" {
		ua_cstr = yt.ANDROID_AGENT
	} else if stream.client == "visionos" {
		ua_cstr = yt.VISIONOS_AGENT
	}
	// Sources must outlive mpv_terminate_destroy so close_fn finishes first.
	sources := MPV_Stream_Sources {
		video_url = stream.url,
		audio_url = stream.audio_url,
		ua        = ua_cstr,
	}

	disp_w, disp_h, disp_scale := display_native_size()
	drm_mode: cstring = "preferred"
	drm_mode_owned := false
	is_pq := false
	if kms {
		fps: f64
		fps, is_pq = probe_stream(&sources)
		drm_mode = fmt.caprintf("%dx%d@%s", disp_w, disp_h, pick_drm_rate(fps))
		drm_mode_owned = true
		run_chvt("7")
		time.sleep(60 * time.Millisecond)
	}
	defer if drm_mode_owned {delete(drm_mode)}
	defer if kms {
		_ = posix.unsetenv("MPV_DRM_HDR10")
		run_chvt("1")
	}

	mpv := mpv_create()
	if mpv == nil {return final_ms, false, "Cannot create player"}
	active_mpv = mpv
	defer {
		active_mpv = nil
		mpv_terminate_destroy(mpv)
	}

	_ = mpv_set_option_string(mpv, "config", "no")
	_ = mpv_set_option_string(mpv, "terminal", "no")
	_ = mpv_set_option_string(mpv, "osd-level", "0")
	_ = mpv_set_option_string(mpv, "cache", "yes")
	_ = mpv_set_option_string(mpv, "cache-pause-initial", "yes")
	_ = mpv_set_option_string(mpv, "cache-pause-wait", "3")
	_ = mpv_set_option_string(mpv, "demuxer-max-bytes", "150MiB")
	_ = mpv_set_option_string(mpv, "demuxer-readahead-secs", "30")

	if stream.audio_url != "" {
		// audio-files is a colon-separated path list, so escape the scheme colon.
		if err := mpv_set_option_string(mpv, "audio-files", "leantube\\://audio"); err < 0 {
			return final_ms, false, "Cannot attach the separate audio stream"
		}
	}

	if kms {
		if is_pq {
			_ = posix.setenv("MPV_DRM_HDR10", "1", true)
			_ = mpv_set_option_string(mpv, "target-trc", "pq")
			_ = mpv_set_option_string(mpv, "target-prim", "bt.2020")
			_ = mpv_set_option_string(mpv, "target-peak", "1000")
		}
		_ = mpv_set_option_string(mpv, "vo", "gpu")
		_ = mpv_set_option_string(mpv, "gpu-context", "drm")
		_ = mpv_set_option_string(mpv, "hwdec", "v4l2request")
		_ = mpv_set_option_string(mpv, "hwdec-extra-frames", "6")
		_ = mpv_set_option_string(mpv, "gpu-hwdec-interop", "drmprime-overlay")
		_ = mpv_set_option_string(mpv, "drm-device", AMLOGIC_VPU_CARD)
		_ = mpv_set_option_string(mpv, "drm-mode", drm_mode)
		_ = mpv_set_option_string(mpv, "ao", "alsa")
		_ = mpv_set_option_string(mpv, "audio-device", AMLOGIC_HDMI_AUDIO)
		_ = mpv_set_option_string(mpv, "audio-channels", "auto")
	} else {
		_ = mpv_set_option_string(mpv, "vo", "gpu-next")
		_ = mpv_set_option_string(mpv, "hwdec", "auto-safe")
		_ = mpv_set_option_string(mpv, "fs", "yes")
		_ = mpv_set_option_string(mpv, "osc", "no")
		_ = mpv_set_option_string(mpv, "input-default-bindings", "no")
		_ = mpv_set_option_string(mpv, "input-vo-keyboard", "yes")
	}

	start_pos_ms := start_ms
	if skip := sb.skip_target(sponsor_segments[:], start_pos_ms, stream.duration_ms);
	   skip > start_pos_ms {
		sb.mark_skipped(sponsor_segments[:], start_pos_ms, skip)
		start_pos_ms = skip
	}
	if start_pos_ms > 0 {
		start_cstr := fmt.ctprintf("%.3f", start_pos_ms / 1000.0)
		_ = mpv_set_option_string(mpv, "start", start_cstr)
	}

	if err := mpv_initialize(mpv); err < 0 {
		return final_ms, false, string(mpv_error_string(err))
	}
	if err := mpv_stream_cb_add_ro(mpv, "leantube", &sources, mpv_stream_open); err < 0 {
		return final_ms, false, string(mpv_error_string(err))
	}
	_ = mpv_request_log_messages(mpv, "warn")
	_ = mpv_observe_property(mpv, 1, "time-pos", .DOUBLE)
	_ = mpv_observe_property(mpv, 2, "duration", .DOUBLE)
	_ = mpv_observe_property(mpv, 3, "pause", .FLAG)
	_ = mpv_observe_property(mpv, 4, "demuxer-cache-time", .DOUBLE)

	if !kms {
		mpv_cmd(
			mpv,
			"define-section",
			"leantube",
			"ESC script-message stop\nBS script-message stop\nq script-message stop\nSPACE script-message toggle\nENTER script-message toggle\nLEFT script-message back\nRIGHT script-message fwd\nUP script-message faster\nDOWN script-message slower\no script-message osd\ni script-message osd\nf script-message fs\nMOUSE_MOVE script-message wake\nMBTN_LEFT script-message click\n",
			"force",
		)
		mpv_cmd(mpv, "enable-section", "leantube")
	}

	browsing = false
	loaded = false
	paused = false
	rate = 1
	stream_width = stream.width
	stream_height = stream.height
	duration_ms = stream.duration_ms
	timeline = {
		position_ms    = start_pos_ms,
		seek_target_ms = -1,
	}
	// Defer overlay_begin until mpv presents video so the SDL spinner keeps animating.
	ov: Overlay_State
	ov_ok := false
	defer if ov_ok {overlay_end(&ov)}

	mpv_cmd(mpv, "loadfile", "leantube://video")

	evdev: Evdev_Set
	if kms {evdev = evdev_open()}
	defer if kms {evdev_close(&evdev)}

	osd_visible := false
	osd_dirty := false
	osd_static_dirty := false
	last_osd_sec: i64 = -1
	cache_end_ms: f64
	next_avatar_sync_at: u64

	apply_action :: proc(
		mpv: ^MPV_Handle,
		action: MPV_Action,
		now: u64,
		osd_visible, osd_dirty: ^bool,
	) {
		switch action {
		case .None:
			return
		case .Stop:
			mpv_cmd(mpv, "stop")
			return
		case .Toggle:
			mpv_cmd(mpv, "cycle", "pause")
		case .Play:
			_ = player_pause(false)
		case .Pause:
			_ = player_pause(true)
		case .Back:
			queue_seek(-10000)
		case .Fwd:
			queue_seek(10000)
		case .Faster:
			rate = min(2.0, rate + 0.25)
			_ = mpv_set_property_string(mpv, "speed", fmt.ctprintf("%.2f", rate))
		case .Slower:
			rate = max(0.5, rate - 0.25)
			_ = mpv_set_property_string(mpv, "speed", fmt.ctprintf("%.2f", rate))
		case .Osd:
			osd_visible^ = !osd_visible^
			controls_until = osd_visible^ ? now + PLAYER_CONTROLS_MS : 0
			osd_dirty^ = true
			return
		}
		osd_visible^ = true
		controls_until = now + PLAYER_CONTROLS_MS
		osd_dirty^ = true
	}

	for {
		free_all(context.temp_allocator)
		now := sdl.GetTicks()
		if !kms {
			// Keep Wayland xdg_wm_base pings answered while mpv owns the loop.
			sdl_ev: sdl.Event
			for sdl.PollEvent(&sdl_ev) {
				#partial switch sdl_ev.type {
				case .QUIT:
					running = false
					mpv_cmd(mpv, "stop")
				case .KEY_DOWN:
					if !loaded {
						code := input_key(sdl_ev.key.raw, sdl_ev.key.key)
						if code == sdl.K_ESCAPE || code == sdl.K_AC_BACK {
							mpv_cmd(mpv, "stop")
						}
					}
				}
			}
			if !loaded && ui_renderer != nil {
				_ = render(ui_renderer)
			}
		}
		if kms {
			keys: [16]Evdev_Key
			count := evdev_poll(&evdev, keys[:])
			for i in 0 ..< count {
				k := keys[i]
				action: MPV_Action
				switch k.code {
				case KEY_ESC,
				     KEY_BACKSPACE,
				     KEY_BACK,
				     KEY_EXIT,
				     BTN_RIGHT,
				     KEY_STOP,
				     KEY_STOPCD,
				     KEY_Q:
					if !k.repeat {action = .Stop}
				case KEY_ENTER, KEY_KPENTER, KEY_OK, KEY_SPACE, KEY_PLAYPAUSE:
					if !k.repeat {action = .Toggle}
				case KEY_PLAY:
					if !k.repeat {action = .Play}
				case KEY_PAUSE:
					if !k.repeat {action = .Pause}
				case KEY_LEFT, KEY_REWIND:
					action = .Back
				case KEY_RIGHT, KEY_FASTFORWARD:
					action = .Fwd
				case KEY_UP:
					action = .Faster
				case KEY_DOWN:
					action = .Slower
				case KEY_O, KEY_I, KEY_INFO:
					if !k.repeat {action = .Osd}
				}
				apply_action(mpv, action, now, &osd_visible, &osd_dirty)
			}
		}

		wait_s := kms ? 0.02 : (!loaded ? 0.016 : 0.1)
		for ev := mpv_wait_event(mpv, wait_s);
		    ev != nil && ev.event_id != .NONE;
		    ev = mpv_wait_event(mpv, 0) {
			now = sdl.GetTicks()
			#partial switch ev.event_id {
			case .PROPERTY_CHANGE:
				if ev.data != nil {
					prop := cast(^MPV_Event_Property)ev.data
					if prop.data != nil {
						switch ev.reply_userdata {
						case 1:
							if prop.format == .DOUBLE {
								pos_s := (cast(^f64)prop.data)^
								if pos_s >= 0 {
									final_ms = pos_s * 1000.0
									timeline.position_ms = final_ms
									if !seek_pending.active &&
									   timeline.seek_target_ms < 0 &&
									   cache_end_ms > 0 &&
									   model.set_buffered_range(
										   &timeline,
										   final_ms,
										   cache_end_ms,
										   duration_ms,
									   ) &&
									   osd_visible {
										osd_dirty = true
									}
									if !seek_pending.active && timeline.seek_target_ms < 0 {
										if target := sb.skip_target(
											sponsor_segments[:],
											final_ms,
											duration_ms,
										); target > final_ms {
											sb.mark_skipped(sponsor_segments[:], final_ms, target)
											_ = seek_to(target)
											show_notice("Skipped sponsor")
											osd_visible = true
											controls_until = now + PLAYER_CONTROLS_MS
											osd_dirty = true
										}
									}
								}
							}
						case 2:
							if prop.format == .DOUBLE {
								dur_s := (cast(^f64)prop.data)^
								if dur_s > 0 {duration_ms = dur_s * 1000.0}
							}
						case 3:
							if prop.format == .FLAG {
								next_paused := (cast(^c.int)prop.data)^ != 0
								if next_paused != paused {
									paused = next_paused
									if paused {osd_visible = true}
									if osd_visible {osd_dirty = true}
								}
							}
						case 4:
							if prop.format == .DOUBLE {
								cache_s := (cast(^f64)prop.data)^
								if cache_s >= 0 &&
								   !seek_pending.active &&
								   timeline.seek_target_ms < 0 {
									cache_end_ms = cache_s * 1000.0
									if model.set_buffered_range(
										   &timeline,
										   timeline.position_ms,
										   cache_end_ms,
										   duration_ms,
									   ) &&
									   osd_visible {
										osd_dirty = true
									}
								}
							}
						}
					}
				}
			case .LOG_MESSAGE:
				if ev.data != nil {
					msg := cast(^MPV_Event_Log_Message)ev.data
					txt := string(msg.text)
					if !strings.contains(txt, "http") {
						fmt.eprintf("[%s] %s", msg.prefix, txt)
					}
				}
			case .CLIENT_MESSAGE:
				if ev.data != nil {
					cm := cast(^MPV_Event_Client_Message)ev.data
					if cm.num_args > 0 && cm.args[0] != nil {
						switch string(cm.args[0]) {
						case "stop":
							apply_action(mpv, .Stop, now, &osd_visible, &osd_dirty)
						case "toggle":
							apply_action(mpv, .Toggle, now, &osd_visible, &osd_dirty)
						case "back":
							apply_action(mpv, .Back, now, &osd_visible, &osd_dirty)
						case "fwd":
							apply_action(mpv, .Fwd, now, &osd_visible, &osd_dirty)
						case "faster":
							apply_action(mpv, .Faster, now, &osd_visible, &osd_dirty)
						case "slower":
							apply_action(mpv, .Slower, now, &osd_visible, &osd_dirty)
						case "osd":
							apply_action(mpv, .Osd, now, &osd_visible, &osd_dirty)
						case "fs":
							mpv_cmd(mpv, "cycle", "fullscreen")
						case "wake", "click":
							is_click := string(cm.args[0]) == "click"
							if ov_ok {
								mx, my, ow, oh: i64
								_ = mpv_get_property(mpv, "mouse-pos/x", .INT64, &mx)
								_ = mpv_get_property(mpv, "mouse-pos/y", .INT64, &my)
								_ = mpv_get_property(mpv, "osd-width", .INT64, &ow)
								_ = mpv_get_property(mpv, "osd-height", .INT64, &oh)
								sx := ow > 0 ? f32(mx) * f32(ov.surface.w) / f32(ow) : f32(mx)
								sy := oh > 0 ? f32(my) * f32(ov.surface.h) / f32(oh) : f32(my)
								controls_pointer(ov.renderer, sx, sy, is_click, is_click)
								if is_click {
									controls_pointer(ov.renderer, sx, sy, false, false)
								}
							}
							osd_visible = true
							controls_until = now + PLAYER_CONTROLS_MS
							osd_dirty = true
							osd_static_dirty = true
						}
					}
				}
			case .PLAYBACK_RESTART:
				if !loaded {
					loaded = true
					ov, ov_ok = overlay_begin(disp_w, disp_h, disp_scale)
				}
				if timeline.seek_target_ms >= 0 {
					model.seek_done(&timeline)
					final_ms = timeline.position_ms
					cache_end_ms = 0
					if osd_visible {osd_dirty = true}
				}
			case .FILE_LOADED:
			case .SHUTDOWN:
				return final_ms, false, ""
			case .END_FILE:
				if ev.data != nil {
					ef := cast(^MPV_Event_End_File)ev.data
					if ef.reason == .ERROR {
						return final_ms, false, string(mpv_error_string(ef.error))
					}
					return final_ms, ef.reason == .EOF, ""
				}
				return final_ms, false, ""
			}
		}

		now = sdl.GetTicks()
		if return_to_grid || browsing {
			mpv_cmd(mpv, "stop")
			continue
		}
		apply_pending_seek(now)
		if timeline.seek_target_ms >= 0 {cache_end_ms = 0}
		if ov_ok {
			if player_channel_avatar == nil && now >= next_avatar_sync_at {
				next_avatar_sync_at = now + 500
				if overlay_sync_avatar(&ov) && osd_visible {
					osd_dirty = true
					osd_static_dirty = true
				}
			}
			had_toast := toast_until != 0
			expire_toast(now)
			if had_toast && toast_until == 0 {osd_dirty = true}
			if osd_visible && !paused && !player_controls_visible() && now >= controls_until {
				osd_visible = false
				controls_until = 0
				osd_dirty = true
			}
			cur_sec := i64(final_ms / 1000.0)
			if osd_visible && cur_sec != last_osd_sec {
				last_osd_sec = cur_sec
				osd_dirty = true
			}
			if osd_dirty {
				osd_dirty = false
				sdirty := osd_static_dirty
				osd_static_dirty = false
				push_leantube_osd(mpv, &ov, osd_visible, sdirty)
			}
		}
	}
}
