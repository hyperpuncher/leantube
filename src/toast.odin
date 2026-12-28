package main

import clay "../vendor/clay"
import sdl "vendor:sdl3"

TOAST_MS :: 3000
toast_until: u64

// Keep the error state after the notification leaves the screen.
show_notice :: proc(message: string, duration_ms: u64 = TOAST_MS) {
	notice = message
	toast_until = sdl.GetTicks() + duration_ms
	dirty = true
}

expire_toast :: proc(now: u64) {
	if toast_until == 0 || now < toast_until {return}
	toast_until = 0
	dirty = true
}

toast_layout :: proc() {
	if notice == "" || toast_until == 0 {return}
	portrait := mobile_portrait()
	attach: clay.FloatingAttachPointType = portrait ? .CenterBottom : .RightBottom
	offset_x := portrait ? f32(0) : -(view.safe_right + scaled(32))
	bottom_inset: f32
	if !browsing && player_controls_visible() {
		bottom_inset = scaled(portrait ? 196 : (view.mobile ? 128 : 112))
	} else if portrait && browsing {
		bottom_inset = scaled(104)
	} else {
		bottom_inset = scaled(32)
	}
	offset_y := -(view.safe_bottom + bottom_inset)
	radius := scaled(14)
	if clay.UI(clay.ID("toast"))(
	{
		layout = {
			sizing = {width = clay.SizingFit({max = min(scaled(720), safe_width() - scaled(48))})},
			padding = clay.PaddingAll(1),
		},
		userData = &POPUP_SHADOW,
		backgroundColor = COLOR_BORDER,
		cornerRadius = clay.CornerRadiusAll(radius),
		floating = {
			attachTo = .Root,
			attachment = {element = attach, parent = attach},
			offset = {offset_x, offset_y},
			zIndex = 20,
			pointerCaptureMode = .Passthrough,
		},
	},
	) {
		if clay.UI()(
		{
			layout = {sizing = {width = clay.SizingGrow({})}, padding = padding(22, 22, 14, 14)},
			backgroundColor = COLOR_SURFACE,
			cornerRadius = clay.CornerRadiusAll(max(0, radius - 1)),
		},
		) {
			label(notice, .Small, COLOR_TEXT, .Words)
		}
	}
}
