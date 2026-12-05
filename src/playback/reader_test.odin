#+test
package playback

import queue "core:container/queue"
import "core:testing"

@(test)
transport_diagnostics_do_not_include_private_url_parts :: proc(t: ^testing.T) {
	for row in ([]struct {
			url:  cstring,
			host: string,
		}{{"https://cdn.example.invalid/video?sig=private#private", "cdn.example.invalid"}, {"https://user:private@cdn.example.invalid/video?sig=private", ""}, {"http://127.0.0.1:1234/private?sig=private", "127.0.0.1:1234"}, {"https://[::1]/private?sig=private", "[::1]"}, {"private", ""}}) {
		host := transport_host(row.url)
		testing.expect_value(t, host, row.host)
		delete(host)
	}
}
@(test)
http_logs_reject_requests_before_formatting :: proc(t: ^testing.T) {
	testing.expect(t, safe_http_log_format(HTTP_STATISTICS))
	testing.expect(t, safe_http_log_format(HTTP_LATENCY))
	for value in ([]string{"request: %s", "header='%s'", "Opening '%s' for reading", "https://example.invalid/?sig=private", HTTP_STATISTICS + "%s"}) {
		testing.expect(t, !safe_http_log_format(value))
	}
}
@(test)
consuming_packets_updates_bytes_and_clearing_releases_the_tail :: proc(t: ^testing.T) {
	state := State{}
	track := Track {
		state = &state,
		eof   = true,
		end   = 2,
	}
	queue.init(&track.packets)
	defer {clear_track(&track); queue.destroy(&track.packets)}
	for end in ([]f64{1, 2}) {
		p := av_packet_alloc()
		testing.expect(t, p != nil)
		p.size = 4
		queue.push_back(&track.packets, Packet{packet = p, end = end})
		track.queued_bytes += 4
	}
	consume(&track, 1)
	testing.expect(t, queue.len(track.packets) == 1 && track.queued_bytes == 4)
	clear_track(&track)
	testing.expect(t, queue.len(track.packets) == 0 && track.queued_bytes == 0 && !track.eof)
	testing.expect_value(t, ahead(&track, 0), f64(0))
}
@(test)
custom_io_seek_handles_size_and_bounds :: proc(t: ^testing.T) {
	h := Http {
		total    = 100,
		position = 25,
	}
	testing.expect_value(t, http_seek(&h, 0, SEEK_SIZE), i64(100))
	testing.expect_value(t, http_seek(&h, 5, 1), i64(30))
	testing.expect_value(t, http_seek(&h, -10, 2), i64(90))
	testing.expect_value(t, http_seek(&h, -1, 0), i64(ERROR_ARGUMENT))
	testing.expect_value(t, http_seek(&h, 101, 0), i64(ERROR_ARGUMENT))
	testing.expect_value(t, h.position, i64(90))
}
