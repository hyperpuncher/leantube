#+build linux:default amd64, linux:default arm64
package main

import "core:c"
import "core:fmt"
import "core:sys/posix"

EV_KEY :: 1

KEY_ESC :: 1
KEY_BACKSPACE :: 14
KEY_Q :: 16
KEY_I :: 23
KEY_O :: 24
KEY_LEFTBRACE :: 26
KEY_RIGHTBRACE :: 27
KEY_ENTER :: 28
KEY_M :: 50
KEY_SPACE :: 57
KEY_KPENTER :: 96
KEY_UP :: 103
KEY_LEFT :: 105
KEY_RIGHT :: 106
KEY_DOWN :: 108
KEY_MUTE :: 113
KEY_VOLUMEDOWN :: 114
KEY_VOLUMEUP :: 115
KEY_PAUSE :: 119
KEY_STOP :: 128
KEY_MENU :: 139
KEY_BACK :: 158
KEY_PLAYPAUSE :: 164
KEY_STOPCD :: 166
KEY_REWIND :: 168
KEY_EXIT :: 174
KEY_PLAY :: 207
KEY_FASTFORWARD :: 208
BTN_LEFT :: 272
BTN_RIGHT :: 273
KEY_OK :: 352
KEY_SELECT :: 353
KEY_INFO :: 358

Input_Event :: struct {
	tv_sec:  c.long,
	tv_usec: c.long,
	type:    u16,
	code:    u16,
	value:   i32,
}

Evdev_Key :: struct {
	code:   u16,
	repeat: bool,
}

Evdev_Set :: struct {
	fds:   [16]posix.FD,
	count: int,
}

evdev_open :: proc() -> Evdev_Set {
	set: Evdev_Set
	for i in 0 ..< 16 {
		path := fmt.ctprintf("/dev/input/event%d", i)
		fd := posix.open(path, {.NONBLOCK, .CLOEXEC})
		if fd < 0 {continue}
		set.fds[set.count] = fd
		set.count += 1
	}
	return set
}

evdev_close :: proc(set: ^Evdev_Set) {
	for i in 0 ..< set.count {
		if set.fds[i] >= 0 {
			posix.close(set.fds[i])
			set.fds[i] = -1
		}
	}
	set.count = 0
}

evdev_poll :: proc(set: ^Evdev_Set, out: []Evdev_Key) -> int {
	n := 0
	for i in 0 ..< set.count {
		fd := set.fds[i]
		if fd < 0 {continue}
		for n < len(out) {
			ev: Input_Event
			got := posix.read(fd, cast([^]u8)&ev, size_of(Input_Event))
			if got != size_of(Input_Event) {break}
			if ev.type == EV_KEY && (ev.value == 1 || ev.value == 2) {
				out[n] = {ev.code, ev.value == 2}
				n += 1
			}
		}
	}
	return n
}
