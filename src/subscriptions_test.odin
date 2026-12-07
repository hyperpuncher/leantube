#+test
package main

import "./model"
import "core:strings"
import "core:sync/chan"
import "core:testing"
import sdl "vendor:sdl3"

@(test)
subscription_sort_keeps_loaded_and_pending_covers_with_their_videos :: proc(t: ^testing.T) {
	output := sdl.CreateSurface(160, 120, .RGBA32)
	if !testing.expect(t, output != nil) {return}
	defer sdl.DestroySurface(output)
	renderer := sdl.CreateSoftwareRenderer(output)
	if !testing.expect(t, renderer != nil) {return}
	defer sdl.DestroyRenderer(renderer)
	network_results, _ = chan.create(chan.Chan(Network_Result), 2, context.allocator)
	defer {
		stop_network(); clear_catalog()
		delete(browse_id); browse_id = ""
		page = 0; selected = 0; search_loading = false
	}
	page = 4
	browse_id = strings.clone("FEsubscriptions")
	first := Network_Result {
		kind = .Catalog,
		page = page,
	}
	append(
		&first.catalog.videos,
		model.Video{id = strings.clone("older"), published_age_s = 900, cover_index = 0},
		model.Video{id = strings.clone("newer"), published_age_s = 100, cover_index = 1},
	)
	chan.send(network_results, first)
	poll_network(renderer)
	testing.expect_value(t, catalog.videos[0].id, "newer")
	testing.expect_value(t, catalog.videos[1].id, "older")
	testing.expect_value(t, selected, 0)

	// The first reply belongs to the second displayed card after sorting.
	chan.send(
		network_results,
		Network_Result {
			kind = .Cover,
			page = page,
			index = 0,
			surface = sdl.CreateSurface(31, 17, .RGBA32),
		},
	)
	poll_network(renderer)
	older_texture := textures[catalog.videos[1].cover_index]
	if !testing.expect(t, older_texture != nil) {return}
	testing.expect(t, textures[catalog.videos[0].cover_index] == nil)

	chan.send(
		network_results,
		Network_Result {
			kind = .Channel_Avatar,
			page = page,
			index = 0,
			surface = sdl.CreateSurface(19, 19, .RGBA32),
		},
	)
	poll_network(renderer)
	older_avatar := card_avatars[catalog.videos[1].cover_index]
	if !testing.expect(t, older_avatar != nil) {return}

	// A newer continuation must keep both images attached and preserve focus.
	selected = 1
	next := Network_Result {
		kind   = .Catalog,
		page   = page,
		append = true,
	}
	append(
		&next.catalog.videos,
		model.Video{id = strings.clone("newest"), published_age_s = 0, cover_index = 2},
	)
	chan.send(network_results, next)
	poll_network(renderer)
	testing.expect_value(t, catalog.videos[0].id, "newest")
	testing.expect_value(t, catalog.videos[1].id, "newer")
	testing.expect_value(t, catalog.videos[2].id, "older")
	testing.expect_value(t, textures[catalog.videos[2].cover_index], older_texture)
	testing.expect_value(t, card_avatars[catalog.videos[2].cover_index], older_avatar)
	testing.expect_value(t, selected, 2)
	testing.expect(
		t,
		textures[catalog.videos[0].cover_index] == nil &&
		textures[catalog.videos[1].cover_index] == nil,
	)

	// A delayed first-page cover and a new-page cover arrive out of order.
	chan.send(
		network_results,
		Network_Result {
			kind = .Cover,
			page = page,
			index = 2,
			surface = sdl.CreateSurface(53, 29, .RGBA32),
		},
	)
	chan.send(
		network_results,
		Network_Result {
			kind = .Cover,
			page = page,
			index = 1,
			surface = sdl.CreateSurface(41, 23, .RGBA32),
		},
	)
	poll_network(renderer)
	for expected, i in ([][2]f32{{53, 29}, {41, 23}, {31, 17}}) {
		width, height: f32
		if !testing.expect(t, textures[catalog.videos[i].cover_index] != nil) {return}
		testing.expect(
			t,
			sdl.GetTextureSize(textures[catalog.videos[i].cover_index], &width, &height),
		)
		testing.expect_value(t, width, expected[0])
		testing.expect_value(t, height, expected[1])
	}
	latest_texture := textures[catalog.videos[0].cover_index]
	chan.send(
		network_results,
		Network_Result {
			kind = .Cover,
			page = page - 1,
			index = 2,
			surface = sdl.CreateSurface(10, 10, .RGBA32),
		},
	)
	chan.send(
		network_results,
		Network_Result {
			kind = .Cover,
			page = page,
			index = 99,
			surface = sdl.CreateSurface(10, 10, .RGBA32),
		},
	)
	poll_network(renderer)
	testing.expect_value(t, textures[catalog.videos[0].cover_index], latest_texture)
	testing.expect_value(t, textures[catalog.videos[2].cover_index], older_texture)
}

@(test)
empty_subscriptions_falls_back_to_home_on_default_startup :: proc(t: ^testing.T) {
	output := sdl.CreateSurface(160, 120, .RGBA32)
	if !testing.expect(t, output != nil) {return}
	defer sdl.DestroySurface(output)
	renderer := sdl.CreateSoftwareRenderer(output)
	if !testing.expect(t, renderer != nil) {return}
	defer sdl.DestroyRenderer(renderer)
	old_active, old_cursor := rail_active, rail_cursor
	old_fallback := default_subs_fallback
	network_requests, _ = chan.create(chan.Chan(Network_Request), 2, context.allocator)
	network_results, _ = chan.create(chan.Chan(Network_Result), 2, context.allocator)
	defer {
		stop_network(); clear_catalog()
		delete(browse_id); browse_id = ""
		page = 0; selected = 0; search_loading = false
		rail_active, rail_cursor = old_active, old_cursor
		default_subs_fallback = old_fallback
	}
	page = 7
	rail_active, rail_cursor = .Subscriptions, .Subscriptions
	browse_id = strings.clone("FEsubscriptions")
	default_subs_fallback = true
	chan.send(network_results, Network_Result{kind = .Catalog, page = page})
	poll_network(renderer)
	testing.expect_value(t, rail_active, .Home)
	testing.expect_value(t, browse_id, "FEwhat_to_watch")
	testing.expect(t, !default_subs_fallback)
	req, ready := chan.try_recv(network_requests)
	testing.expect(t, ready && req.kind == .Browse && req.text == "FEwhat_to_watch")
	free_network_request(&req)

	// Manual browse into empty Subscriptions (without fallback) stays on Subscriptions.
	delete(browse_id)
	browse_id = strings.clone("FEsubscriptions")
	rail_active = .Subscriptions
	default_subs_fallback = false
	page += 1
	chan.send(network_results, Network_Result{kind = .Catalog, page = page})
	poll_network(renderer)
	testing.expect_value(t, rail_active, .Subscriptions)
	testing.expect_value(t, browse_id, "FEsubscriptions")
}

@(test)
channels_sort_a_to_z_and_keep_selection_on_append :: proc(t: ^testing.T) {
	output := sdl.CreateSurface(160, 120, .RGBA32)
	if !testing.expect(t, output != nil) {return}
	defer sdl.DestroySurface(output)
	renderer := sdl.CreateSoftwareRenderer(output)
	if !testing.expect(t, renderer != nil) {return}
	defer sdl.DestroyRenderer(renderer)
	network_results, _ = chan.create(chan.Chan(Network_Result), 2, context.allocator)
	defer {
		stop_network(); clear_catalog()
		delete(browse_id); browse_id = ""
		page = 0; selected = 0; search_loading = false
	}
	page = 9
	browse_id = strings.clone("FEchannels")
	first := Network_Result {
		kind = .Catalog,
		page = page,
	}
	append(
		&first.catalog.videos,
		model.Video {
			browse_id = strings.clone("UCz"),
			title = strings.clone("Zed"),
			cover_index = 0,
		},
		model.Video {
			browse_id = strings.clone("UCb"),
			title = strings.clone("beta"),
			cover_index = 1,
		},
	)
	chan.send(network_results, first)
	poll_network(renderer)
	testing.expect_value(t, catalog.videos[0].title, "beta")
	testing.expect_value(t, catalog.videos[1].title, "Zed")
	selected = 0

	next := Network_Result {
		kind   = .Catalog,
		page   = page,
		append = true,
	}
	append(
		&next.catalog.videos,
		model.Video {
			browse_id = strings.clone("UCa"),
			title = strings.clone("Alpha"),
			cover_index = 2,
		},
	)
	chan.send(network_results, next)
	poll_network(renderer)
	testing.expect_value(t, catalog.videos[0].title, "Alpha")
	testing.expect_value(t, catalog.videos[1].title, "beta")
	testing.expect_value(t, catalog.videos[2].title, "Zed")
	testing.expect_value(t, selected, 1)
}
