#+build linux:default amd64, linux:default arm64
package main

import clay "../vendor/clay"
import "core:strings"
import "core:sync/chan"
import sdl "vendor:sdl3"

check_login_ui :: proc(renderer: ^sdl.Renderer, surface: ^sdl.Surface) {
	// Device codes and replies are fixtures. No real account or request is used.
	saved_signed_in := auth.signed_in
	saved_search := search.editing
	defer {
		close_login_screen()
		stop_network()
		auth.signed_in = saved_signed_in
		search.editing = saved_search
	}
	network_requests, _ = chan.create(chan.Chan(Network_Request), 2, context.allocator)
	network_results, _ = chan.create(chan.Chan(Network_Result), 2, context.allocator)
	auth.signed_in = false
	search.editing = false
	activate_navigation(.Home)
	assert(auth.login_screen && auth.login_waiting)
	request, ready := chan.try_recv(network_requests)
	assert(ready && request.kind == .Login_Start)
	snapshot(renderer, surface, "login-loading")
	chan.send(
		network_results,
		Network_Result {
			kind = .Login_Code,
			login_code = strings.clone("TEST-CODE"),
			login_url = strings.clone("https://www.google.com/device"),
			login_interval = 5,
		},
	)
	poll_network(renderer)
	snapshot(renderer, surface, "login")
	assert(auth.login_qr != nil, "login must generate a real QR code")
	content := clay.GetElementData(clay.ID("login-content"))
	code := clay.GetElementData(clay.ID("login-code"))
	qr := clay.GetElementData(clay.ID("login-qr"))
	action := clay.GetElementData(clay.ID("login-search"))
	browser := clay.GetElementData(clay.ID("login-browser"))
	assert(content.found && code.found && qr.found && action.found && browser.found)
	assert(qr.boundingBox.width > 0 && qr.boundingBox.width == qr.boundingBox.height)
	assert(content.boundingBox.x >= 0 && content.boundingBox.y >= 0)
	assert(content.boundingBox.x + content.boundingBox.width <= view.width)
	assert(content.boundingBox.y + content.boundingBox.height <= view.height)
	assert(!clay.GetElementData(clay.ID("login-card")).found)
	auth.login_next_poll = 1
	poll_login_tick()
	request, ready = chan.try_recv(network_requests)
	assert(ready && request.kind == .Login_Poll)
	chan.send(
		network_results,
		Network_Result {
			kind = .Login_Error,
			login_message = strings.clone("This code has expired. Get a new code to sign in."),
		},
	)
	poll_network(renderer)
	snapshot(renderer, surface, "login-error")
	assert(login_failed())
	assert(clay.GetElementData(clay.ID("login-retry")).found)
	status := clay.GetElementData(clay.ID("login-status"))
	assert(status.found && status.boundingBox.height > 0)
	assert(status.boundingBox.y + status.boundingBox.height <= view.height)
	assert(
		auth.login_code == "" && auth.login_qr == nil,
		"failed login must hide the expired code",
	)
	key(sdl.K_DOWN)
	key(sdl.K_RETURN)
	request, ready = chan.try_recv(network_requests)
	assert(ready && request.kind == .Login_Start && auth.login_code == "")
	key(sdl.K_ESCAPE)
	assert(!auth.login_screen && search.editing)
	// A canceled request must not open the sign-in screen again.
	chan.send(
		network_results,
		Network_Result {
			kind = .Login_Code,
			login_code = strings.clone("OLD-CODE"),
			login_url = strings.clone("https://www.google.com/device"),
		},
	)
	poll_network(renderer)
	assert(!auth.login_screen && auth.login_code == "")
}

check_account_ui :: proc(renderer: ^sdl.Renderer, surface: ^sdl.Surface) {
	// Local fixtures only. Never load or modify a real account file here.
	saved_accounts, saved_active := auth.accounts, auth.active
	saved_signed_in, saved_avatars := auth.signed_in, auth.avatars
	auth.accounts = make([dynamic]Auth_Token)
	append(&auth.accounts, Auth_Token{name = "Alice"}, Auth_Token{name = "Bob"})
	auth.active = 0
	auth.signed_in = true
	auth.avatars = {}
	auth.avatars[0] = load_texture(renderer, "tests/ui/cover.webp")
	assert(auth.avatars[0] != nil)
	defer {
		close_account_avatars()
		delete(auth.accounts)
		auth.accounts, auth.active = saved_accounts, saved_active
		auth.signed_in, auth.avatars = saved_signed_in, saved_avatars
		auth.menu_open = false
	}
	snapshot(renderer, surface, "account-avatar")
	avatar := clay.GetElementData(clay.ID("account-avatar"))
	assert(avatar.found && avatar.boundingBox.width == avatar.boundingBox.height)
	assert(!clay.GetElementData(clay.ID("sign-out")).found)
	auth.menu_open = true
	snapshot(renderer, surface, "users")
	assert(clay.GetElementData(clay.ID("account-row", 0)).found)
	assert(clay.GetElementData(clay.ID("account-row", 1)).found)
	assert(clay.GetElementData(clay.ID("add-account")).found)
	assert(clay.GetElementData(clay.ID("sign-out")).found)
	auth.menu_selected = 0
	key(sdl.K_DOWN)
	assert(auth.menu_selected == 1)
	key(sdl.K_UP)
	assert(auth.menu_selected == 0)
	key(sdl.K_AC_BACK)
	assert(!auth.menu_open && running)
}
