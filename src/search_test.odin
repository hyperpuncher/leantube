#+test
package main

import "./model"
import "core:os"
import "core:strings"
import "core:sync/chan"
import "core:testing"
import sdl "vendor:sdl3"

@(test)
search_input_replaces_the_old_query_and_back_cancels_editing :: proc(t: ^testing.T) {
	catalog.query = strings.clone("old query")
	defer {model.catalog_destroy(&catalog); close_search(); clear_recent_searches()}
	edit_search(nil)
	oversized := make([]u8, 513)
	defer delete(oversized)
	append_search_text(string(oversized))
	testing.expect_value(t, strings.to_string(search.text), "old query")
	append_search_text("café")
	testing.expect_value(t, strings.to_string(search.text), "café")
	search_key(sdl.K_AC_BACK, nil)
	testing.expect(t, !search.editing)
	testing.expect_value(t, catalog.query, "old query")
	saved_browsing := browsing
	browsing = true
	defer {browsing = saved_browsing}
	key(sdl.K_K, nil, sdl.KMOD_CTRL)
	testing.expect(t, search.editing)
	key(sdl.K_K, nil, sdl.KMOD_CTRL)
	testing.expect(t, !search.editing)
	edit_search(nil)
	full := strings.repeat("é", 256)
	defer delete(full)
	append_search_text(full)
	append_search_text("x")
	testing.expect_value(t, strings.to_string(search.text), full)

	// Clear button resets query without closing search; Down moves into recent chips.
	clear_search_input()
	testing.expect(t, search.editing)
	testing.expect_value(t, strings.to_string(search.text), "")
	old_state := search.state_directory
	dir := "/tmp/leantube-recent-search-test"
	path := "/tmp/leantube-recent-search-test/search.recent.json"
	_ = os.remove(path)
	search.state_directory = dir
	defer {
		_ = os.remove(path)
		_ = os.remove(dir)
		search.state_directory = old_state
	}
	record_recent_search("First")
	record_recent_search("Second")
	record_recent_search("first")
	testing.expect_value(t, len(search.recent), 2)
	testing.expect_value(t, search.recent[0], "first")
	testing.expect(t, save_recent_searches())
	clear_recent_searches()
	testing.expect(t, load_recent_searches())
	testing.expect_value(t, len(search.recent), 2)
	testing.expect_value(t, search.recent[0], "first")
	testing.expect_value(t, search.recent[1], "Second")
	search_key(sdl.K_DOWN, nil)
	testing.expect_value(t, search.chip_focus, 0)
	search_key(sdl.K_RIGHT, nil)
	testing.expect_value(t, search.chip_focus, 1)
	search_key(sdl.K_UP, nil)
	testing.expect_value(t, search.chip_focus, -1)
}

@(test)
stale_search_results_do_not_replace_the_page :: proc(t: ^testing.T) {
	defer {stop_network(); model.catalog_destroy(&catalog); page = 0}
	network_results, _ = chan.create(chan.Chan(Network_Result), 1, context.allocator)
	page = 2
	catalog.query = strings.clone("current")
	stale := Network_Result {
		kind = .Catalog,
		page = 1,
		catalog = {query = strings.clone("stale")},
	}
	chan.send(network_results, stale)
	poll_network(nil)
	testing.expect_value(t, catalog.query, "current")
}
