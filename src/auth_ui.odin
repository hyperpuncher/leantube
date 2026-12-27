package main

import clay "../vendor/clay"
import qr "../vendor/qr"
import "core:fmt"
import "core:strings"
import "core:unicode/utf8"
import sdl "vendor:sdl3"

account_initial :: proc() -> string {
	token := current_auth()
	if token == nil {return "?"}
	return account_initial_name(token.name)
}

close_account_avatars :: proc() {
	for texture in auth.avatars {if texture != nil {sdl.DestroyTexture(texture)}}
	auth.avatars = {}
}

set_account_avatar :: proc(renderer: ^sdl.Renderer, surface: ^sdl.Surface, url: string) {
	if surface == nil || url == "" {return}
	// Match by URL, not the active account or an index saved before sign-out.
	for token, i in auth.accounts {
		if token.avatar_url != url {continue}
		texture := upload_surface(renderer, surface)
		if texture == nil {continue}
		if previous := auth.avatars[i]; previous != nil {sdl.DestroyTexture(previous)}
		auth.avatars[i] = texture
	}
}

start_login :: proc(add := false) {
	if auth.login_screen || (auth.signed_in && !add) {return}
	auth.login_add_account = add
	auth.login_retry_selected = false
	auth.login_screen = true
	auth.login_waiting = true
	auth.login_next_poll = 0
	delete(auth.login_message)
	auth.login_message = strings.clone("Getting your sign-in code…")
	dirty = true
	if !submit_network({kind = .Login_Start}) {
		auth.login_waiting = false
		delete(auth.login_message)
		auth.login_message = strings.clone("Could not get a sign-in code. Try again.")
	}
}

poll_login_tick :: proc() {
	if !auth.login_screen || auth.login_waiting || auth.login_next_poll == 0 {return}
	if sdl.GetTicks() < auth.login_next_poll {return}
	auth.login_waiting = true
	if !submit_network({kind = .Login_Poll}) {
		auth.login_waiting = false
		auth.login_next_poll = sdl.GetTicks() + auth.login_interval_ms
	}
}

open_login_screen :: proc(code, url: string, interval: int) {
	auth.login_screen = true
	auth.login_waiting = false
	delete(auth.login_code); auth.login_code = strings.clone(code)
	delete(auth.login_url); auth.login_url = strings.clone(url)
	auth.login_interval_ms = u64(max(interval, 1)) * 1000
	auth.login_next_poll = sdl.GetTicks() + auth.login_interval_ms
	delete(auth.login_message)
	auth.login_message = strings.clone("Waiting for approval…")
	if auth.login_qr != nil {sdl.DestroyTexture(auth.login_qr); auth.login_qr = nil}
	dirty = true
}

close_login_screen :: proc() {
	if auth.login_qr != nil {sdl.DestroyTexture(auth.login_qr); auth.login_qr = nil}
	delete(auth.login_code); auth.login_code = ""
	delete(auth.login_url); auth.login_url = ""
	delete(auth.login_message); auth.login_message = ""
	auth.login_screen = false
	auth.login_waiting = false
	auth.login_next_poll = 0
	dirty = true
}

use_current_account :: proc() {
	clear_browse_history()
	auth.menu_open = false
	token := current_auth()
	auth.signed_in = token != nil
	auth.revision += 1
	_ = submit_network(
		{
			kind = .Use_Account,
			account = auth.revision,
			auth_token = auth.signed_in ? clone_auth_token(token^) : Auth_Token{},
		},
	)
	for saved, i in auth.accounts {
		if i == auth.active || saved.avatar_url == "" || auth.avatars[i] != nil {continue}
		_ = submit_network({kind = .Account_Avatar, text = strings.clone(saved.avatar_url)})
	}
	dirty = true
}

sign_out :: proc() {
	close_account_avatars()
	clear_auth()
	use_current_account()
	if !auth.signed_in {
		start_login()
		return
	}
	reload_feed()
}

activate_account :: proc(index: int) {
	if index < 0 || index >= len(auth.accounts) {return}
	auth.active = index
	use_current_account()
	_ = save_auth()
	reload_feed()
	if rail_active == .Subscriptions && browse_id == NAV_ITEMS[.Subscriptions].browse_id {
		default_subs_fallback = true
	}
}

account_initial_name :: proc(name: string) -> string {
	if name == "" {return "Y"}
	_, size := utf8.decode_rune_in_string(name)
	return name[:size]
}

ensure_login_qr :: proc(renderer: ^sdl.Renderer) -> bool {
	if auth.login_qr != nil {return true}
	if auth.login_code == "" || auth.login_url == "" {return false}
	payload := fmt.tprintf(
		strings.contains(auth.login_url, "?") ? "%s&user_code=%s" : "%s?user_code=%s",
		auth.login_url,
		auth.login_code,
	)
	code, temp: [qr.BUFFER_LEN_MAX]u8
	if !qr.encode_text(payload, temp[:], code[:], .Medium) {return false}
	// Store one pixel per module. SDL scales the QR with nearest sampling.
	modules := qr.pixel_dimension(code[:])
	pixels := make([][4]u8, modules * modules, context.temp_allocator)
	qr.write_rgba(code[:], pixels)
	surface := sdl.CreateSurfaceFrom(
		i32(modules),
		i32(modules),
		.RGBA32,
		raw_data(pixels),
		i32(modules * 4),
	)
	if surface == nil {return false}
	defer sdl.DestroySurface(surface)
	auth.login_qr = sdl.CreateTextureFromSurface(renderer, surface)
	if auth.login_qr == nil {return false}
	_ = sdl.SetTextureScaleMode(auth.login_qr, .NEAREST)
	return true
}

// Back and the secondary action return to search for a signed-out user.
leave_login :: proc(window: ^sdl.Window) {
	close_login_screen()
	if !auth.signed_in {edit_search(window)}
}

login_failed :: proc() -> bool {
	return !auth.login_waiting && auth.login_next_poll == 0
}

retry_login :: proc() {
	add := auth.login_add_account
	close_login_screen()
	start_login(add)
}

login_layout :: proc() {
	portrait := mobile_portrait()
	pad := u16(portrait ? 20 : 48)
	width := min(scaled(1200), safe_width() - scaled(portrait ? 40 : 128))
	stacked := view.width < scaled(1000)
	qr_size := scaled(stacked ? 256 : 400)
	if clay.UI(clay.ID("login-root"))(
	{
		layout = {
			sizing = {width = clay.SizingGrow({}), height = clay.SizingGrow({})},
			childAlignment = {x = .Center, y = .Center},
			padding = safe_padding(pad, pad, pad, pad),
		},
	},
	) {
		if clay.UI(clay.ID("login-content"))(
		{
			layout = {
				sizing = {width = clay.SizingFixed(width)},
				layoutDirection = stacked ? .TopToBottom : .LeftToRight,
				childGap = spacing(stacked ? 32 : 96),
				childAlignment = {x = .Center, y = .Center},
			},
		},
		) {
			if clay.UI(clay.ID("login-instructions"))(
			{
				layout = {
					sizing = {width = clay.SizingGrow({})},
					layoutDirection = .TopToBottom,
					childGap = spacing(stacked ? 16 : 24),
				},
			},
			) {
				label(
					auth.login_add_account ? "Add your account" : "Sign in to YouTube",
					.Title,
					wrap = .Words,
				)
				label(
					"Your subscriptions and saved videos, ready to watch.",
					.Small,
					COLOR_MUTED,
					.Words,
				)
				if clay.UI()(
				{
					layout = {
						sizing = {width = clay.SizingGrow({})},
						layoutDirection = .TopToBottom,
						childGap = spacing(12),
						padding = padding(0, 0, 12, 12),
					},
				},
				) {
					label("Scan the QR code with your phone.", .Body, wrap = .Words)
					label("Or open the link and enter this code:", .Small, COLOR_MUTED, .Words)
					label("google.com/device", .Body)
					if clay.UI(clay.ID("login-code"))(
					{
						layout = {
							sizing = {height = clay.SizingFixed(scaled(64))},
							padding = clay.PaddingAll(1),
						},
						backgroundColor = auth.login_code != "" ? COLOR_BORDER : clay.Color{},
						cornerRadius = clay.CornerRadiusAll(scaled(14)),
					},
					) {
						if auth.login_code != "" {
							if clay.UI()(
							{
								layout = {
									sizing = {height = clay.SizingGrow({})},
									padding = padding(20, 20, 0, 0),
									childAlignment = {x = .Center, y = .Center},
								},
								backgroundColor = COLOR_SURFACE,
								cornerRadius = clay.CornerRadiusAll(max(0, scaled(14) - 1)),
							},
							) {label(auth.login_code, .Heading)}
						}
					}
				}
				if clay.UI()(
				{
					layout = {
						layoutDirection = .TopToBottom,
						childGap = spacing(12),
						sizing = {width = clay.SizingGrow({})},
					},
				},
				) {
					login_action(
						"login-search",
						auth.signed_in ? "Cancel" : "Search without signing in",
						!auth.login_retry_selected,
					)
					if login_failed() {
						login_action("login-retry", "Try again", auth.login_retry_selected)
					}
				}
				if !touch_mode {
					label(
						auth.signed_in ? "Press Back to cancel" : "Press Back to search without an account",
						.Caption,
						COLOR_MUTED,
					)
				}
			}
			if clay.UI(clay.ID("login-scan"))(
			{
				layout = {
					sizing = {width = clay.SizingFixed(qr_size)},
					layoutDirection = .TopToBottom,
					childGap = spacing(24),
					childAlignment = {x = .Center},
				},
			},
			) {
				if clay.UI(clay.ID("login-qr-frame"))(
				{
					layout = {
						sizing = {
							width = clay.SizingFixed(qr_size),
							height = clay.SizingFixed(qr_size),
						},
						childAlignment = {x = .Center, y = .Center},
						padding = clay.PaddingAll(spacing(16)),
					},
					backgroundColor = auth.login_qr != nil ? clay.Color{255, 255, 255, 255} : COLOR_SURFACE,
					cornerRadius = clay.CornerRadiusAll(scaled(24)),
				},
				) {
					if auth.login_qr != nil {
						if clay.UI(clay.ID("login-qr"))(
						{
							layout = {
								sizing = {
									width = clay.SizingFixed(qr_size - scaled(32)),
									height = clay.SizingFixed(qr_size - scaled(32)),
								},
							},
							image = {imageData = rawptr(auth.login_qr)},
						},
						) {}
					} else if !login_failed() {
						icon(.Spinner)
					} else {icon(.Account, 64)}
				}
				if clay.UI(clay.ID("login-status"))(
				{
					layout = {
						sizing = {
							width = clay.SizingGrow({}),
							height = clay.SizingFixed(scaled(64)),
						},
						childAlignment = {x = .Center, y = .Top},
						childGap = spacing(12),
					},
				},
				) {
					if auth.login_code != "" && !login_failed() {icon(.Spinner, 24)}
					label(auth.login_message, .Caption, COLOR_MUTED, .Words)
				}
			}
		}
	}
}

login_action :: proc(id, text: string, selected: bool) {
	active := (!touch_mode && selected) || pointer_hovered(clay.ID(id))
	if clay.UI(clay.ID(id))(
	{
		layout = {
			sizing = {height = clay.SizingFixed(scaled(64))},
			padding = padding(24, 24, 0, 0),
			childAlignment = {x = .Center, y = .Center},
		},
		backgroundColor = active ? COLOR_TEXT : COLOR_SURFACE,
		cornerRadius = clay.CornerRadiusAll(scaled(32)),
	},
	) {label(text, .Small, active ? COLOR_BACKGROUND : COLOR_TEXT)}
}

account_button :: proc(compact: bool = false, size: f32 = 56) {
	color := pointer_hovered(clay.ID("account")) ? COLOR_HOVER : COLOR_SURFACE
	diameter := scaled(size)
	radius := diameter / 2
	width := auth.signed_in || compact ? diameter : scaled(168)
	if clay.UI(clay.ID("account"))(
	{
		layout = {
			sizing = {width = clay.SizingFixed(width), height = clay.SizingFixed(diameter)},
			childAlignment = {x = .Center, y = .Center},
		},
		backgroundColor = auth.signed_in ? clay.Color{} : color,
		cornerRadius = clay.CornerRadiusAll(radius),
	},
	) {
		if auth.signed_in {
			avatar := current_auth() != nil ? auth.avatars[auth.active] : nil
			if avatar != nil {
				if clay.UI(clay.ID("account-avatar"))(
				{
					layout = {
						sizing = {
							width = clay.SizingFixed(diameter),
							height = clay.SizingFixed(diameter),
						},
					},
					image = {imageData = rawptr(avatar)},
					cornerRadius = clay.CornerRadiusAll(radius),
				},
				) {}
			} else {
				if clay.UI(clay.ID("account-initial"))(
				{
					layout = {
						sizing = {
							width = clay.SizingFixed(diameter),
							height = clay.SizingFixed(diameter),
						},
						childAlignment = {x = .Center, y = .Center},
					},
					backgroundColor = COLOR_PANEL,
					cornerRadius = clay.CornerRadiusAll(radius),
				},
				) {label(account_initial(), .Body)}
			}
		} else if compact {
			icon(.Account, 32 * (size / 56))
		} else {
			label("Sign in", .Small)
		}
	}
}

account_menu_layout :: proc() {
	modal_scrim()
	width := min(scaled(640), safe_width() - scaled(mobile_portrait() ? 32 : 64))
	radius := scaled(24)
	if clay.UI(clay.ID("account-menu"))(
	{
		layout = {sizing = {width = clay.SizingFixed(width)}, padding = clay.PaddingAll(1)},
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
				sizing = {width = clay.SizingGrow({})},
				layoutDirection = .TopToBottom,
				childGap = spacing(8),
				padding = clay.PaddingAll(spacing(24)),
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
					padding = padding(12, 4, 4, 12),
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
					label("Accounts", .Heading)
					label("Choose a YouTube account", .Caption, COLOR_MUTED)
				}
				modal_close_button(clay.ID("account-close"))
			}
			for token, i in auth.accounts {
				selected := i == auth.active
				avatar := auth.avatars[i]
				if clay.UI(clay.ID("account-row", u32(i)))(
				{
					layout = {
						sizing = {
							width = clay.SizingGrow({}),
							height = clay.SizingFixed(scaled(88)),
						},
						childGap = spacing(16),
						childAlignment = {y = .Center},
						padding = clay.PaddingAll(spacing(12)),
					},
					backgroundColor = ((!touch_mode && auth.menu_selected == i) || pointer_hovered(clay.ID("account-row", u32(i)))) ? COLOR_HOVER : COLOR_SURFACE,
					cornerRadius = clay.CornerRadiusAll(scaled(10)),
				},
				) {
					if clay.UI()(
					{
						layout = {
							sizing = {
								width = clay.SizingFixed(scaled(64)),
								height = clay.SizingFixed(scaled(64)),
							},
							childAlignment = {x = .Center, y = .Center},
						},
						backgroundColor = avatar != nil ? clay.Color{} : COLOR_BACKGROUND,
						image = {imageData = rawptr(avatar)},
						cornerRadius = clay.CornerRadiusAll(scaled(32)),
					},
					) {
						if avatar == nil {
							label(account_initial_name(token.name), .Small)
						}
					}
					if clay.UI()(
					{
						layout = {
							sizing = {
								width = clay.SizingGrow({}),
								height = clay.SizingFixed(scaled(64)),
							},
							childAlignment = {y = .Center},
						},
						clip = {horizontal = true, vertical = true},
					},
					) {label(token.name == "" ? "YouTube" : token.name, .Body)}
					if selected {
						if clay.UI()(
						{
							layout = {padding = padding(12, 12, 6, 6)},
							backgroundColor = COLOR_CONTROL,
							cornerRadius = clay.CornerRadiusAll(scaled(8)),
						},
						) {label("Active", .Caption, COLOR_MUTED)}
					}
				}
			}
			if clay.UI()(
			{
				layout = {sizing = {width = clay.SizingGrow({}), height = clay.SizingFixed(1)}},
				backgroundColor = COLOR_HOVER,
			},
			) {}
			if len(auth.accounts) < MAX_ACCOUNTS {
				if clay.UI(clay.ID("add-account"))(
				{
					layout = {
						sizing = {
							width = clay.SizingGrow({}),
							height = clay.SizingFixed(scaled(64)),
						},
						childAlignment = {y = .Center},
						padding = padding(16, 16, 8, 8),
					},
					backgroundColor = ((!touch_mode && auth.menu_selected == len(auth.accounts)) || pointer_hovered(clay.ID("add-account"))) ? COLOR_HOVER : COLOR_SURFACE,
					cornerRadius = clay.CornerRadiusAll(scaled(10)),
				},
				) {label("Add account", .Small)}
			}
			if clay.UI(clay.ID("sign-out"))(
			{
				layout = {
					sizing = {width = clay.SizingGrow({}), height = clay.SizingFixed(scaled(64))},
					childAlignment = {y = .Center},
					padding = padding(16, 16, 8, 8),
				},
				backgroundColor = ((!touch_mode && auth.menu_selected == len(auth.accounts) + int(len(auth.accounts) < MAX_ACCOUNTS)) || pointer_hovered(clay.ID("sign-out"))) ? COLOR_HOVER : COLOR_SURFACE,
				cornerRadius = clay.CornerRadiusAll(scaled(10)),
			},
			) {label("Sign out", .Small, COLOR_MUTED)}
		}
	}
}

// Account and sign-in replies are not tied to a feed page.
apply_auth_result :: proc(renderer: ^sdl.Renderer, result: ^Network_Result) {
	#partial switch result.kind {
	case .Account_Avatar:
		set_account_avatar(renderer, result.surface, result.image_source)
		dirty = true
	case .Account:
		if result.account != auth.revision {return}
		if token := current_auth(); token != nil {
			free_auth_token(token)
			token^ = result.auth_token
			result.auth_token = {}
			_ = save_auth()
			set_account_avatar(renderer, result.surface, token.avatar_url)
		}
		dirty = true
	case .Login_Code:
		if !auth.login_screen {return}
		open_login_screen(result.login_code, result.login_url, result.login_interval)
	case .Login_Waiting:
		if !auth.login_screen {return}
		auth.login_waiting = false
		auth.login_interval_ms = u64(max(result.login_interval, 1)) * 1000
		auth.login_next_poll = sdl.GetTicks() + auth.login_interval_ms
		dirty = true
	case .Login_Authorized:
		if !auth.login_screen {return}
		auth.login_waiting = false
		if len(auth.accounts) < MAX_ACCOUNTS {
			append(&auth.accounts, result.auth_token)
			result.auth_token = {}
			auth.active = len(auth.accounts) - 1
			_ = save_auth()
		}
		use_current_account()
		auth.login_add_account = false
		close_login_screen()
		start_default_section()
		dirty = true
	case .Login_Error:
		if !auth.login_screen {return}
		auth.login_waiting = false
		auth.login_next_poll = 0
		delete(auth.login_code); auth.login_code = ""
		if auth.login_qr != nil {sdl.DestroyTexture(auth.login_qr); auth.login_qr = nil}
		if result.login_message != "" {
			delete(auth.login_message)
			auth.login_message = strings.clone(result.login_message)
		}
		dirty = true
	}
}
