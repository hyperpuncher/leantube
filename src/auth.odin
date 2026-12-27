package main

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import sdl "vendor:sdl3"

Auth_Token :: struct {
	access_token:  string `json:"access_token"`,
	refresh_token: string `json:"refresh_token"`,
	scope:         string `json:"scope"`,
	expires_in:    int `json:"expires_in"`,
	expires_at:    i64 `json:"expires_at,omitempty"`,
	name:          string `json:"name,omitempty"`,
	avatar_url:    string `json:"avatar_url,omitempty"`,
}

MAX_ACCOUNTS :: 5

Auth_State :: struct {
	accounts:             [dynamic]Auth_Token,
	active:               int,
	directory:            string,
	signed_in:            bool,
	revision:             u32,
	menu_open:            bool,
	menu_selected:        int,
	avatars:              [MAX_ACCOUNTS]^sdl.Texture,
	login_screen:         bool,
	login_code:           string,
	login_url:            string,
	login_message:        string,
	login_interval_ms:    u64,
	login_next_poll:      u64,
	login_waiting:        bool,
	login_add_account:    bool,
	login_retry_selected: bool,
	login_qr:             ^sdl.Texture,
}

auth := Auth_State {
	active            = -1,
	login_interval_ms = 5000,
}

Auth_Store :: struct {
	active:   int,
	accounts: []Auth_Token,
}

current_auth :: proc() -> ^Auth_Token {
	if auth.active < 0 || auth.active >= len(auth.accounts) {return nil}
	return &auth.accounts[auth.active]
}

auth_path :: proc() -> string {
	directory := auth.directory
	if directory == "" {directory = app_directory}
	return fmt.aprintf("%s/.auth.json", directory)
}

save_auth :: proc() -> bool {
	path := auth_path()
	defer delete(path)
	if len(auth.accounts) == 0 {
		_ = os.remove(path)
		return true
	}
	store := Auth_Store {
		active   = auth.active,
		accounts = auth.accounts[:],
	}
	data, error := json.marshal(store)
	if error != nil {return false}
	defer delete(data)
	return write_atomic_file(path, data, {.Read_User, .Write_User})
}

free_auth_token :: proc(token: ^Auth_Token) {
	delete(token.access_token)
	delete(token.refresh_token)
	delete(token.scope)
	delete(token.name)
	delete(token.avatar_url)
	token^ = {}
}

// Odin dev-2026-12 allocates Unsupported_Type_Error.field on the unmarshal allocator.
unmarshal_json :: proc(data: []u8, ptr: ^$T) -> bool {
	err := json.unmarshal(data, ptr)
	if e, ok := err.(json.Unsupported_Type_Error); ok {delete(e.field)}
	return err == nil
}

load_auth :: proc() -> bool {
	path := auth_path()
	defer delete(path)
	data, read_error := os.read_entire_file_from_path(path, context.allocator)
	if read_error != nil {return false}
	defer delete(data)
	store: Auth_Store
	defer {for &token in store.accounts {free_auth_token(&token)}; delete(store.accounts)}
	if unmarshal_json(data, &store) && len(store.accounts) > 0 {
		if len(store.accounts) > MAX_ACCOUNTS {return false}
		auth.accounts = make([dynamic]Auth_Token, 0, MAX_ACCOUNTS)
		for &token in store.accounts {append(&auth.accounts, token); token = {}}
		auth.active = clamp(store.active, 0, len(auth.accounts) - 1)
		return true
	}
	token: Auth_Token
	defer free_auth_token(&token)
	if !unmarshal_json(data, &token) || token.access_token == "" {return false}
	auth.accounts = make([dynamic]Auth_Token, 0, MAX_ACCOUNTS)
	append(&auth.accounts, token)
	token = {}
	auth.active = 0
	return true
}

clear_auth :: proc() {
	if token := current_auth(); token != nil {free_auth_token(token)}
	if auth.active >= 0 && auth.active < len(auth.accounts) {
		ordered_remove(&auth.accounts, auth.active)
	}
	auth.active = len(auth.accounts) == 0 ? -1 : min(auth.active, len(auth.accounts) - 1)
	_ = save_auth()
}

clone_auth_token :: proc(token: Auth_Token) -> Auth_Token {
	copy := token
	copy.access_token = strings.clone(token.access_token)
	copy.refresh_token = strings.clone(token.refresh_token)
	copy.scope = strings.clone(token.scope)
	copy.name = strings.clone(token.name)
	copy.avatar_url = strings.clone(token.avatar_url)
	return copy
}
