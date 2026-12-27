#+build linux:default arm32
package main

import "base:runtime"
import "core:c"

WL_Interface :: struct {
	name:                  cstring,
	version, method_count: c.int,
	methods:               rawptr,
	event_count:           c.int,
	events:                rawptr,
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
	wl_registry_interface, wl_compositor_interface, wl_region_interface: WL_Interface
	wl_shell_interface, wl_shell_surface_interface, wl_seat_interface: WL_Interface
}

// Symbols provided by the generated Wayland protocol objects linked into the binary.
foreign _ {
	wl_webos_shell_interface, wl_webos_shell_surface_interface: WL_Interface
	text_model_factory_interface, text_model_interface: WL_Interface
	wl_webos_foreign_interface, wl_webos_exported_interface: WL_Interface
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
