package main

import clay "../vendor/clay"
import "core:fmt"
import "core:strings"
import "core:sync/chan"
import sdl "vendor:sdl3"

Settings_State :: struct {
	open:          bool,
	selected:      int,
	focus_pending: bool,
	limit_buf:     [32]u8,
	log_uploading: bool,
	log_url:       string,
	log_qr:        ^sdl.Texture,
}

settings: Settings_State

SETTINGS_FIXED_ROWS :: 2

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
settings_log_row_index :: proc() -> int {
	return SETTINGS_FIXED_ROWS + len(app_config.sections)
}

@(private = "file")
settings_row_count :: proc() -> int {
	return settings_log_row_index() + 1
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
		settings.log_qr = make_qr_texture(renderer, settings.log_url)
	}
	dirty = true
}

open_settings :: proc() {
	auth.menu_open = false
	close_card_menu()
	close_channel_sort()
	settings.open = true
	settings.selected = 0
	settings.focus_pending = true
	dirty = true
}

close_settings :: proc() {
	clear_exported_log()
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
	if code == sdl.K_ESCAPE || code == sdl.K_AC_BACK {
		close_settings()
		return
	}
	count := settings_row_count()
	switch code {
	case sdl.K_UP:
		settings.selected = max(0, settings.selected - 1)
		settings.focus_pending = true
	case sdl.K_DOWN:
		settings.selected = min(count - 1, settings.selected + 1)
		settings.focus_pending = true
	case sdl.K_LEFT, sdl.K_RIGHT:
		delta := code == sdl.K_LEFT ? -1 : 1
		switch settings.selected {
		case 0:
			config_cycle_default_section(delta)
			_ = save_config()
		case 1:
			config_cycle_default_quality(delta)
			_ = save_config()
		case:
			if settings.selected < settings_log_row_index() &&
			   config_move_section(settings.selected - SETTINGS_FIXED_ROWS, delta) {
				settings.selected += delta
				settings.focus_pending = true
				_ = save_config()
			}
		}
	case sdl.K_RETURN, sdl.K_KP_ENTER:
		switch settings.selected {
		case 0:
			config_cycle_default_section(1)
			_ = save_config()
		case 1:
			config_cycle_default_quality(1)
			_ = save_config()
		case:
			if settings.selected == settings_log_row_index() {
				if settings.log_url != "" {
					copy_log_url()
				} else {
					start_log_export()
				}
			} else {
				toggle_section_with_notice(settings.selected - SETTINGS_FIXED_ROWS)
			}
		}
	}
	dirty = true
}

settings_pointer :: proc(activate: bool) {
	if activate && pointer_outside(clay.ID("settings-menu")) {
		close_settings()
		return
	}
	if pointer_hit(clay.ID("settings-close")) {
		if activate {close_settings()}
		return
	}
	if pointer_hit(clay.ID("settings-row", 0)) {
		settings.selected = 0
		if activate {
			config_cycle_default_section(1)
			_ = save_config()
		}
		return
	}
	if pointer_hit(clay.ID("settings-row", 1)) {
		settings.selected = 1
		if activate {
			config_cycle_default_quality(1)
			_ = save_config()
		}
		return
	}
	for _, i in app_config.sections {
		row_index := SETTINGS_FIXED_ROWS + i
		up_id := clay.ID("settings-up", u32(i))
		down_id := clay.ID("settings-down", u32(i))
		if pointer_hit(up_id) {
			settings.selected = row_index
			if activate && config_move_section(i, -1) {
				settings.selected = max(SETTINGS_FIXED_ROWS, row_index - 1)
				_ = save_config()
			}
			return
		}
		if pointer_hit(down_id) {
			settings.selected = row_index
			if activate && config_move_section(i, 1) {
				settings.selected = min(settings_row_count() - 1, row_index + 1)
				_ = save_config()
			}
			return
		}
		if (pointer_hit(clay.ID("settings-toggle", u32(i))) ||
			   pointer_hit(clay.ID("settings-row", u32(row_index)))) &&
		   !press_over(up_id) &&
		   !press_over(down_id) {
			settings.selected = row_index
			if activate {toggle_section_with_notice(i)}
			return
		}
	}
	log_row := settings_log_row_index()
	if pointer_hit(clay.ID("settings-row", u32(log_row))) {
		settings.selected = log_row
		if activate {start_log_export()}
		return
	}
	if settings.log_url != "" && pointer_hit(clay.ID("settings-log-card")) {
		if activate {copy_log_url()}
		return
	}
}

@(private = "file")
settings_option_row :: proc(row_index: u32, title, value, value_id: string) {
	focused := !touch_mode && settings.selected == int(row_index)
	if clay.UI(clay.ID("settings-row", row_index))(
	{
		layout = {
			sizing = {
				width = clay.SizingGrow({}),
				height = clay.SizingFixed(scaled(view.mobile ? 72 : 64)),
			},
			padding = padding(16, 16, 8, 8),
			childGap = spacing(16),
			childAlignment = {y = .Center},
		},
		backgroundColor = focused ? COLOR_HOVER : COLOR_SURFACE,
		cornerRadius = clay.CornerRadiusAll(scaled(12)),
	},
	) {
		label(title, .Small)
		if clay.UI()({layout = {sizing = {width = clay.SizingGrow({})}}}) {}
		if clay.UI(clay.ID(value_id))(
		{
			layout = {padding = padding(14, 14, 6, 6)},
			backgroundColor = focused ? COLOR_TEXT : COLOR_CONTROL,
			cornerRadius = clay.CornerRadiusAll(scaled(8)),
		},
		) {
			label(value, .Small, focused ? COLOR_BACKGROUND : COLOR_TEXT)
		}
	}
}

@(private = "file")
settings_action_button :: proc(id: clay.ElementId, glyph: Icon, enabled: bool) {
	hovered := enabled && pointer_hovered(id)
	bg := hovered ? COLOR_TRACK : (enabled ? COLOR_CONTROL : COLOR_CONTROL_DIM)
	if clay.UI(id)(
	{
		layout = {
			sizing = {
				width = clay.SizingFixed(scaled(view.mobile ? 56 : 44)),
				height = clay.SizingFixed(scaled(view.mobile ? 56 : 44)),
			},
			childAlignment = {x = .Center, y = .Center},
		},
		backgroundColor = bg,
		cornerRadius = clay.CornerRadiusAll(scaled(8)),
	},
	) {
		icon(glyph, 22, enabled ? nil : &TINT_DISABLED)
	}
}

settings_layout :: proc() {
	modal_scrim()
	portrait := mobile_portrait()
	width := min(scaled(760), safe_width() - scaled(portrait ? 24 : 64))
	max_height := safe_height() - scaled(portrait ? 32 : 64)
	radius := scaled(24)
	if clay.UI(clay.ID("settings-menu"))(
	{
		layout = {
			sizing = {
				width = clay.SizingFixed(width),
				height = clay.SizingFit({max = max_height}),
			},
			padding = clay.PaddingAll(1),
		},
		userData = &POPUP_SHADOW,
		backgroundColor = COLOR_BORDER,
		cornerRadius = clay.CornerRadiusAll(radius),
		floating = {
			attachTo = .Root,
			attachment = {element = .CenterCenter, parent = .CenterCenter},
			zIndex = 11,
		},
	},
	) {
		if clay.UI()(
		{
			layout = {
				sizing = {
					width = clay.SizingGrow({}),
					height = clay.SizingFit({max = max_height - 2}),
				},
				layoutDirection = .TopToBottom,
				childGap = spacing(portrait ? 8 : 12),
				padding = clay.PaddingAll(spacing(portrait ? 16 : 24)),
			},
			backgroundColor = COLOR_SURFACE,
			cornerRadius = clay.CornerRadiusAll(max(0, radius - 1)),
		},
		) {
			if clay.UI()(
			{
				layout = {
					sizing = {width = clay.SizingGrow({})},
					childGap = spacing(12),
					childAlignment = {y = .Center},
					padding = padding(12, 6, 4, 8),
				},
			},
			) {
				if clay.UI()(
				{
					layout = {
						sizing = {width = clay.SizingGrow({})},
						layoutDirection = .TopToBottom,
						childGap = spacing(4),
					},
				},
				) {
					label("Settings", .Heading)
					label(
						touch_mode ? "Tap to change or toggle, arrows to reorder" : "Left and right change or reorder, Enter toggles",
						.Caption,
						COLOR_MUTED,
					)
				}
				modal_close_button(clay.ID("settings-close"))
			}
			if clay.UI(clay.ID("settings-scroll"))(
			{
				layout = {
					sizing = {
						width = clay.SizingGrow({}),
						height = clay.SizingFit(
							{max = max(scaled(120), max_height - scaled(136))},
						),
					},
					layoutDirection = .TopToBottom,
					childGap = spacing(8),
				},
				clip = {vertical = true, childOffset = clay.GetScrollOffset()},
			},
			) {
				settings_option_row(
					0,
					"Default section",
					NAV_ITEMS[config_effective_default_section()].label,
					"settings-default-section-value",
				)
				settings_option_row(
					1,
					"Default quality",
					QUALITY_PREFS[app_config.default_quality].label,
					"settings-default-quality-value",
				)
				if clay.UI()(
				{
					layout = {
						sizing = {width = clay.SizingGrow({}), height = clay.SizingFixed(1)},
					},
					backgroundColor = COLOR_HOVER,
				},
				) {}
				if clay.UI()(
				{
					layout = {
						sizing = {width = clay.SizingGrow({})},
						padding = padding(12, 12, 12, 4),
						childAlignment = {y = .Center},
					},
				},
				) {
					label("Sections", .Caption, COLOR_MUTED)
					if view.mobile {
						if clay.UI()({layout = {sizing = {width = clay.SizingGrow({})}}}) {}
						limit_text := fmt.bprintf(
							settings.limit_buf[:],
							"%d of %d feed tabs",
							config_visible_feed_section_count(),
							MOBILE_MAX_SECTIONS,
						)
						label(limit_text, .Caption, COLOR_MUTED)
					}
				}
				for section, i in app_config.sections {
					row_index := SETTINGS_FIXED_ROWS + i
					focused := !touch_mode && settings.selected == row_index
					item := NAV_ITEMS[section.id]
					if clay.UI(clay.ID("settings-row", u32(row_index)))(
					{
						layout = {
							sizing = {
								width = clay.SizingGrow({}),
								height = clay.SizingFixed(scaled(view.mobile ? 72 : 64)),
							},
							padding = padding(16, 12, 6, 6),
							childGap = spacing(12),
							childAlignment = {y = .Center},
						},
						backgroundColor = focused ? COLOR_HOVER : COLOR_SURFACE,
						cornerRadius = clay.CornerRadiusAll(scaled(12)),
					},
					) {
						icon(item.icon, 26, section.visible ? nil : &TINT_MUTED)
						if clay.UI()({layout = {sizing = {width = clay.SizingGrow({})}}}) {
							label(item.label, .Small, section.visible ? COLOR_TEXT : COLOR_MUTED)
						}
						settings_action_button(clay.ID("settings-up", u32(i)), .Chevron_Up, i > 0)
						settings_action_button(
							clay.ID("settings-down", u32(i)),
							.Chevron_Down,
							i + 1 < len(app_config.sections),
						)
						toggle_id := clay.ID("settings-toggle", u32(i))
						can_show := config_can_show_section(i)
						toggle_hover := can_show && pointer_hovered(toggle_id)
						toggle_tint :=
							section.visible ? nil : (can_show ? &TINT_MUTED : &TINT_DISABLED)
						toggle_color :=
							section.visible ? COLOR_TEXT : (can_show ? COLOR_MUTED : COLOR_TRACK)
						if clay.UI(toggle_id)(
						{
							layout = {
								sizing = {
									width = clay.SizingFixed(scaled(view.mobile ? 136 : 128)),
									height = clay.SizingFixed(scaled(view.mobile ? 56 : 44)),
								},
								padding = padding(12, 12, 0, 0),
								childGap = spacing(8),
								childAlignment = {x = .Center, y = .Center},
							},
							backgroundColor = toggle_hover ? COLOR_TRACK : (section.visible ? COLOR_CONTROL : COLOR_CONTROL_DIM),
							cornerRadius = clay.CornerRadiusAll(scaled(8)),
						},
						) {
							icon(section.visible ? .Show : .Hide, 20, toggle_tint)
							label(section.visible ? "Shown" : "Hidden", .Caption, toggle_color)
						}
					}
				}
				if clay.UI()(
				{
					layout = {
						sizing = {width = clay.SizingGrow({}), height = clay.SizingFixed(1)},
					},
					backgroundColor = COLOR_HOVER,
				},
				) {}
				settings_option_row(
					u32(settings_log_row_index()),
					"Export logs",
					settings.log_uploading ? "Uploading…" : "Upload",
					"settings-export-logs-value",
				)
				if settings.log_url != "" {
					card_hovered := pointer_hovered(clay.ID("settings-log-card"))
					if clay.UI(clay.ID("settings-log-card"))(
					{
						layout = {
							sizing = {width = clay.SizingGrow({})},
							padding = padding(16, 16, 12, 12),
							childGap = spacing(16),
							childAlignment = {y = .Center},
						},
						backgroundColor = card_hovered ? COLOR_HOVER : COLOR_CONTROL,
						cornerRadius = clay.CornerRadiusAll(scaled(12)),
					},
					) {
						if settings.log_qr != nil {
							qr_size := scaled(112)
							if clay.UI()(
							{
								layout = {
									sizing = {
										width = clay.SizingFixed(qr_size + scaled(12)),
										height = clay.SizingFixed(qr_size + scaled(12)),
									},
									childAlignment = {x = .Center, y = .Center},
								},
								backgroundColor = COLOR_TEXT,
								cornerRadius = clay.CornerRadiusAll(scaled(8)),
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
								childGap = spacing(4),
							},
						},
						) {
							label(settings.log_url, .Small, COLOR_TEXT)
							label(
								"Scan QR or select to copy link, expires in 7 days",
								.Caption,
								COLOR_MUTED,
							)
						}
					}
				}
			}
		}
	}
}
