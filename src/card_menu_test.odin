#+test
package main

import "./model"
import "core:strings"
import "core:testing"
import sdl "vendor:sdl3"

@(test)
card_hold_opens_actions_without_also_playing_on_release :: proc(t: ^testing.T) {
	saved_catalog, saved_selected := catalog, selected
	saved_browsing, saved_loaded, saved_paused := browsing, loaded, paused
	saved_rail, saved_search := rail_focus, search.editing
	saved_account, saved_login, saved_page := auth.menu_open, auth.login_screen, page
	saved_timeline := timeline
	catalog = {}
	defer {
		close_card_menu()
		model.catalog_destroy(&catalog)
		catalog, selected = saved_catalog, saved_selected
		browsing, loaded, paused = saved_browsing, saved_loaded, saved_paused
		rail_focus, search.editing = saved_rail, saved_search
		auth.menu_open, auth.login_screen, page = saved_account, saved_login, saved_page
		timeline = saved_timeline
	}
	append(
		&catalog.videos,
		model.Video{id = strings.clone("DN953UW8iJ8"), actions = make([dynamic]model.Card_Action)},
	)
	append(
		&catalog.videos[0].actions,
		model.Card_Action{kind = .Browse, label = strings.clone("Go to channel")},
	)
	browsing, loaded, selected = true, false, 0
	rail_focus, search.editing, auth.menu_open, auth.login_screen = false, false, false, false

	// Repeated OK events must not activate a row in the newly opened popup.
	begin_card_press(false, 1000)
	poll_card_press(1000 + CARD_HOLD_MS - 1)
	testing.expect(t, !card_menu.open && !loaded)
	poll_card_press(1000 + CARD_HOLD_MS)
	testing.expect(t, card_menu.open && !loaded)
	event: sdl.Event
	event.type = .KEY_DOWN
	event.key.key = sdl.K_RETURN
	event.key.repeat = true
	handle_event(nil, event)
	finish_card_press(false, 2000)
	testing.expect(t, card_menu.open && !loaded)
	close_card_menu()

	// A fast pointer click is deferred until release and opens the video once.
	begin_card_press(true, 3000)
	testing.expect(t, !loaded)
	finish_card_press(false, 3010)
	testing.expect(t, card_press.active && !loaded)
	finish_card_press(true, 3100)
	testing.expect(t, loaded && !browsing && !card_menu.open)

	// A release after a page change must not open an unrelated replacement card.
	browsing, loaded = true, false
	begin_card_press(false, 4000)
	page += 1
	finish_card_press(false, 4100)
	testing.expect(t, !loaded && !card_menu.open)

	// If release arrives before the next timer tick, it still counts as a hold.
	begin_card_press(false, 5000)
	finish_card_press(false, 5000 + CARD_HOLD_MS)
	testing.expect(t, card_menu.open && !loaded)
}

@(test)
card_menu_injects_save_and_remove_playlist_actions_when_signed_in :: proc(t: ^testing.T) {
	saved_catalog, saved_selected := catalog, selected
	saved_signed_in, saved_browse := auth.signed_in, browse_id
	catalog = {}
	defer {
		close_card_menu()
		model.catalog_destroy(&catalog)
		delete(browse_id)
		catalog, selected = saved_catalog, saved_selected
		auth.signed_in, browse_id = saved_signed_in, saved_browse
	}
	append(
		&catalog.videos,
		model.Video {
			id = strings.clone("DN953UW8iJ8"),
			watch_later = .Absent,
			actions = make([dynamic]model.Card_Action),
		},
	)
	selected = 0
	auth.signed_in = true
	browse_id = strings.clone("VLPL1234567890")
	open_card_menu()
	testing.expect(t, card_menu.open)
	has_save, has_remove := false, false
	for action in card_menu.actions {
		if action.kind == .Playlists && action.label == "Save to playlist" {has_save = true}
		if action.kind == .Edit_Playlist && action.remove && action.target == "PL1234567890" {
			has_remove = true
		}
	}
	testing.expect(t, has_save)
	testing.expect(t, has_remove)
}
