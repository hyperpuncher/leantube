package main

import clay "../vendor/clay"
import "core:fmt"
import "core:strings"
import "core:sync/chan"
import sdl "vendor:sdl3"

Settings_Category :: enum {
	Playback,
	Sections,
	Diagnostics,
}

Settings_Picker :: enum {
	None,
	Default_Section,
	Default_Quality,
	Default_Speed,
	Speed_Step,
	Min_Speed,
	Max_Speed,
}

Section_Focus :: enum {
	Row,
	Move_Up,
	Move_Down,
}

Settings_State :: struct {
	open:                  bool,
	category:              Settings_Category,
	in_content:            bool,
	selected:              int,
	section_col:           Section_Focus,
	section_anim_until:    u64,
	picker:                Settings_Picker,
	picker_selected:       int,
	picker_center_pending: bool,
	focus_pending:         bool,
	limit_buf:             [32]u8,
	summary_buf:           [64]u8,
	log_uploading:         bool,
	log_url:               string,
	log_qr:                ^sdl.Texture,
}

settings: Settings_State

@(private = "file")
SETTINGS_CAT_LABELS := [Settings_Category]string {
	.Playback    = "Playback",
	.Sections    = "Sections",
	.Diagnostics = "Diagnostics",
}

@(private = "file")
SETTINGS_CAT_ICONS := [Settings_Category]Icon {
	.Playback    = .Plays,
	.Sections    = .Layout_List,
	.Diagnostics = .Bug,
}

@(private = "file")
SETTINGS_VERSION :: "v" + APP_VERSION
PICKER_FADE :: 20

@(private = "file")
toggle_section_with_notice :: proc(index: int) {
	if config_toggle_section(index) {
		_ = save_config()
	} else if index >= 0 &&
	   index < len(app_config.sections) &&
	   app_config.sections[index].visible {
		show_notice("At least one section must stay visible")
	} else {
		show_notice("Hide a section first, up to 5 feed tabs fit on phone")
	}
}

@(private = "file")
PLAYBACK_PICKERS := [6]Settings_Picker {
	.Default_Section,
	.Default_Quality,
	.Default_Speed,
	.Speed_Step,
	.Min_Speed,
	.Max_Speed,
}

settings_animating :: proc() -> bool {
	return(
		settings.open &&
		settings.section_anim_until != 0 &&
		sdl.GetTicks() < settings.section_anim_until \
	)
}

settings_focus_row_id :: proc(row: int) -> clay.ElementId {
	if settings.category == .Sections && row >= 0 && row < len(app_config.sections) {
		return clay.ID("settings-section", u32(app_config.sections[row].id))
	}
	return clay.ID("settings-row", u32(row))
}

@(private = "file")
move_section_animated :: proc(index, delta: int) -> bool {
	if !config_move_section(index, delta) {return false}
	last := len(app_config.sections) - 1
	settings.selected = clamp(index + delta, 0, last)
	if settings.section_col == .Move_Up && settings.selected == 0 {
		settings.section_col = last > 0 ? .Move_Down : .Row
	} else if settings.section_col == .Move_Down && settings.selected == last {
		settings.section_col = last > 0 ? .Move_Up : .Row
	}
	if !instant_animations {
		settings.section_anim_until = sdl.GetTicks() + 260
	}
	settings.focus_pending = true
	_ = save_config()
	return true
}

@(private = "file")
settings_category_row_count :: proc(cat: Settings_Category) -> int {
	switch cat {
	case .Playback:
		return len(PLAYBACK_PICKERS)
	case .Sections:
		return len(app_config.sections)
	case .Diagnostics:
		return 1
	}
	return 0
}

@(private = "file")
visible_default_sections :: proc(buf: ^[len(Navigation)]Navigation) -> []Navigation {
	n := 0
	for s in app_config.sections {
		if s.visible {
			buf[n] = s.id
			n += 1
		}
	}
	return buf[:n]
}

@(private = "file")
open_settings_picker :: proc(kind: Settings_Picker) {
	settings.picker = kind
	settings.picker_selected = 0
	switch kind {
	case .None:
	case .Default_Section:
		buf: [len(Navigation)]Navigation
		items := visible_default_sections(&buf)
		cur := config_effective_default_section()
		for item, i in items {
			if item == cur {settings.picker_selected = i; break}
		}
	case .Default_Quality:
		settings.picker_selected = int(app_config.default_quality)
	case .Default_Speed:
		settings.picker_selected = speed_option_index(config_default_speed())
	case .Speed_Step:
		settings.picker_selected = int(app_config.speed_step)
	case .Min_Speed:
		cur := config_min_speed_pct()
		for pct, i in MIN_SPEED_OPTIONS {
			if pct == cur {settings.picker_selected = i; break}
		}
	case .Max_Speed:
		cur := config_max_speed_pct()
		for pct, i in MAX_SPEED_OPTIONS {
			if pct == cur {settings.picker_selected = i; break}
		}
	}
	settings.focus_pending = true
	settings.picker_center_pending = true
	dirty = true
}

@(private = "file")
apply_settings_picker :: proc(index: int) {
	switch settings.picker {
	case .None:
		return
	case .Default_Section:
		buf: [len(Navigation)]Navigation
		items := visible_default_sections(&buf)
		if index >= 0 && index < len(items) {
			app_config.default_section = items[index]
			_ = save_config()
		}
	case .Default_Quality:
		if index >= 0 && index < len(QUALITY_PREFS) {
			app_config.default_quality = Quality_Preference(index)
			_ = save_config()
		}
	case .Default_Speed:
		_, _, count := speed_bounds()
		if index >= 0 && index < count {
			app_config.default_speed = speed_option_value(index)
			_ = save_config()
		}
	case .Speed_Step:
		if index >= 0 && index < len(SPEED_STEPS) {
			app_config.speed_step = Speed_Step(index)
			_ = save_config()
		}
	case .Min_Speed:
		if index >= 0 && index < len(MIN_SPEED_OPTIONS) {
			app_config.min_speed = f64(MIN_SPEED_OPTIONS[index]) / 100
			app_config.default_speed = config_default_speed()
			_ = save_config()
		}
	case .Max_Speed:
		if index >= 0 && index < len(MAX_SPEED_OPTIONS) {
			app_config.max_speed = f64(MAX_SPEED_OPTIONS[index]) / 100
			app_config.default_speed = config_default_speed()
			_ = save_config()
		}
	}
	settings.picker = .None
	dirty = true
}

@(private = "file")
picker_option_count :: proc() -> int {
	switch settings.picker {
	case .None:
		return 0
	case .Default_Section:
		buf: [len(Navigation)]Navigation
		return len(visible_default_sections(&buf))
	case .Default_Quality:
		return len(QUALITY_PREFS)
	case .Default_Speed:
		_, _, count := speed_bounds()
		return count
	case .Speed_Step:
		return len(SPEED_STEPS)
	case .Min_Speed:
		return len(MIN_SPEED_OPTIONS)
	case .Max_Speed:
		return len(MAX_SPEED_OPTIONS)
	}
	return 0
}

@(private = "file")
clear_exported_log :: proc() {
	if settings.log_qr != nil {
		sdl.DestroyTexture(settings.log_qr)
		settings.log_qr = nil
	}
	delete(settings.log_url)
	settings.log_url = ""
}

@(private = "file")
copy_log_url :: proc() {
	if settings.log_url == "" {return}
	c_url := strings.clone_to_cstring(settings.log_url, context.temp_allocator)
	if sdl.SetClipboardText(c_url) {
		show_notice("Log link copied")
	} else {
		show_notice("Logs uploaded")
	}
}

start_log_export :: proc() {
	if settings.log_uploading {return}
	if network_requests.impl == nil {
		show_notice("Network unavailable")
		return
	}
	settings.log_uploading = true
	clear_exported_log()
	if !chan.send(network_requests, Network_Request{kind = .Export_Logs}) {
		settings.log_uploading = false
		show_notice("Log upload failed")
	}
	dirty = true
}

apply_log_export_result :: proc(renderer: ^sdl.Renderer, result: ^Network_Result) {
	settings.log_uploading = false
	clear_exported_log()
	if result.login_url == "" {
		show_notice("Log upload failed")
		dirty = true
		return
	}
	c_url := strings.clone_to_cstring(result.login_url, context.temp_allocator)
	copied := sdl.SetClipboardText(c_url)
	show_notice(copied ? "Log link copied" : "Logs uploaded")
	if settings.open {
		settings.log_url = strings.clone(result.login_url)
		if !mobile_portrait() {
			settings.log_qr = make_qr_texture(renderer, settings.log_url)
		}
	}
	dirty = true
}

open_settings :: proc() {
	auth.menu_open = false
	close_card_menu()
	close_channel_sort()
	settings.open = true
	settings.category = .Playback
	settings.in_content = !mobile_portrait()
	settings.selected = 0
	settings.section_col = .Row
	settings.section_anim_until = 0
	settings.picker = .None
	settings.focus_pending = true
	dirty = true
}

close_settings :: proc() {
	if !settings.open {return}
	clear_exported_log()
	settings.section_anim_until = 0
	settings.picker = .None
	settings.open = false
	buf: [len(Navigation)]Navigation
	items := config_visible_rail(&buf)
	found := false
	for item in items {
		if item == rail_cursor {found = true; break}
	}
	if !found && len(items) > 0 {rail_cursor = items[0]}
	dirty = true
}

settings_key :: proc(code: sdl.Keycode) {
	if settings.picker != .None {
		count := picker_option_count()
		switch code {
		case sdl.K_ESCAPE, sdl.K_AC_BACK:
			settings.picker = .None
		case sdl.K_UP:
			settings.picker_selected = max(0, settings.picker_selected - 1)
			settings.focus_pending = true
		case sdl.K_DOWN:
			settings.picker_selected = min(max(0, count - 1), settings.picker_selected + 1)
			settings.focus_pending = true
		case sdl.K_RETURN, sdl.K_KP_ENTER:
			apply_settings_picker(settings.picker_selected)
		}
		dirty = true
		return
	}

	if code == sdl.K_ESCAPE || code == sdl.K_AC_BACK {
		if settings.in_content && mobile_portrait() {
			settings.in_content = false
			dirty = true
			return
		}
		close_settings()
		return
	}
	if !settings.in_content {
		cat_count := len(Settings_Category)
		switch code {
		case sdl.K_UP:
			settings.category = Settings_Category(max(0, int(settings.category) - 1))
			settings.selected = 0
		case sdl.K_DOWN:
			settings.category = Settings_Category(min(cat_count - 1, int(settings.category) + 1))
			settings.selected = 0
		case sdl.K_RIGHT, sdl.K_RETURN, sdl.K_KP_ENTER:
			settings.in_content = true
			settings.selected = 0
			settings.section_col = .Row
			settings.focus_pending = true
		case sdl.K_LEFT:
			close_settings()
			return
		}
		dirty = true
		return
	}

	count := settings_category_row_count(settings.category)
	switch code {
	case sdl.K_UP:
		settings.selected = max(0, settings.selected - 1)
		settings.section_col = .Row
		settings.focus_pending = true
	case sdl.K_DOWN:
		settings.selected = min(max(0, count - 1), settings.selected + 1)
		settings.section_col = .Row
		settings.focus_pending = true
	case sdl.K_LEFT:
		if settings.category == .Sections && settings.section_col != .Row {
			if settings.section_col == .Move_Down && settings.selected > 0 {
				settings.section_col = .Move_Up
			} else {
				settings.section_col = .Row
			}
		} else {
			settings.in_content = false
		}
	case sdl.K_RIGHT:
		if settings.category == .Sections {
			can_up := settings.selected > 0
			can_down := settings.selected + 1 < count
			switch settings.section_col {
			case .Row:
				if can_up {settings.section_col = .Move_Up} else if can_down {settings.section_col = .Move_Down}
			case .Move_Up:
				if can_down {settings.section_col = .Move_Down}
			case .Move_Down:
			}
		}
	case sdl.K_RETURN, sdl.K_KP_ENTER:
		switch settings.category {
		case .Playback:
			if settings.selected >= 0 && settings.selected < len(PLAYBACK_PICKERS) {
				open_settings_picker(PLAYBACK_PICKERS[settings.selected])
			}
		case .Sections:
			switch settings.section_col {
			case .Move_Up:
				_ = move_section_animated(settings.selected, -1)
			case .Move_Down:
				_ = move_section_animated(settings.selected, 1)
			case .Row:
				toggle_section_with_notice(settings.selected)
			}
		case .Diagnostics:
			if settings.log_url != "" {
				copy_log_url()
			} else {
				start_log_export()
			}
		}
	}
	dirty = true
}

settings_pointer :: proc(activate: bool) {
	if settings.picker != .None {
		count := picker_option_count()
		for i in 0 ..< count {
			if pointer_hit(clay.ID("settings-picker-option", u32(i))) {
				settings.picker_selected = i
				if activate {apply_settings_picker(i)}
				return
			}
		}
		return
	}

	portrait := mobile_portrait()
	if portrait && settings.in_content && pointer_hit(clay.ID("settings-back")) {
		if activate {
			settings.in_content = false
			dirty = true
		}
		return
	}
	for cat in Settings_Category {
		if pointer_hit(clay.ID("settings-cat", u32(cat))) {
			if activate {
				if settings.category != cat {
					settings.category = cat
					settings.selected = 0
					settings.section_col = .Row
				}
				settings.picker = .None
				settings.in_content = true
				settings.focus_pending = true
				dirty = true
			}
			return
		}
	}
	if portrait && !settings.in_content {return}

	switch settings.category {
	case .Playback:
		for kind, i in PLAYBACK_PICKERS {
			if pointer_hit(clay.ID("settings-row", u32(i))) {
				if activate {
					settings.in_content = true
					settings.selected = i
					open_settings_picker(kind)
				}
				return
			}
		}
	case .Sections:
		for section, i in app_config.sections {
			sid := u32(section.id)
			up_id := clay.ID("settings-up", sid)
			down_id := clay.ID("settings-down", sid)
			if pointer_hit(up_id) {
				if activate {
					settings.in_content = true
					settings.section_col = .Row
					_ = move_section_animated(i, -1)
				}
				return
			}
			if pointer_hit(down_id) {
				if activate {
					settings.in_content = true
					settings.section_col = .Row
					_ = move_section_animated(i, 1)
				}
				return
			}
			if (pointer_hit(clay.ID("settings-toggle", sid)) ||
				   pointer_hit(clay.ID("settings-section", sid))) &&
			   !press_over(up_id) &&
			   !press_over(down_id) {
				if activate {
					settings.in_content = true
					settings.selected = i
					settings.section_col = .Row
					toggle_section_with_notice(i)
				}
				return
			}
		}
	case .Diagnostics:
		if pointer_hit(clay.ID("settings-row", 0)) {
			if activate {
				settings.in_content = true
				settings.selected = 0
				start_log_export()
			}
			return
		}
		if settings.log_url != "" && pointer_hit(clay.ID("settings-log-card")) {
			if activate {copy_log_url()}
			return
		}
	}
}

@(private = "file")
m3_card_corners :: proc(first, last: bool) -> clay.CornerRadius {
	outer := scaled(22)
	inner := scaled(6)
	top := first ? outer : inner
	bot := last ? outer : inner
	return {topLeft = top, topRight = top, bottomLeft = bot, bottomRight = bot}
}

@(private = "file")
settings_option_row :: proc(
	row_index: u32,
	title, subtitle, value: string,
	corners: clay.CornerRadius = {},
) {
	focused :=
		!touch_mode &&
		settings.picker == .None &&
		settings.in_content &&
		settings.selected == int(row_index)
	hovered :=
		!focused && settings.picker == .None && pointer_hovered(clay.ID("settings-row", row_index))
	bg := focused || hovered ? COLOR_HOVER : COLOR_SURFACE
	pill_h := scaled(view.mobile ? 40 : 36)
	if clay.UI(clay.ID("settings-row", row_index))(
	{
		layout = {
			sizing = {
				width = clay.SizingGrow({}),
				height = clay.SizingFit({min = scaled(view.mobile ? 80 : 72)}),
			},
			padding = padding(20, 20, 14, 14),
			childGap = spacing(16),
			childAlignment = {y = .Center},
		},
		backgroundColor = bg,
		cornerRadius = corners,
	},
	) {
		if clay.UI()(
		{
			layout = {
				sizing = {width = clay.SizingGrow({})},
				layoutDirection = .TopToBottom,
				childGap = spacing(3),
			},
		},
		) {
			label(title, .Small, COLOR_TEXT, .Words)
			if subtitle != "" {label(subtitle, .Caption, COLOR_MUTED, .Words)}
		}
		if clay.UI(clay.ID("settings-value", row_index))(
		{
			layout = {
				sizing = {height = clay.SizingFixed(pill_h)},
				padding = padding(16, 16, 0, 0),
				childAlignment = {y = .Center},
			},
			backgroundColor = focused ? COLOR_TEXT : COLOR_CONTROL,
			cornerRadius = clay.CornerRadiusAll(pill_h / 2),
		},
		) {
			label(value, .Small, focused ? COLOR_BACKGROUND : COLOR_TEXT)
		}
	}
}

@(private = "file")
settings_action_button :: proc(id: clay.ElementId, glyph: Icon, enabled, focused: bool) {
	hovered := enabled && !focused && settings.picker == .None && pointer_hovered(id)
	bg :=
		focused ? COLOR_TEXT : (hovered ? COLOR_TRACK : (enabled ? COLOR_CONTROL : COLOR_CONTROL_DIM))
	tint: ^clay.Color = focused ? &TINT_DARK : (enabled ? nil : &TINT_DISABLED)
	size := scaled(view.mobile ? 44 : 40)
	if clay.UI(id)(
	{
		layout = {
			sizing = {width = clay.SizingFixed(size), height = clay.SizingFixed(size)},
			childAlignment = {x = .Center, y = .Center},
		},
		backgroundColor = bg,
		cornerRadius = clay.CornerRadiusAll(size / 2),
	},
	) {
		icon(glyph, 20, tint)
	}
}

@(private = "file")
settings_switch :: proc(id: clay.ElementId, on, enabled: bool) {
	track_w := scaled(view.mobile ? 56 : 52)
	track_h := scaled(view.mobile ? 34 : 30)
	if on {
		knob := track_h - scaled(8)
		if clay.UI(id)(
		{
			layout = {
				sizing = {width = clay.SizingFixed(track_w), height = clay.SizingFixed(track_h)},
				padding = clay.PaddingAll(u16(scaled(4))),
				childAlignment = {x = .Right, y = .Center},
			},
			backgroundColor = COLOR_TEXT,
			cornerRadius = clay.CornerRadiusAll(track_h / 2),
		},
		) {
			if clay.UI()(
			{
				layout = {
					sizing = {width = clay.SizingFixed(knob), height = clay.SizingFixed(knob)},
				},
				backgroundColor = COLOR_BACKGROUND,
				cornerRadius = clay.CornerRadiusAll(knob / 2),
			},
			) {}
		}
		return
	}
	border_w := u16(max(1, int(scaled(2))))
	knob := track_h - scaled(14)
	outline := enabled ? COLOR_MUTED : COLOR_CONTROL
	if clay.UI(id)(
	{
		layout = {
			sizing = {width = clay.SizingFixed(track_w), height = clay.SizingFixed(track_h)},
			padding = clay.PaddingAll(border_w),
		},
		backgroundColor = outline,
		cornerRadius = clay.CornerRadiusAll(track_h / 2),
	},
	) {
		if clay.UI()(
		{
			layout = {
				sizing = {width = clay.SizingGrow({}), height = clay.SizingGrow({})},
				padding = clay.PaddingAll(u16(max(1, int(scaled(5)) - int(border_w)))),
				childAlignment = {x = .Left, y = .Center},
			},
			backgroundColor = COLOR_CONTROL_DIM,
			cornerRadius = clay.CornerRadiusAll(max(0, track_h / 2 - f32(border_w))),
		},
		) {
			if clay.UI()(
			{
				layout = {
					sizing = {width = clay.SizingFixed(knob), height = clay.SizingFixed(knob)},
				},
				backgroundColor = outline,
				cornerRadius = clay.CornerRadiusAll(knob / 2),
			},
			) {}
		}
	}
}

@(private = "file")
settings_picker_layout :: proc() {
	if settings.picker == .None {return}
	modal_scrim()
	portrait := mobile_portrait()
	width := min(scaled(420), safe_width() - scaled(portrait ? 32 : 64))
	radius := scaled(28)
	row_h := scaled(view.mobile ? 56 : 50)
	title: string
	switch settings.picker {
	case .None:
	case .Default_Section:
		title = "Default section"
	case .Default_Quality:
		title = "Default quality"
	case .Default_Speed:
		title = "Default speed"
	case .Speed_Step:
		title = "Speed step"
	case .Min_Speed:
		title = "Min speed"
	case .Max_Speed:
		title = "Max speed"
	}
	if clay.UI(clay.ID("settings-picker"))(
	{
		layout = {
			sizing = {
				width = clay.SizingFixed(width),
				height = clay.SizingFit({max = safe_height() - scaled(48)}),
			},
			layoutDirection = .TopToBottom,
			padding = {spacing(PICKER_FADE), spacing(PICKER_FADE), spacing(PICKER_FADE), 0},
		},
		userData = &POPUP_SHADOW,
		backgroundColor = COLOR_SURFACE,
		cornerRadius = clay.CornerRadiusAll(radius),
		floating = {
			attachTo = .Root,
			attachment = {element = .CenterCenter, parent = .CenterCenter},
			zIndex = 12,
		},
	},
	) {
		if clay.UI()({layout = {padding = padding(12, 12, 4, 0)}}) {
			label(title, .Heading)
		}
		picker_gap := f32(spacing(4))
		picker_fade := spacing(PICKER_FADE)
		picker_peek_h := row_h * 6 + picker_gap * 5 + f32(picker_fade) * 2
		if clay.UI(clay.ID("settings-picker-scroll"))(
		{
			layout = {
				sizing = {
					width = clay.SizingGrow({}),
					height = clay.SizingFit(
						{max = min(picker_peek_h, safe_height() - scaled(120))},
					),
				},
				layoutDirection = .TopToBottom,
				padding = {0, 0, picker_fade, picker_fade},
				childGap = spacing(4),
			},
			clip = {vertical = true, childOffset = clay.GetScrollOffset()},
		},
		) {
			sec_buf: [len(Navigation)]Navigation
			sec_items := visible_default_sections(&sec_buf)
			cur_sec := config_effective_default_section()
			cur_speed_idx := speed_option_index(config_default_speed())
			count := picker_option_count()
			for i in 0 ..< count {
				opt_id := clay.ID("settings-picker-option", u32(i))
				focused := !touch_mode && settings.picker_selected == i
				hovered := !focused && pointer_hovered(opt_id)
				opt_label: string
				active: bool
				switch settings.picker {
				case .None:
				case .Default_Section:
					opt_label = NAV_ITEMS[sec_items[i]].label
					active = sec_items[i] == cur_sec
				case .Default_Quality:
					opt_label = QUALITY_PREFS[Quality_Preference(i)].label
					active = Quality_Preference(i) == app_config.default_quality
				case .Default_Speed:
					opt_label = format_speed(speed_option_value(i))
					active = i == cur_speed_idx
				case .Speed_Step:
					opt_label = SPEED_STEPS[Speed_Step(i)].label
					active = Speed_Step(i) == app_config.speed_step
				case .Min_Speed:
					pct := MIN_SPEED_OPTIONS[i]
					opt_label = format_speed(f64(pct) / 100)
					active = pct == config_min_speed_pct()
				case .Max_Speed:
					pct := MAX_SPEED_OPTIONS[i]
					opt_label = format_speed(f64(pct) / 100)
					active = pct == config_max_speed_pct()
				}
				bg := focused ? COLOR_TEXT : (hovered ? COLOR_HOVER : COLOR_SURFACE)
				fg := focused ? COLOR_BACKGROUND : COLOR_TEXT
				if clay.UI(opt_id)(
				{
					layout = {
						sizing = {width = clay.SizingGrow({}), height = clay.SizingFixed(row_h)},
						padding = padding(16, 16, 0, 0),
						childGap = spacing(14),
						childAlignment = {y = .Center},
					},
					backgroundColor = bg,
					cornerRadius = clay.CornerRadiusAll(row_h / 2),
				},
				) {
					label(opt_label, .Small, fg)
					if active {
						if clay.UI()({layout = {sizing = {width = clay.SizingGrow({})}}}) {}
						icon(.Check, 20, focused ? &TINT_DARK : nil)
					}
				}
			}
		}
	}
}

@(private = "file")
settings_active_pane :: proc() {
	if clay.UI(clay.ID("settings-scroll"))(
	{
		layout = {
			sizing = {width = clay.SizingGrow({}), height = clay.SizingGrow({})},
			layoutDirection = .TopToBottom,
			padding = {0, 0, 0, spacing(mobile_portrait() ? 16 : 32)},
			childGap = spacing(10),
		},
		clip = {vertical = true, childOffset = clay.GetScrollOffset()},
	},
	) {
		if settings.category == .Sections && view.mobile {
			if clay.UI()(
			{
				layout = {
					sizing = {width = clay.SizingGrow({})},
					padding = padding(10, 10, 0, 2),
					childAlignment = {y = .Center},
				},
			},
			) {
				limit_text := fmt.bprintf(
					settings.limit_buf[:],
					"%d of %d feed tabs",
					config_visible_feed_section_count(),
					MOBILE_MAX_SECTIONS,
				)
				label(limit_text, .Caption, COLOR_MUTED)
			}
		}

		// Material Design 3 segmented tonal card group.
		if clay.UI()(
		{
			layout = {
				sizing = {width = clay.SizingGrow({})},
				layoutDirection = .TopToBottom,
				childGap = spacing(3),
			},
		},
		) {
			switch settings.category {
			case .Playback:
				settings_option_row(
					0,
					"Default section",
					"Screen opened on launch",
					NAV_ITEMS[config_effective_default_section()].label,
					m3_card_corners(true, false),
				)
				settings_option_row(
					1,
					"Default quality",
					"Preferred stream resolution",
					QUALITY_PREFS[app_config.default_quality].label,
					m3_card_corners(false, false),
				)
				settings_option_row(
					2,
					"Default speed",
					"Playback speed when a video starts",
					format_speed(config_default_speed()),
					m3_card_corners(false, false),
				)
				settings_option_row(
					3,
					"Speed step",
					"Increment for speed menu and keys",
					SPEED_STEPS[app_config.speed_step].label,
					m3_card_corners(false, false),
				)
				settings_option_row(
					4,
					"Min speed",
					"Lowest speed in the player menu",
					format_speed(f64(config_min_speed_pct()) / 100),
					m3_card_corners(false, false),
				)
				settings_option_row(
					5,
					"Max speed",
					"Highest speed in the player menu",
					format_speed(f64(config_max_speed_pct()) / 100),
					m3_card_corners(false, true),
				)
			case .Sections:
				for section, i in app_config.sections {
					sid := u32(section.id)
					row_id := clay.ID("settings-section", sid)
					row_focused :=
						!touch_mode &&
						settings.picker == .None &&
						settings.in_content &&
						settings.selected == i
					hovered := !row_focused && pointer_hovered(row_id)
					item := NAV_ITEMS[section.id]
					if clay.UI(row_id)(
					{
						layout = {
							sizing = {
								width = clay.SizingGrow({}),
								height = clay.SizingFixed(scaled(view.mobile ? 72 : 64)),
							},
							padding = padding(20, 18, 6, 6),
							childGap = spacing(12),
							childAlignment = {y = .Center},
						},
						backgroundColor = row_focused || hovered ? COLOR_HOVER : COLOR_SURFACE,
						cornerRadius = m3_card_corners(i == 0, i + 1 == len(app_config.sections)),
						transition = {
							handler = clay.EaseOut,
							duration = instant_animations ? 0 : 0.22,
							properties = {.Y},
							interactionHandling = .AllowInteractionsWhileTransitioningPosition,
						},
					},
					) {
						icon(item.icon, 24, section.visible ? nil : &TINT_MUTED)
						if clay.UI()({layout = {sizing = {width = clay.SizingGrow({})}}}) {
							label(item.label, .Small, section.visible ? COLOR_TEXT : COLOR_MUTED)
						}
						settings_action_button(
							clay.ID("settings-up", sid),
							.Chevron_Up,
							i > 0,
							row_focused && settings.section_col == .Move_Up,
						)
						settings_action_button(
							clay.ID("settings-down", sid),
							.Chevron_Down,
							i + 1 < len(app_config.sections),
							row_focused && settings.section_col == .Move_Down,
						)
						settings_switch(
							clay.ID("settings-toggle", sid),
							section.visible,
							config_can_show_section(i),
						)
					}
				}
			case .Diagnostics:
				has_log := settings.log_url != ""
				settings_option_row(
					0,
					"Export logs",
					"Upload recent logs for bug reports, expires in 7 days",
					settings.log_uploading ? "Uploading…" : "Upload",
					m3_card_corners(true, !has_log),
				)
				if has_log {
					card_hovered := pointer_hovered(clay.ID("settings-log-card"))
					if clay.UI(clay.ID("settings-log-card"))(
					{
						layout = {
							sizing = {width = clay.SizingGrow({})},
							padding = padding(20, 20, 18, 18),
							childGap = spacing(18),
							childAlignment = {y = .Center},
						},
						backgroundColor = card_hovered ? COLOR_HOVER : COLOR_SURFACE,
						cornerRadius = m3_card_corners(false, true),
					},
					) {
						if settings.log_qr != nil && !mobile_portrait() {
							qr_size := scaled(132)
							if clay.UI()(
							{
								layout = {
									sizing = {
										width = clay.SizingFixed(qr_size + scaled(16)),
										height = clay.SizingFixed(qr_size + scaled(16)),
									},
									childAlignment = {x = .Center, y = .Center},
								},
								backgroundColor = {255, 255, 255, 255},
								cornerRadius = clay.CornerRadiusAll(scaled(14)),
							},
							) {
								if clay.UI()(
								{
									layout = {
										sizing = {
											width = clay.SizingFixed(qr_size),
											height = clay.SizingFixed(qr_size),
										},
									},
									image = {imageData = settings.log_qr},
								},
								) {}
							}
						}
						if clay.UI()(
						{
							layout = {
								sizing = {width = clay.SizingGrow({})},
								layoutDirection = .TopToBottom,
								childGap = spacing(6),
							},
						},
						) {
							label(settings.log_url, .Small, COLOR_TEXT, .Words)
							label(
								mobile_portrait() ? "Copied to clipboard, tap to copy again" : "Scan QR or select to copy link",
								.Caption,
								COLOR_MUTED,
								.Words,
							)
						}
					}
				}
			}
		}
	}
}

settings_layout :: proc() {
	portrait := mobile_portrait()
	if clay.UI(clay.ID("settings-menu"))(
	{
		layout = {
			sizing = {width = clay.SizingGrow({}), height = clay.SizingGrow({})},
			layoutDirection = .TopToBottom,
			childAlignment = {x = portrait ? .Left : .Center},
			padding = padding(portrait ? 16 : 36, portrait ? 16 : 36, portrait ? 16 : 32, 0),
		},
	},
	) {
		if clay.UI()(
		{
			layout = {
				sizing = {
					width = portrait ? clay.SizingGrow({}) : clay.SizingGrow({max = scaled(1080)}),
					height = clay.SizingGrow({}),
				},
				layoutDirection = .TopToBottom,
				childGap = spacing(portrait ? 16 : 22),
			},
		},
		) {
			if portrait && settings.in_content {
				if clay.UI(clay.ID("settings-back"))(
				{
					layout = {
						sizing = {height = clay.SizingFixed(scaled(44))},
						padding = padding(4, 12, 0, 0),
						childGap = spacing(6),
						childAlignment = {y = .Center},
					},
				},
				) {
					label("‹ Settings", .Small, COLOR_MUTED)
				}
				label(SETTINGS_CAT_LABELS[settings.category], .Heading)
				settings_active_pane()
				settings_picker_layout()
				return
			}

			// Header row.
			if clay.UI()(
			{layout = {sizing = {width = clay.SizingGrow({})}, childAlignment = {y = .Center}}},
			) {
				label("Settings", .Heading)
				if clay.UI()({layout = {sizing = {width = clay.SizingGrow({})}}}) {}
				label(SETTINGS_VERSION, .Caption, COLOR_MUTED)
			}

			// Portrait phone root: Material Design 3 segmented drill-down cards.
			if portrait {
				if clay.UI()(
				{
					layout = {
						sizing = {width = clay.SizingGrow({})},
						layoutDirection = .TopToBottom,
						childGap = spacing(3),
					},
				},
				) {
					for cat, i in Settings_Category {
						sub: string
						switch cat {
						case .Playback:
							sub = fmt.bprintf(
								settings.summary_buf[:],
								"%s, %s",
								NAV_ITEMS[config_effective_default_section()].label,
								QUALITY_PREFS[app_config.default_quality].label,
							)
						case .Sections:
							sub = fmt.bprintf(
								settings.limit_buf[:],
								"%d of %d feed tabs",
								config_visible_feed_section_count(),
								MOBILE_MAX_SECTIONS,
							)
						case .Diagnostics:
							sub = "Export logs"
						}
						if clay.UI(clay.ID("settings-cat", u32(cat)))(
						{
							layout = {
								sizing = {
									width = clay.SizingGrow({}),
									height = clay.SizingFixed(scaled(80)),
								},
								padding = padding(20, 20, 12, 12),
								childGap = spacing(16),
								childAlignment = {y = .Center},
							},
							backgroundColor = pointer_hovered(clay.ID("settings-cat", u32(cat))) ? COLOR_HOVER : COLOR_SURFACE,
							cornerRadius = m3_card_corners(
								i == 0,
								i + 1 == len(Settings_Category),
							),
						},
						) {
							icon(SETTINGS_CAT_ICONS[cat], 24, nil)
							if clay.UI()(
							{
								layout = {
									sizing = {width = clay.SizingGrow({})},
									layoutDirection = .TopToBottom,
									childGap = spacing(3),
								},
							},
							) {
								label(SETTINGS_CAT_LABELS[cat], .Small)
								label(sub, .Caption, COLOR_MUTED)
							}
							label("›", .Heading, COLOR_MUTED)
						}
					}
				}
				return
			}

			// Centered split pane (TV / Desktop / Tablet).
			if clay.UI()(
			{
				layout = {
					sizing = {width = clay.SizingGrow({}), height = clay.SizingGrow({})},
					childGap = spacing(28),
				},
			},
			) {
				if clay.UI()(
				{
					layout = {
						sizing = {
							width = clay.SizingFixed(scaled(view.mobile ? 210 : 230)),
							height = clay.SizingGrow({}),
						},
						layoutDirection = .TopToBottom,
						childGap = spacing(6),
					},
				},
				) {
					cat_h := scaled(view.mobile ? 56 : 52)
					for cat in Settings_Category {
						cat_id := clay.ID("settings-cat", u32(cat))
						active := settings.category == cat
						focused :=
							!touch_mode &&
							settings.picker == .None &&
							!settings.in_content &&
							active
						hovered := settings.picker == .None && pointer_hovered(cat_id)
						bg :=
							focused ? COLOR_TEXT : (active || hovered ? COLOR_SURFACE : COLOR_BACKGROUND)
						fg := focused ? COLOR_BACKGROUND : (active ? COLOR_TEXT : COLOR_MUTED)
						ic_tint := focused ? &TINT_DARK : (active ? nil : &TINT_MUTED)
						if clay.UI(cat_id)(
						{
							layout = {
								sizing = {
									width = clay.SizingGrow({}),
									height = clay.SizingFixed(cat_h),
								},
								padding = padding(18, 18, 0, 0),
								childGap = spacing(12),
								childAlignment = {y = .Center},
							},
							backgroundColor = bg,
							cornerRadius = clay.CornerRadiusAll(cat_h / 2),
						},
						) {
							icon(SETTINGS_CAT_ICONS[cat], 22, ic_tint)
							label(SETTINGS_CAT_LABELS[cat], .Small, fg)
						}
					}

				}
				settings_active_pane()
			}
			settings_picker_layout()
		}
	}
}
