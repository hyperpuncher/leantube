#+build linux:default arm32
package main

import "base:runtime"
import "core:c"

WL_Message :: struct {
	name:      cstring,
	signature: cstring,
	types:     [^]^WL_Interface,
}
WL_Interface :: struct {
	name:                  cstring,
	version, method_count: c.int,
	methods:               [^]WL_Message,
	event_count:           c.int,
	events:                [^]WL_Message,
}
WL_Registry_Listener :: struct {
	global:        proc "c" (data, registry: rawptr, name: u32, interface: cstring, version: u32),
	global_remove: proc "c" (data, registry: rawptr, name: u32),
}
WL_Shell_Listener :: struct {
	ping:       proc "c" (data, surface: rawptr, serial: u32),
	configure:  proc "c" (data, surface: rawptr, edges: u32, width, height: i32),
	popup_done: proc "c" (data, surface: rawptr),
}
WL_Webos_Listener :: struct {
	state_changed:         proc "c" (data, surface: rawptr, state: u32),
	position_changed:      proc "c" (data, surface: rawptr, x, y: i32),
	close:                 proc "c" (data, surface: rawptr),
	exposed:               proc "c" (data, surface, rectangles: rawptr),
	state_about_to_change: proc "c" (data, surface: rawptr, state: u32),
}
WL_Seat_Listener :: struct {
	capabilities: proc "c" (data, seat: rawptr, caps: u32),
	name:         proc "c" (data, seat: rawptr, name: cstring),
}
WL_Webos_Exported_Listener :: struct {
	window_id_assigned: proc "c" (data, exported: rawptr, id: cstring, kind: u32),
}

foreign import wayland "system:wayland-client"
foreign wayland {
	wl_display_roundtrip :: proc(display: rawptr) -> c.int ---
	wl_display_flush :: proc(display: rawptr) -> c.int ---
	wl_proxy_add_listener :: proc(proxy, listener, data: rawptr) -> c.int ---
	wl_proxy_destroy :: proc(proxy: rawptr) ---
	wl_proxy_marshal :: proc(proxy: rawptr, opcode: u32, #c_vararg args: ..any) ---
	wl_proxy_marshal_constructor :: proc(proxy: rawptr, opcode: u32, iface: ^WL_Interface, #c_vararg args: ..any) -> rawptr ---
	wl_proxy_marshal_constructor_versioned :: proc(proxy: rawptr, opcode: u32, iface: ^WL_Interface, version: u32, #c_vararg args: ..any) -> rawptr ---
	wl_registry_interface, wl_compositor_interface, wl_surface_interface, wl_region_interface: WL_Interface
	wl_shell_interface, wl_shell_surface_interface, wl_seat_interface: WL_Interface
}

// Pure-Odin Wayland protocol descriptors (replaces wayland-scanner C output).
@(private = "file")
wl_null_types: [5]^WL_Interface

@(private = "file")
webos_shell_get_surface_types := [2]^WL_Interface {
	&wl_webos_shell_surface_interface,
	&wl_surface_interface,
}
@(private = "file")
wl_webos_shell_requests := [2]WL_Message {
	{"get_system_pip", "", &wl_null_types[0]},
	{"get_shell_surface", "no", &webos_shell_get_surface_types[0]},
}
wl_webos_shell_interface := WL_Interface {
	name         = "wl_webos_shell",
	version      = 1,
	method_count = len(wl_webos_shell_requests),
	methods      = &wl_webos_shell_requests[0],
}

@(private = "file")
wl_webos_shell_surface_requests := [5]WL_Message {
	{"set_location_hint", "u", &wl_null_types[0]},
	{"set_state", "u", &wl_null_types[0]},
	{"set_property", "ss", &wl_null_types[0]},
	{"set_key_mask", "u", &wl_null_types[0]},
	{"set_size", "ii", &wl_null_types[0]},
}
@(private = "file")
wl_webos_shell_surface_events := [5]WL_Message {
	{"state_changed", "u", &wl_null_types[0]},
	{"position_changed", "ii", &wl_null_types[0]},
	{"close", "", &wl_null_types[0]},
	{"exposed", "a", &wl_null_types[0]},
	{"state_about_to_change", "u", &wl_null_types[0]},
}
wl_webos_shell_surface_interface := WL_Interface {
	name         = "wl_webos_shell_surface",
	version      = 1,
	method_count = len(wl_webos_shell_surface_requests),
	methods      = &wl_webos_shell_surface_requests[0],
	event_count  = len(wl_webos_shell_surface_events),
	events       = &wl_webos_shell_surface_events[0],
}

@(private = "file")
text_model_activate_types := [3]^WL_Interface{nil, &wl_seat_interface, &wl_surface_interface}
@(private = "file")
text_model_deactivate_types := [1]^WL_Interface{&wl_seat_interface}
@(private = "file")
text_model_enter_types := [1]^WL_Interface{&wl_surface_interface}
@(private = "file")
text_model_create_types := [1]^WL_Interface{&text_model_interface}
@(private = "file")
text_model_requests := [15]WL_Message {
	{"set_surrounding_text", "suu", &wl_null_types[0]},
	{"activate", "uoo", &text_model_activate_types[0]},
	{"deactivate", "o", &text_model_deactivate_types[0]},
	{"reset", "u", &wl_null_types[0]},
	{"set_cursor_rectangle", "iiii", &wl_null_types[0]},
	{"set_content_type", "uu", &wl_null_types[0]},
	{"set_enter_key_type", "u", &wl_null_types[0]},
	{"invoke_action", "uu", &wl_null_types[0]},
	{"commit", "", &wl_null_types[0]},
	{"set_max_text_length", "u", &wl_null_types[0]},
	{"set_platform_data", "s", &wl_null_types[0]},
	{"show_input_panel", "", &wl_null_types[0]},
	{"hide_input_panel", "", &wl_null_types[0]},
	{"set_input_panel_rect", "iiuu", &wl_null_types[0]},
	{"reset_input_panel_rect", "", &wl_null_types[0]},
}
@(private = "file")
text_model_events := [12]WL_Message {
	{"commit_string", "us", &wl_null_types[0]},
	{"preedit_string", "uss", &wl_null_types[0]},
	{"delete_surrounding_text", "uiu", &wl_null_types[0]},
	{"cursor_position", "uii", &wl_null_types[0]},
	{"preedit_styling", "uuuu", &wl_null_types[0]},
	{"preedit_cursor", "ui", &wl_null_types[0]},
	{"modifiers_map", "a", &wl_null_types[0]},
	{"keysym", "uuuuu", &wl_null_types[0]},
	{"enter", "o", &text_model_enter_types[0]},
	{"leave", "", &wl_null_types[0]},
	{"input_panel_state", "u", &wl_null_types[0]},
	{"input_panel_rect", "iiuu", &wl_null_types[0]},
}
text_model_interface := WL_Interface {
	name         = "text_model",
	version      = 1,
	method_count = len(text_model_requests),
	methods      = &text_model_requests[0],
	event_count  = len(text_model_events),
	events       = &text_model_events[0],
}
@(private = "file")
text_model_factory_requests := [1]WL_Message {
	{"create_text_model", "n", &text_model_create_types[0]},
}
text_model_factory_interface := WL_Interface {
	name         = "text_model_factory",
	version      = 1,
	method_count = len(text_model_factory_requests),
	methods      = &text_model_factory_requests[0],
}

@(private = "file")
webos_foreign_export_types := [3]^WL_Interface {
	&wl_webos_exported_interface,
	&wl_surface_interface,
	nil,
}
@(private = "file")
webos_exported_regions_types := [3]^WL_Interface {
	&wl_region_interface,
	&wl_region_interface,
	&wl_region_interface,
}
@(private = "file")
wl_webos_foreign_requests := [3]WL_Message {
	{"destroy", "", &wl_null_types[0]},
	{"export_element", "nou", &webos_foreign_export_types[0]},
	{"import_element", "nsu", &wl_null_types[0]},
}
wl_webos_foreign_interface := WL_Interface {
	name         = "wl_webos_foreign",
	version      = 1,
	method_count = len(wl_webos_foreign_requests),
	methods      = &wl_webos_foreign_requests[0],
}
@(private = "file")
wl_webos_exported_requests := [4]WL_Message {
	{"destroy", "", &wl_null_types[0]},
	{"set_exported_window", "oo", &webos_exported_regions_types[0]},
	{"set_crop_region", "ooo", &webos_exported_regions_types[0]},
	{"set_property", "ss", &wl_null_types[0]},
}
@(private = "file")
wl_webos_exported_events := [1]WL_Message{{"window_id_assigned", "su", &wl_null_types[0]}}
wl_webos_exported_interface := WL_Interface {
	name         = "wl_webos_exported",
	version      = 1,
	method_count = len(wl_webos_exported_requests),
	methods      = &wl_webos_exported_requests[0],
	event_count  = len(wl_webos_exported_events),
	events       = &wl_webos_exported_events[0],
}

wl_display_get_registry :: proc "contextless" (display: rawptr) -> rawptr {
	return wl_proxy_marshal_constructor(display, 1, &wl_registry_interface, rawptr(nil))
}
wl_registry_bind :: proc "contextless" (
	registry: rawptr,
	name: u32,
	iface: ^WL_Interface,
	version: u32,
) -> rawptr {
	return wl_proxy_marshal_constructor_versioned(
		registry,
		0,
		iface,
		version,
		name,
		iface.name,
		version,
		rawptr(nil),
	)
}
wl_compositor_create_region :: proc "contextless" (compositor: rawptr) -> rawptr {
	return wl_proxy_marshal_constructor(compositor, 1, &wl_region_interface, rawptr(nil))
}
wl_region_destroy :: proc "contextless" (region: rawptr) {
	wl_proxy_marshal(region, 0)
	wl_proxy_destroy(region)
}
wl_region_add :: proc "contextless" (region: rawptr, x, y, w, h: i32) {
	wl_proxy_marshal(region, 1, x, y, w, h)
}
wl_shell_get_shell_surface :: proc "contextless" (shell, surface: rawptr) -> rawptr {
	return wl_proxy_marshal_constructor(
		shell,
		0,
		&wl_shell_surface_interface,
		rawptr(nil),
		surface,
	)
}
wl_shell_surface_pong :: proc "contextless" (surface: rawptr, serial: u32) {
	wl_proxy_marshal(surface, 0, serial)
}
wl_shell_surface_set_toplevel :: proc "contextless" (surface: rawptr) {
	wl_proxy_marshal(surface, 3)
}
wl_shell_surface_set_class :: proc "contextless" (surface: rawptr, name: cstring) {
	wl_proxy_marshal(surface, 9, name)
}
wl_webos_shell_get_shell_surface :: proc "contextless" (shell, surface: rawptr) -> rawptr {
	return wl_proxy_marshal_constructor(
		shell,
		1,
		&wl_webos_shell_surface_interface,
		rawptr(nil),
		surface,
	)
}
wl_webos_shell_surface_set_state :: proc "contextless" (surface: rawptr, state: u32) {
	wl_proxy_marshal(surface, 1, state)
}
wl_webos_shell_surface_set_property :: proc "contextless" (surface: rawptr, name, value: cstring) {
	wl_proxy_marshal(surface, 2, name, value)
}
text_model_factory_create_text_model :: proc "contextless" (factory: rawptr) -> rawptr {
	return wl_proxy_marshal_constructor(factory, 0, &text_model_interface, rawptr(nil))
}
text_model_set_surrounding_text :: proc "contextless" (
	model: rawptr,
	text: cstring,
	cursor, anchor: u32,
) {
	wl_proxy_marshal(model, 0, text, cursor, anchor)
}
text_model_activate :: proc "contextless" (model: rawptr, serial: u32, seat, surface: rawptr) {
	wl_proxy_marshal(model, 1, serial, seat, surface)
}
text_model_deactivate :: proc "contextless" (model, seat: rawptr) {
	wl_proxy_marshal(model, 2, seat)
}
text_model_set_content_type :: proc "contextless" (model: rawptr, hint, purpose: u32) {
	wl_proxy_marshal(model, 5, hint, purpose)
}
text_model_set_enter_key_type :: proc "contextless" (model: rawptr, kind: u32) {
	wl_proxy_marshal(model, 6, kind)
}
text_model_set_max_text_length :: proc "contextless" (model: rawptr, length: u32) {
	wl_proxy_marshal(model, 9, length)
}

// Export a window for the video plane on webOS 5 and later (replaces libAcbAPI).
foreign_compositor, foreign_global: rawptr
@(private = "file")
foreign_exported: rawptr
@(private = "file")
foreign_window_id: [64]u8

@(private = "file")
foreign_exported_listener := WL_Webos_Exported_Listener{foreign_window_id_assigned}

@(private = "file")
foreign_window_id_assigned :: proc "c" (data, exported: rawptr, id: cstring, kind: u32) {
	context = runtime.default_context()
	foreign_window_id = {}
	if id != nil {copy(foreign_window_id[:len(foreign_window_id) - 1], string(id))}
}

lt_unexport_window :: proc() {
	if foreign_exported != nil {
		wl_proxy_marshal(foreign_exported, 0)
		wl_proxy_destroy(foreign_exported)
		foreign_exported = nil
	}
	foreign_window_id[0] = 0
}

lt_export_window :: proc(display, surface: rawptr) -> bool {
	if display == nil || surface == nil || foreign_global == nil || foreign_compositor == nil {
		return false
	}
	foreign_window_id[0] = 0
	// 0 = WL_WEBOS_FOREIGN_WEBOS_EXPORTED_TYPE_VIDEO_OBJECT
	foreign_exported = wl_proxy_marshal_constructor(
		foreign_global,
		1,
		&wl_webos_exported_interface,
		rawptr(nil),
		surface,
		u32(0),
	)
	if foreign_exported == nil {return false}
	wl_proxy_add_listener(foreign_exported, &foreign_exported_listener, nil)
	for _ in 0 ..< 10 {
		if foreign_window_id[0] != 0 {return true}
		if wl_display_roundtrip(display) < 0 {break}
	}
	if foreign_window_id[0] != 0 {return true}
	lt_unexport_window()
	return false
}

lt_window_id :: proc() -> cstring {
	return foreign_window_id[0] == 0 ? nil : cstring(&foreign_window_id[0])
}

lt_set_window :: proc(
	source_width, source_height, destination_width, destination_height: c.int,
) -> bool {
	if foreign_exported == nil || foreign_compositor == nil {return false}
	source := wl_compositor_create_region(foreign_compositor)
	destination := wl_compositor_create_region(foreign_compositor)
	if source == nil || destination == nil {
		if source != nil {wl_region_destroy(source)}
		if destination != nil {wl_region_destroy(destination)}
		return false
	}
	wl_region_add(source, 0, 0, i32(source_width), i32(source_height))
	wl_region_add(destination, 0, 0, i32(destination_width), i32(destination_height))
	wl_proxy_marshal(foreign_exported, 1, source, destination)
	wl_region_destroy(source)
	wl_region_destroy(destination)
	return true
}
