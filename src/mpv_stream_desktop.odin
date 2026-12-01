#+build linux:default amd64, linux:default arm64
package main

import "base:runtime"
import "core:c"
import "core:fmt"
import "core:strconv"
import "core:strings"
import "core:sync"
import curl "vendor:curl"

// YouTube throttles unbounded HTTP GETs on adaptive formats after ~10 MiB.
// Feed libmpv bounded 2 MiB byte ranges over curl (HTTP/3 with TCP fallback)
// so desktop and Odroid playback match webOS transport reliability.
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
	handle:             ^curl.CURL,
	url:                cstring,
	ua:                 cstring,
	bytes:              [dynamic]u8,
	base:               i64,
	position:           i64,
	total:              i64,
	first:              i64,
	last:               i64,
	length:             i64,
	http3:              bool,
	configured_version: c.long,
	cancelled:          bool,
}

@(private = "file")
mpv_parse_range :: proc(line: string) -> (first, last, total: i64, ok: bool) {
	text := strings.trim_space(line)
	if !strings.has_prefix(text, "bytes ") {return -1, -1, -1, false}
	text = text[6:]
	dash, slash := strings.index_byte(text, '-'), strings.index_byte(text, '/')
	if dash <= 0 || slash <= dash + 1 {return -1, -1, -1, false}
	a, a_ok := strconv.parse_i64(text[:dash], 10)
	b, b_ok := strconv.parse_i64(text[dash + 1:slash], 10)
	t, t_ok := strconv.parse_i64(text[slash + 1:], 10)
	return a, b, t, a_ok && b_ok && t_ok && a >= 0 && b >= a && t > b
}

@(private = "file")
mpv_range_write :: proc "c" (data: rawptr, size, count: c.size_t, arg: rawptr) -> c.size_t {
	context = runtime.default_context()
	s := cast(^MPV_Range_Stream)arg
	if size != 0 && count > c.size_t(MPV_RANGE_CHUNK) / size {return 0}
	n := int(size * count)
	if n > MPV_RANGE_CHUNK - len(s.bytes) {return 0}
	written, err := append(&s.bytes, ..(cast([^]u8)data)[:n])
	return err == nil ? c.size_t(written) : 0
}

@(private = "file")
mpv_range_header :: proc "c" (data: rawptr, size, count: c.size_t, arg: rawptr) -> c.size_t {
	context = runtime.default_context()
	s := cast(^MPV_Range_Stream)arg
	n := int(size * count)
	line := string((cast([^]u8)data)[:n])
	if strings.has_prefix(line, "HTTP/") {
		clear(&s.bytes)
		s.first, s.last, s.length = -1, -1, -1
	} else if len(line) > 14 && strings.equal_fold(line[:14], "Content-Range:") {
		if first, last, total, ok := mpv_parse_range(line[14:]); ok {
			s.first, s.last, s.length = first, last, total
		}
	}
	return c.size_t(n)
}

@(private = "file")
mpv_range_progress :: proc "c" (
	arg: rawptr,
	_: curl.off_t,
	_: curl.off_t,
	_: curl.off_t,
	_: curl.off_t,
) -> c.int {
	s := cast(^MPV_Range_Stream)arg
	return c.int(sync.atomic_load(&s.cancelled))
}

@(private = "file")
mpv_range_configure :: proc(s: ^MPV_Range_Stream) -> curl.code {
	curl.easy_reset(s.handle)
	curl.easy_setopt(s.handle, .URL, s.url) or_return
	version := s.http3 ? curl.HTTP_VERSION_3 : curl.HTTP_VERSION_1_1
	curl.easy_setopt(s.handle, .HTTP_VERSION, c.long(version)) or_return
	curl.easy_setopt(s.handle, .PROTOCOLS_STR, cstring("https")) or_return
	curl.easy_setopt(s.handle, .FOLLOWLOCATION, c.long(1)) or_return
	curl.easy_setopt(s.handle, .MAXREDIRS, c.long(5)) or_return
	curl.easy_setopt(s.handle, .REDIR_PROTOCOLS_STR, cstring("https")) or_return
	curl.easy_setopt(s.handle, .SSL_VERIFYPEER, c.long(1)) or_return
	curl.easy_setopt(s.handle, .SSL_VERIFYHOST, c.long(2)) or_return
	curl.easy_setopt(s.handle, .USERAGENT, s.ua != nil ? s.ua : cstring("leantube")) or_return
	curl.easy_setopt(s.handle, .NOSIGNAL, c.long(1)) or_return
	curl.easy_setopt(s.handle, .CONNECTTIMEOUT_MS, c.long(5000)) or_return
	curl.easy_setopt(s.handle, .TIMEOUT_MS, c.long(MPV_RANGE_TIMEOUT_MS)) or_return
	curl.easy_setopt(s.handle, .ACCEPT_ENCODING, cstring("identity")) or_return
	curl.easy_setopt(s.handle, .WRITEFUNCTION, mpv_range_write) or_return
	curl.easy_setopt(s.handle, .WRITEDATA, rawptr(s)) or_return
	curl.easy_setopt(s.handle, .HEADERFUNCTION, mpv_range_header) or_return
	curl.easy_setopt(s.handle, .HEADERDATA, rawptr(s)) or_return
	curl.easy_setopt(s.handle, .NOPROGRESS, c.long(0)) or_return
	curl.easy_setopt(s.handle, .XFERINFOFUNCTION, mpv_range_progress) or_return
	curl.easy_setopt(s.handle, .XFERINFODATA, rawptr(s)) or_return
	s.configured_version = c.long(version)
	return .E_OK
}

@(private = "file")
mpv_range_fetch :: proc(s: ^MPV_Range_Stream, at: i64, chunk: i64 = MPV_RANGE_CHUNK) -> bool {
	end := at + chunk - 1
	if s.total >= 0 {end = min(end, s.total - 1)}
	if end < at {clear(&s.bytes); s.base = at; return true}

	for attempt in 0 ..< 3 {
		if sync.atomic_load(&s.cancelled) {return false}
		want_version := c.long(s.http3 ? curl.HTTP_VERSION_3 : curl.HTTP_VERSION_1_1)
		if s.configured_version != want_version {
			if mpv_range_configure(s) != .E_OK {return false}
		}
		buf: [48]u8
		range := cstring(raw_data(fmt.bprintf(buf[:len(buf) - 1], "%d-%d", at, end)))
		clear(&s.bytes)
		s.first, s.last, s.length = -1, -1, -1
		if curl.easy_setopt(s.handle, .RANGE, range) != .E_OK ||
		   curl.easy_setopt(s.handle, .FRESH_CONNECT, c.long(attempt > 0 ? 1 : 0)) != .E_OK {
			return false
		}
		code := curl.easy_perform(s.handle)
		status: c.long
		_ = curl.easy_getinfo(s.handle, .RESPONSE_CODE, &status)
		valid :=
			code == .E_OK &&
			status == 206 &&
			s.first == at &&
			s.length > at &&
			s.last == min(end, s.length - 1) &&
			i64(len(s.bytes)) == s.last - at + 1 &&
			(s.total < 0 || s.total == s.length)
		if valid {
			s.total = s.length
			s.base = at
			return true
		}
		clear(&s.bytes)
		if sync.atomic_load(&s.cancelled) {return false}
		// Fall back to HTTP/1.1 TCP on retry after transient transport/QUIC errors.
		retryable :=
			code == .E_RECV_ERROR ||
			code == .E_PARTIAL_FILE ||
			code == .E_OPERATION_TIMEDOUT ||
			code == .E_HTTP3 ||
			code == .E_QUIC_CONNECT_ERROR ||
			code == .E_GOT_NOTHING ||
			(code == .E_OK && (status == 500 || status == 502 || status == 503 || status == 504))
		if !retryable {return false}
		s.http3 = false
	}
	return false
}

@(private = "file")
mpv_stream_read :: proc "c" (cookie: rawptr, buf: [^]u8, nbytes: u64) -> i64 {
	context = runtime.default_context()
	s := cast(^MPV_Range_Stream)cookie
	if sync.atomic_load(&s.cancelled) {return -1}
	if s.total >= 0 && s.position >= s.total {return 0}
	if s.position < s.base || s.position >= s.base + i64(len(s.bytes)) {
		if !mpv_range_fetch(s, s.position) {return -1}
	}
	offset := int(s.position - s.base)
	available := len(s.bytes) - offset
	if available <= 0 {return 0}
	n := min(int(nbytes), available)
	copy(buf[:n], s.bytes[offset:][:n])
	s.position += i64(n)
	return i64(n)
}

@(private = "file")
mpv_stream_seek :: proc "c" (cookie: rawptr, offset: i64) -> i64 {
	s := cast(^MPV_Range_Stream)cookie
	if sync.atomic_load(&s.cancelled) {return MPV_ERROR_GENERIC}
	if offset < 0 || (s.total >= 0 && offset > s.total) {return MPV_ERROR_GENERIC}
	s.position = offset
	return offset
}

@(private = "file")
mpv_stream_size :: proc "c" (cookie: rawptr) -> i64 {
	s := cast(^MPV_Range_Stream)cookie
	return s.total >= 0 ? s.total : MPV_ERROR_UNSUPPORTED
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
	if s.handle != nil {curl.easy_cleanup(s.handle)}
	delete(s.url)
	delete(s.bytes)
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
	s := new(MPV_Range_Stream)
	s.handle = curl.easy_init()
	if s.handle == nil {
		free(s)
		return MPV_ERROR_LOADING_FAILED
	}
	s.url = strings.clone_to_cstring(target)
	s.ua = sources.ua
	s.bytes = make([dynamic]u8, 0, MPV_RANGE_CHUNK)
	s.total = -1
	s.http3 = true
	// Fetch a small initial range so size_fn reports total length without delaying resumes.
	if !mpv_range_fetch(s, 0, MPV_INITIAL_CHUNK) {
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
