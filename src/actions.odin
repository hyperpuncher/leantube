package main

import "./model"
import "core:strings"
import sdl "vendor:sdl3"

key :: proc(code: sdl.Keycode, window: ^sdl.Window = nil, mods: sdl.Keymod = {}) {
	code := code
	if !search.editing &&
	   mods & (sdl.KMOD_CTRL | sdl.KMOD_ALT | sdl.KMOD_GUI) == {} &&
	   (browsing ||
			   player_menu_open() ||
			   card_menu.open ||
			   settings.open ||
			   auth.menu_open ||
			   auth.login_screen) {
		switch code {
		case sdl.K_H:
			code = sdl.K_LEFT
		case sdl.K_J:
			code = sdl.K_DOWN
		case sdl.K_K:
			code = sdl.K_UP
		case sdl.K_L:
			code = sdl.K_RIGHT
		}
	}
	if card_menu.open {card_menu_key(code); return}
	if settings.open {settings_key(code); return}
	if channel_sort_open {_ = channel_key(code); return}
	if auth.menu_open {
		add := len(auth.accounts) < MAX_ACCOUNTS
		last := len(auth.accounts) + int(add)
		switch code {
		case sdl.K_ESCAPE, sdl.K_AC_BACK:
			auth.menu_open = false
		case sdl.K_UP:
			auth.menu_selected = max(0, auth.menu_selected - 1)
		case sdl.K_DOWN:
			auth.menu_selected = min(last, auth.menu_selected + 1)
		case sdl.K_RETURN, sdl.K_KP_ENTER:
			if auth.menu_selected < len(auth.accounts) {
				activate_account(auth.menu_selected)
			} else if add && auth.menu_selected == len(auth.accounts) {
				auth.menu_open = false
				start_login(true)
			} else {
				sign_out()
			}
		}
		dirty = true
		return
	}
	if auth.login_screen {
		count := login_action_count()
		auth.login_selected = clamp(auth.login_selected, 0, count - 1)
		switch code {
		case sdl.K_ESCAPE, sdl.K_AC_BACK:
			leave_login(window)
		case sdl.K_UP:
			auth.login_selected = max(0, auth.login_selected - 1)
		case sdl.K_DOWN:
			auth.login_selected = min(count - 1, auth.login_selected + 1)
		case sdl.K_TAB:
			auth.login_selected = (auth.login_selected + 1) % count
		case sdl.K_RETURN, sdl.K_KP_ENTER:
			browser := login_can_open_browser()
			if browser && auth.login_selected == 0 {
				open_login_browser()
			} else if login_failed() && auth.login_selected == int(browser) + 1 {
				retry_login()
			} else {
				leave_login(window)
			}
		}
		dirty = true
		return
	}
	if browsing && !search.editing {
		if code == sdl.K_AC_BACK && browse_back() {return}
		if code == sdl.K_AC_FORWARD && browse_go_forward() {return}
		if !rail_focus && channel_key(code) {return}
		if navigation_key(code, window) {return}
	}
	if browsing && search_key(code, window, mods) {return}
	if browsing {
		library_focus_pending = true
		library_scroll_animate = true
		switch code {
		case sdl.K_AC_BACK:
			if rail_active == .Playlists && strings.has_prefix(browse_id, "VL") {
				start_browse(NAV_ITEMS[.Playlists].browse_id)
			}
		case sdl.K_RETURN, sdl.K_KP_ENTER:
			open_selected()
		case sdl.K_LEFT:
			selected = model.grid_move(selected, len(catalog.videos), -1, 0, view.grid_columns)
		case sdl.K_RIGHT:
			selected = model.grid_move(selected, len(catalog.videos), 1, 0, view.grid_columns)
		case sdl.K_UP:
			selected = model.grid_move(selected, len(catalog.videos), 0, -1, view.grid_columns)
		case sdl.K_DOWN:
			selected = model.grid_move(selected, len(catalog.videos), 0, 1, view.grid_columns)
		}
	} else {
		player_key(code, window, mods)
		return
	}
	dirty = true
}
