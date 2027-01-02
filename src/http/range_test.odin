#+test
#+build !linux:android
#+test
package http

import "core:c"
import "core:testing"

@(test)
range_response_must_match_requested_bytes :: proc(t: ^testing.T) {
	first, last, total, ok := parse_content_range(" bytes 10-19/100\r\n")
	testing.expect(t, ok && first == 10 && last == 19 && total == 100)
	for text in ([]string{"bytes */100", "bytes -1-19/100", "bytes 20-19/100", "bytes 10-100/100", "bytes 10-x/100"}) {
		_, _, _, valid := parse_content_range(text)
		testing.expect(t, !valid)
	}
	r := Range_Reader {
		bytes  = make([dynamic]u8, 10),
		first  = 10,
		last   = 19,
		length = 100,
		total  = -1,
	}
	defer delete(r.bytes)
	testing.expect(t, range_valid_response(&r, 10, 19, 206))
	testing.expect(t, !range_valid_response(&r, 10, 19, 200))
	testing.expect(t, !range_valid_response(&r, 9, 19, 206))
	r.total = 101
	testing.expect(t, !range_valid_response(&r, 10, 19, 206))
	r.total = 100
	resize(&r.bytes, 9)
	testing.expect(t, !range_valid_response(&r, 10, 19, 206))
}

@(test)
http_body_is_bounded_and_redirect_headers_reset_response :: proc(t: ^testing.T) {
	r := Range_Reader {
		block  = 4,
		first  = 0,
		last   = 3,
		length = 20,
	}
	defer delete(r.bytes)
	bytes := [5]u8{1, 2, 3, 4, 5}
	testing.expect_value(t, range_write(raw_data(bytes[:]), 1, 4, &r), c.size_t(4))
	testing.expect_value(t, range_write(raw_data(bytes[:]), 1, 1, &r), c.size_t(0))
	testing.expect_value(t, len(r.bytes), 4)
	line := "HTTP/1.1 206 Partial Content\r\n"
	range_header(raw_data(line), 1, c.size_t(len(line)), &r)
	testing.expect(t, len(r.bytes) == 0 && r.first == -1 && r.last == -1 && r.length == -1)
}

@(test)
parse_cache_max_age_respects_rfc9110 :: proc(t: ^testing.T) {
	secs, ok := parse_cache_max_age(" private, max-age=900\r\n")
	testing.expect(t, ok)
	testing.expect_value(t, secs, i64(900))

	secs, ok = parse_cache_max_age("max-age=\"120\", must-revalidate")
	testing.expect(t, ok)
	testing.expect_value(t, secs, i64(120))

	_, ok = parse_cache_max_age("private, no-store, max-age=900")
	testing.expect(t, !ok)
	_, ok = parse_cache_max_age("no-cache, max-age=900")
	testing.expect(t, !ok)
	_, ok = parse_cache_max_age("private, max-age=0")
	testing.expect(t, !ok)
	_, ok = parse_cache_max_age("private")
	testing.expect(t, !ok)
}

@(test)
googlevideo_cdn_rotation_builds_fallback_and_redirector :: proc(t: ^testing.T) {
	defer cdn_clear_bad()
	cdn_clear_bad()

	primary := "https://rr1---sn-4gxb5u-qo3l.googlevideo.com/videoplayback?fvip=3&mn=sn-4gxb5u-qo3l%2Csn-n8v7kn7z&sig=abc"
	net, ok := googlevideo_network(primary)
	testing.expect(t, ok && net == "sn-4gxb5u-qo3l")

	fb, fb_ok := googlevideo_fallback_url(primary)
	defer delete(fb)
	testing.expect(t, fb_ok)
	testing.expect_value(
		t,
		fb,
		"https://r3---sn-n8v7kn7z.googlevideo.com/videoplayback?fvip=3&mn=sn-4gxb5u-qo3l%2Csn-n8v7kn7z&sig=abc&fallback_count=1",
	)

	// Already on fallback host must not build another fallback.
	_, fb2_ok := googlevideo_fallback_url(fb)
	testing.expect(t, !fb2_ok)

	redir, r_ok := googlevideo_redirector_url(fb)
	defer delete(redir)
	testing.expect(t, r_ok)
	testing.expect_value(
		t,
		redir,
		"https://redirector.googlevideo.com/videoplayback?fvip=3&mn=sn-4gxb5u-qo3l%2Csn-n8v7kn7z&sig=abc&fallback_count=1&cmo=pf%3D1",
	)

	// Redirector itself has no media network and cannot rotate further.
	_, r2_ok := googlevideo_redirector_url(redir)
	testing.expect(t, !r2_ok)

	cdn_mark_bad(primary)
	testing.expect(t, cdn_is_bad(primary))
	testing.expect(t, !cdn_is_bad(fb))
}
