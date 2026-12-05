#+build linux:default amd64, linux:default arm64
package main

import "./http"
import "base:runtime"
import "core:c"
import "core:strings"
import "core:sync"
import curl "vendor:curl"

// YouTube throttles unbounded HTTP GETs on adaptive formats after ~10 MiB.
// Feed libmpv bounded 2 MiB byte ranges over the shared curl range reader
// (HTTP/3 with TCP fallback and RFC-9110 redirect caching).
MPV_INITIAL_CHUNK :: 256 * 1024
MPV_RANGE_CHUNK :: 2 * 1024 * 1024
MPV_RANGE_TIMEOUT_MS :: 15000

MPV_ERROR_UNSUPPORTED :: -12
MPV_ERROR_LOADING_FAILED :: -13
MPV_ERROR_GENERIC :: -20

MPV_Stream_CB_Read_Fn :: proc "c" (cookie: rawptr, buf: [^]u8, nbytes: u64) -> i64
MPV_Stream_CB_Seek_Fn :: proc "c" (cookie: rawptr, offset: i64) -> i64
MPV_Stream_CB_Size_Fn :: proc "c" (cookie: rawptr) -> i64
MPV_Stream_CB_Close_Fn :: proc "c" (cookie: rawptr)
MPV_Stream_CB_Cancel_Fn :: proc "c" (cookie: rawptr)
MPV_Stream_CB_Open_Ro_Fn :: proc "c" (
	user_data: rawptr,
	uri: cstring,
	info: ^MPV_Stream_CB_Info,
) -> c.int

MPV_Stream_CB_Info :: struct {
	cookie:    rawptr,
	read_fn:   MPV_Stream_CB_Read_Fn,
	seek_fn:   MPV_Stream_CB_Seek_Fn,
	size_fn:   MPV_Stream_CB_Size_Fn,
	close_fn:  MPV_Stream_CB_Close_Fn,
	cancel_fn: MPV_Stream_CB_Cancel_Fn,
}

MPV_Stream_Sources :: struct {
	video_url: string,
	audio_url: string,
	ua:        cstring,
}

@(private = "file")
MPV_Range_Stream :: struct {
	reader:    http.Range_Reader,
	cancelled: bool,
}

@(private = "file")
mpv_is_cancelled :: proc(arg: rawptr) -> bool {
	return sync.atomic_load(&(cast(^MPV_Range_Stream)arg).cancelled)
}

@(private = "file")
mpv_stream_read :: proc "c" (cookie: rawptr, buf: [^]u8, nbytes: u64) -> i64 {
	context = runtime.default_context()
	s := cast(^MPV_Range_Stream)cookie
	if sync.atomic_load(&s.cancelled) {return -1}
	r := &s.reader
	if r.total >= 0 && r.position >= r.total {return 0}
	if r.position < r.base || r.position >= r.base + i64(len(r.bytes)) {
		if !http.range_fetch(r, r.position) {return -1}
	}
	offset := int(r.position - r.base)
	available := len(r.bytes) - offset
	if available <= 0 {return 0}
	n := min(int(nbytes), available)
	copy(buf[:n], r.bytes[offset:][:n])
	r.position += i64(n)
	return i64(n)
}

@(private = "file")
mpv_stream_seek :: proc "c" (cookie: rawptr, offset: i64) -> i64 {
	s := cast(^MPV_Range_Stream)cookie
	if sync.atomic_load(&s.cancelled) {return MPV_ERROR_GENERIC}
	if offset < 0 || (s.reader.total >= 0 && offset > s.reader.total) {return MPV_ERROR_GENERIC}
	s.reader.position = offset
	return offset
}

@(private = "file")
mpv_stream_size :: proc "c" (cookie: rawptr) -> i64 {
	s := cast(^MPV_Range_Stream)cookie
	return s.reader.total >= 0 ? s.reader.total : MPV_ERROR_UNSUPPORTED
}

@(private = "file")
mpv_stream_cancel :: proc "c" (cookie: rawptr) {
	s := cast(^MPV_Range_Stream)cookie
	sync.atomic_store(&s.cancelled, true)
}

@(private = "file")
mpv_stream_close :: proc "c" (cookie: rawptr) {
	context = runtime.default_context()
	s := cast(^MPV_Range_Stream)cookie
	if s == nil {return}
	http.range_close(&s.reader)
	free(s)
}

mpv_stream_open :: proc "c" (user_data: rawptr, uri: cstring, info: ^MPV_Stream_CB_Info) -> c.int {
	context = runtime.default_context()
	sources := cast(^MPV_Stream_Sources)user_data
	if sources == nil || uri == nil || info == nil {return MPV_ERROR_LOADING_FAILED}
	target: string
	switch string(uri) {
	case "leantube://video":
		target = sources.video_url
	case "leantube://audio":
		target = sources.audio_url
	}
	if target == "" {return MPV_ERROR_LOADING_FAILED}
	handle := curl.easy_init()
	if handle == nil {return MPV_ERROR_LOADING_FAILED}
	s := new(MPV_Range_Stream)
	s.reader = {
		handle       = handle,
		url          = strings.clone(target),
		user_agent   = sources.ua != nil ? string(sources.ua) : "leantube",
		block        = MPV_RANGE_CHUNK,
		timeout_ms   = MPV_RANGE_TIMEOUT_MS,
		max_retries  = 2,
		http3        = true,
		is_cancelled = mpv_is_cancelled,
		cancel_user  = s,
		bytes        = make([dynamic]u8, 0, MPV_RANGE_CHUNK),
		total        = -1,
	}
	// Fetch a small initial range so size_fn reports total length without delaying resumes.
	if !http.range_fetch(&s.reader, 0, MPV_INITIAL_CHUNK) {
		mpv_stream_close(s)
		return MPV_ERROR_LOADING_FAILED
	}
	info^ = {
		cookie    = s,
		read_fn   = mpv_stream_read,
		seek_fn   = mpv_stream_seek,
		size_fn   = mpv_stream_size,
		close_fn  = mpv_stream_close,
		cancel_fn = mpv_stream_cancel,
	}
	return 0
}
