#+test
package main

import "./model"
import "core:strings"
import "core:sync/chan"
import "core:testing"
import sdl "vendor:sdl3"

@(test)
search_input_replaces_the_old_query_and_back_cancels_editing :: proc(t: ^testing.T) {
	catalog.query = strings.clone("old query")
	defer {model.catalog_destroy(&catalog); close_search()}
	edit_search(nil)
	oversized := make([]u8, 513)
	defer delete(oversized)
	append_search_text(string(oversized))
	testing.expect_value(t, strings.to_string(search_text), "old query")
	append_search_text("café")
	testing.expect_value(t, strings.to_string(search_text), "café")
	search_key(sdl.K_AC_BACK, nil)
	testing.expect(t, !search_editing)
	testing.expect_value(t, catalog.query, "old query")
	saved_browsing := browsing
	browsing = true
	defer {browsing = saved_browsing}
	key(sdl.K_K, nil, sdl.KMOD_CTRL)
	testing.expect(t, search_editing)
	key(sdl.K_K, nil, sdl.KMOD_CTRL)
	testing.expect(t, !search_editing)
	edit_search(nil)
	full := strings.repeat("é", 256)
	defer delete(full)
	append_search_text(full)
	append_search_text("x")
	testing.expect_value(t, strings.to_string(search_text), full)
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
