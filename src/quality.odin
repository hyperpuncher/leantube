package main

import clay "../vendor/clay"
import "./model"
import yt "./youtube"
import "core:strings"
import sdl "vendor:sdl3"

player_qualities: [dynamic]yt.Video_Quality
player_quality_labels: [dynamic]string
player_quality_index := -1
player_audio_url: string
player_stream_client: string
player_stream_duration_ms: f64
quality_menu: bool
quality_menu_selected: int
quality_focus_pending: bool
// Used by the desktop libmpv playback loop to reload at the same timestamp.
pending_quality_switch := -1
// Queued by keyboard input so key() does not require a renderer parameter.
requested_quality_index := -1
quality_dark := COLOR_BACKGROUND

clear_player_qualities :: proc() {
	yt.qualities_destroy(&player_qualities)
	for label in player_quality_labels {delete(label)}
	delete(player_quality_labels)
	player_quality_labels = nil
	delete(player_audio_url)
	player_audio_url = ""
	player_stream_client = ""
	player_stream_duration_ms = 0
	player_quality_index = -1
	quality_menu = false
	quality_menu_selected = 0
	pending_quality_switch = -1
	requested_quality_index = -1
}

set_player_stream_qualities :: proc(stream: ^yt.Stream) {
	clear_player_qualities()
	player_qualities = stream.qualities
	stream.qualities = nil
	player_audio_url = strings.clone(stream.audio_url)
	player_stream_client = stream.client
	player_stream_duration_ms = stream.duration_ms
	player_quality_labels = make([dynamic]string, 0, len(player_qualities))
	for q, i in player_qualities {
		append(&player_quality_labels, model.quality_option_label(q.width, q.height, q.fps, q.hdr))
		if q.url == stream.url ||
		   (player_quality_index < 0 && q.width == stream.width && q.height == stream.height) {
			player_quality_index = i
		}
	}
	if player_quality_index < 0 && len(player_qualities) > 0 {player_quality_index = 0}
}

open_quality_menu :: proc() {
	if len(player_qualities) <= 1 {return}
	quality_menu = true
	quality_menu_selected = clamp(player_quality_index, 0, len(player_qualities) - 1)
	quality_focus_pending = true
	show_player_controls()
	dirty = true
}

close_quality_menu :: proc() {
	if !quality_menu {return}
	quality_menu = false
	show_player_controls()
	dirty = true
}

select_player_quality :: proc(index: int, renderer: ^sdl.Renderer = nil) {
	quality_menu = false
	show_player_controls()
	if index < 0 || index >= len(player_qualities) {dirty = true; return}
	if index == player_quality_index {dirty = true; return}
	player_quality_index = index
	q := player_qualities[index]
	stream_width, stream_height = q.width, q.height
	next := yt.Stream {
		url         = q.url,
		width       = q.width,
		height      = q.height,
		fps         = q.fps,
		is_pq       = q.is_pq,
		audio_url   = player_audio_url,
		duration_ms = player_stream_duration_ms > 0 ? player_stream_duration_ms : duration_ms,
		client      = player_stream_client,
	}
	switch_player_quality(next, renderer)
	dirty = true
}

apply_pending_quality :: proc(renderer: ^sdl.Renderer) {
	if requested_quality_index < 0 {return}
	index := requested_quality_index
	requested_quality_index = -1
	select_player_quality(index, renderer)
}

quality_menu_key :: proc(code: sdl.Keycode) {
	switch code {
	case sdl.K_ESCAPE, sdl.K_AC_BACK, sdl.K_M, sdl.K_MENU, sdl.K_APPLICATION:
		close_quality_menu()
	case sdl.K_UP:
		quality_menu_selected = max(0, quality_menu_selected - 1)
		quality_focus_pending = true
		show_player_controls()
		dirty = true
	case sdl.K_DOWN:
		quality_menu_selected = min(len(player_qualities) - 1, quality_menu_selected + 1)
		quality_focus_pending = true
		show_player_controls()
		dirty = true
	case sdl.K_RETURN, sdl.K_KP_ENTER, sdl.K_SPACE:
		requested_quality_index = quality_menu_selected
		quality_menu = false
		show_player_controls()
		dirty = true
	}
}

quality_menu_pointer :: proc(renderer: ^sdl.Renderer, activate: bool) {
	if activate && !clay.PointerOver(clay.ID("quality-menu")) {
		close_quality_menu()
		return
	}
	for _, i in player_qualities {
		if clay.PointerOver(clay.ID("quality-option", u32(i))) {
			quality_menu_selected = i
			if activate {select_player_quality(i, renderer)}
			return
		}
	}
}

quality_menu_layout :: proc() {
	if !quality_menu || len(player_qualities) <= 1 {return}
	max_list_h := max(scaled(72), view_height - scaled(220))
	if clay.UI(clay.ID("quality-menu"))(
	{
		layout = {
			sizing = {
				width = clay.SizingFixed(scaled(280)),
				height = clay.SizingFit({max = view_height - scaled(160)}),
			},
			layoutDirection = .TopToBottom,
			padding = clay.PaddingAll(spacing(16)),
			childGap = spacing(8),
		},
		userData = &POPUP_SHADOW,
		backgroundColor = COLOR_SURFACE,
		cornerRadius = clay.CornerRadiusAll(scaled(20)),
		floating = {
			attachTo = .Root,
			attachment = {element = .RightBottom, parent = .RightBottom},
			offset = {-scaled(48), -scaled(108)},
			zIndex = 11,
		},
	},
	) {
		if clay.UI()({layout = {padding = padding(12, 12, 4, 4)}}) {
			label("Quality", .Caption, COLOR_MUTED)
		}
		if clay.UI(clay.ID("quality-menu-scroll"))(
		{
			layout = {
				sizing = {
					width = clay.SizingGrow({}),
					height = clay.SizingFit({max = max_list_h}),
				},
				layoutDirection = .TopToBottom,
				childGap = spacing(4),
			},
			clip = {vertical = true, childOffset = clay.GetScrollOffset()},
		},
		) {
			for option_label, i in player_quality_labels {
				focused := quality_menu_selected == i
				active := player_quality_index == i
				hovered := clay.PointerOver(clay.ID("quality-option", u32(i)))
				text_color := focused ? COLOR_BACKGROUND : COLOR_TEXT
				if clay.UI(clay.ID("quality-option", u32(i)))(
				{
					layout = {
						sizing = {
							width = clay.SizingGrow({}),
							height = clay.SizingFixed(scaled(52)),
						},
						padding = padding(16, 16, 0, 0),
						childGap = spacing(12),
						childAlignment = {y = .Center},
					},
					backgroundColor = focused ? COLOR_TEXT : hovered ? COLOR_HOVER : COLOR_SURFACE,
					cornerRadius = clay.CornerRadiusAll(scaled(10)),
				},
				) {
					if clay.UI()({layout = {sizing = {width = clay.SizingGrow({})}}}) {
						label(option_label, .Small, text_color)
					}
					if active {
						icon(.Check, 22, focused ? &quality_dark : nil)
					}
				}
			}
		}
	}
}
