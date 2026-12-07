#+test
package main

import "core:testing"
import sdl "vendor:sdl3"

@(test)
remote_moves_between_rail_and_cards_without_changing_the_selected_card :: proc(t: ^testing.T) {
	old_running := running
	running = true
	old_selected, old_columns := selected, grid_columns
	old_focus, old_cursor, old_active := rail_focus, rail_cursor, rail_active
	old_config := app_config
	defer {
		running = old_running
		selected, grid_columns = old_selected, old_columns
		rail_focus, rail_cursor, rail_active = old_focus, old_cursor, old_active
		app_config = old_config
	}
	reset_config()
	grid_columns = 3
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
	old_selected, old_columns := selected, grid_columns
	old_focus, old_cursor, old_active := rail_focus, rail_cursor, rail_active
	old_config := app_config
	defer {
		selected, grid_columns = old_selected, old_columns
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

	grid_columns = 3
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
