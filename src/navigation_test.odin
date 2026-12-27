#+test
package main

import "core:testing"
import sdl "vendor:sdl3"

@(test)
remote_moves_between_rail_and_cards_without_changing_the_selected_card :: proc(t: ^testing.T) {
	old_running := running
	running = true
	old_selected, old_columns := selected, view.grid_columns
	old_focus, old_cursor, old_active := rail_focus, rail_cursor, rail_active
	old_config := app_config
	defer {
		running = old_running
		selected, view.grid_columns = old_selected, old_columns
		rail_focus, rail_cursor, rail_active = old_focus, old_cursor, old_active
		app_config = old_config
	}
	reset_config()
	view.grid_columns = 3
	selected = 4
	rail_focus = false
	rail_active = .Search
	testing.expect(t, !navigation_key(sdl.K_LEFT, nil))
	selected = 3
	testing.expect(t, navigation_key(sdl.K_LEFT, nil))
	testing.expect(t, rail_focus)
	testing.expect_value(t, rail_cursor, .Search)
	navigation_key(sdl.K_DOWN, nil)
	testing.expect_value(t, rail_cursor, .Subscriptions)
	navigation_key(sdl.K_DOWN, nil)
	testing.expect_value(t, rail_cursor, .Channels)
	for _ in 0 ..< 12 {navigation_key(sdl.K_DOWN, nil)}
	testing.expect_value(t, rail_cursor, .Settings)
	for _ in 0 ..< 12 {navigation_key(sdl.K_UP, nil)}
	testing.expect_value(t, rail_cursor, .Account)
	navigation_key(sdl.K_RIGHT, nil)
	testing.expect(t, !rail_focus)
	testing.expect_value(t, selected, 3)
	navigation_key(sdl.K_LEFT, nil)
	testing.expect(t, rail_focus)
	navigation_key(sdl.K_AC_BACK, nil)
	testing.expect(t, running && !rail_focus)
}

@(test)
remote_navigation_respects_reordered_and_hidden_sections :: proc(t: ^testing.T) {
	old_selected, old_columns := selected, view.grid_columns
	old_focus, old_cursor, old_active := rail_focus, rail_cursor, rail_active
	old_config := app_config
	defer {
		selected, view.grid_columns = old_selected, old_columns
		rail_focus, rail_cursor, rail_active = old_focus, old_cursor, old_active
		app_config = old_config
	}
	reset_config()
	// Move Home to the top and hide Search and Subscriptions.
	app_config.sections[0] = {.Home, true}
	app_config.sections[1] = {.Search, false}
	app_config.sections[2] = {.Subscriptions, false}
	app_config.sections[3] = {.Channels, true}
	app_config.sections[4] = {.Watch_Later, false}
	app_config.sections[5] = {.History, false}
	app_config.sections[6] = {.Playlists, false}
	app_config.sections[7] = {.Liked, false}

	view.grid_columns = 3
	selected = 0
	rail_focus = true
	rail_cursor = .Account
	navigation_key(sdl.K_DOWN, nil)
	testing.expect_value(t, rail_cursor, .Home)
	navigation_key(sdl.K_DOWN, nil)
	testing.expect_value(t, rail_cursor, .Channels)
	navigation_key(sdl.K_DOWN, nil)
	testing.expect_value(t, rail_cursor, .Settings)
	navigation_key(sdl.K_DOWN, nil)
	testing.expect_value(t, rail_cursor, .Settings)
}

@(test)
hjkl_navigates_and_space_does_not_select_while_browsing :: proc(t: ^testing.T) {
	old_browsing, old_loaded, old_paused := browsing, loaded, paused
	old_selected, old_columns := selected, view.grid_columns
	old_focus, old_cursor, old_active := rail_focus, rail_cursor, rail_active
	old_search, old_account, old_login := search.editing, auth.menu_open, auth.login_screen
	old_settings, old_card_menu, old_catalog := settings.open, card_menu.open, catalog
	defer {
		browsing, loaded, paused = old_browsing, old_loaded, old_paused
		selected, view.grid_columns = old_selected, old_columns
		rail_focus, rail_cursor, rail_active = old_focus, old_cursor, old_active
		search.editing, auth.menu_open, auth.login_screen = old_search, old_account, old_login
		settings.open, card_menu.open = old_settings, old_card_menu
		delete(catalog.videos)
		catalog = old_catalog
	}
	catalog = {}
	resize(&catalog.videos, 6)
	browsing, loaded, paused = true, false, false
	search.editing, auth.menu_open, auth.login_screen, settings.open, card_menu.open =
		false, false, false, false, false
	rail_focus, rail_cursor, rail_active = false, .Subscriptions, .Subscriptions
	view.grid_columns, selected = 3, 0

	key(sdl.K_L, nil, sdl.KMOD_CTRL)
	testing.expect_value(t, selected, 0)
	key(sdl.K_L)
	testing.expect_value(t, selected, 1)
	key(sdl.K_J)
	testing.expect_value(t, selected, 4)
	key(sdl.K_K)
	testing.expect_value(t, selected, 1)
	key(sdl.K_H)
	testing.expect_value(t, selected, 0)
	key(sdl.K_H)
	testing.expect(t, rail_focus)

	// Space must not activate rail items or cards while browsing.
	rail_cursor = .Settings
	key(sdl.K_SPACE)
	testing.expect(t, !settings.open)

	// Space still toggles pause during playback.
	browsing = false
	key(sdl.K_SPACE)
	testing.expect(t, paused)
}
