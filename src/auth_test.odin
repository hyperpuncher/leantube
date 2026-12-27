#+test
package main

import "core:os"
import "core:strings"
import "core:testing"

@(test)
account_save_keeps_previous_file_when_staging_fails :: proc(t: ^testing.T) {
	directory, error := os.make_directory_temp("/tmp", "leantube-auth-", context.allocator)
	if !testing.expect(t, error == nil) {return}
	defer {os.remove_all(directory); delete(directory)}
	saved := auth
	auth = {
		accounts  = make([dynamic]Auth_Token),
		active    = 0,
		directory = directory,
	}
	append(&auth.accounts, Auth_Token{access_token = "fixture", name = "Alice"})
	defer {
		delete(auth.accounts)
		auth = saved
	}
	path := auth_path()
	defer delete(path)
	if !testing.expect(t, save_auth()) {return}
	previous, read_error := os.read_entire_file(path, context.allocator)
	if !testing.expect(t, read_error == nil) {return}
	defer delete(previous)
	info, stat_error := os.stat(path, context.allocator)
	if !testing.expect(t, stat_error == nil) {return}
	defer os.file_info_delete(info, context.allocator)
	testing.expect_value(t, info.mode, os.Permissions{.Read_User, .Write_User})
	temporary := strings.concatenate({path, ".new"})
	defer delete(temporary)
	if !testing.expect(t, os.make_directory(temporary) == nil) {return}
	blocker := strings.concatenate({temporary, "/block"})
	defer delete(blocker)
	if !testing.expect(t, os.write_entire_file(blocker, "fixture") == nil) {return}
	auth.accounts[0].name = "Bob"
	testing.expect(t, !save_auth())
	retained, retained_error := os.read_entire_file(path, context.allocator)
	if !testing.expect(t, retained_error == nil) {return}
	defer delete(retained)
	testing.expect_value(t, string(retained), string(previous))
	os.remove_all(temporary)
	testing.expect(t, save_auth())
	replaced, replaced_error := os.read_entire_file(path, context.allocator)
	if !testing.expect(t, replaced_error == nil) {return}
	defer delete(replaced)
	testing.expect(t, strings.contains(string(replaced), "Bob"))
}

@(test)
account_load_owns_valid_stores_and_releases_rejected_data :: proc(t: ^testing.T) {
	directory, error := os.make_directory_temp("/tmp", "leantube-auth-load-", context.allocator)
	if !testing.expect(t, error == nil) {return}
	defer {os.remove_all(directory); delete(directory)}
	saved := auth
	auth = {
		active    = -1,
		directory = directory,
	}
	defer {auth = saved}
	path := auth_path()
	defer delete(path)
	for fixture in ([]struct {
			data:  string,
			count: int,
			name:  string,
		}{{`{"access_token":"fixture","name":"Legacy"}`, 1, "Legacy"}, {`{"active":9,"accounts":[{"access_token":"fixture","name":"Alice"},{"access_token":"fixture","name":"Bob"}]}`, 2, "Bob"}, {`{"active":0,"accounts":[{"name":"partial","access_token":"fixture"},false]}`, 0, ""}, {`{"access_token":"partial","expires_in":false}`, 0, ""}, {`{"active":0,"accounts":[{"access_token":"fixture"},{"access_token":"fixture"},{"access_token":"fixture"},{"access_token":"fixture"},{"access_token":"fixture"},{"access_token":"fixture"}]}`, 0, ""}}) {
		defer {
			for &token in auth.accounts {free_auth_token(&token)}
			delete(auth.accounts); auth.accounts = nil; auth.active = -1
		}
		if !testing.expect(
			t,
			os.write_entire_file(path, fixture.data, {.Read_User, .Write_User}) == nil,
		) {return}
		testing.expect_value(t, load_auth(), fixture.count > 0)
		testing.expect_value(t, len(auth.accounts), fixture.count)
		if fixture.count > 0 {
			token := current_auth()
			if testing.expect(t, token != nil) {testing.expect_value(t, token.name, fixture.name)}
		}
	}
}
