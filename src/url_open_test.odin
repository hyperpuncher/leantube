#+test
package main

import "core:testing"

@(test)
youtube_link_parsing_covers_video_playlist_channel_and_share_text :: proc(t: ^testing.T) {
	v := parse_youtube_link("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=1m30s")
	testing.expect_value(t, v.kind, Parsed_Link_Kind.Video)
	testing.expect_value(t, v.id, "dQw4w9WgXcQ")
	testing.expect_value(t, v.position_ms, 90000.0)

	short := parse_youtube_link("Check this out https://youtu.be/dQw4w9WgXcQ?t=42")
	testing.expect_value(t, short.kind, Parsed_Link_Kind.Video)
	testing.expect_value(t, short.id, "dQw4w9WgXcQ")
	testing.expect_value(t, short.position_ms, 42000.0)

	shorts := parse_youtube_link("https://m.youtube.com/shorts/dQw4w9WgXcQ?feature=share")
	testing.expect_value(t, shorts.kind, Parsed_Link_Kind.Video)
	testing.expect_value(t, shorts.id, "dQw4w9WgXcQ")

	pl := parse_youtube_link("https://youtube.com/playlist?list=PL1234567890")
	testing.expect_value(t, pl.kind, Parsed_Link_Kind.Playlist)
	testing.expect_value(t, pl.id, "PL1234567890")

	ch := parse_youtube_link("https://www.youtube.com/channel/UCXuqSBlHAE6Xw-yeJA0Tunw/videos")
	testing.expect_value(t, ch.kind, Parsed_Link_Kind.Channel)
	testing.expect_value(t, ch.id, "UCXuqSBlHAE6Xw-yeJA0Tunw")

	bad := parse_youtube_link("https://example.com/watch?v=dQw4w9WgXcQ")
	testing.expect_value(t, bad.kind, Parsed_Link_Kind.None)
}
