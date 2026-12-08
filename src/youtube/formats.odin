package youtube

import "../model"
import "core:encoding/json"
import "core:mem"
import "core:slice"
import "core:strings"

Video_Limit :: struct {
	codec:              string,
	width, height, fps: int,
}

video_codec :: proc(mime: string) -> string {
	if !strings.has_prefix(mime, "video/") {return ""}
	for pair in ([][2]string{{"av01", "av1"}, {"vp09", "vp9"}, {"vp9", "vp9"}, {"avc1", "h264"}, {"hvc1", "hevc"}, {"hev1", "hevc"}}) {
		if strings.contains(mime, pair[0]) {return pair[1]}
	}
	return ""
}

supported_video :: proc(codec: string, width, height, fps: int, limits: []Video_Limit) -> bool {
	if codec == "" || width <= 0 || height <= 0 || fps <= 0 {return false}
	if limits == nil {return true} 	// Host tools do not have LG capabilities.
	for limit in limits {
		if limit.codec == codec {
			return width <= limit.width && height <= limit.height && fps <= limit.fps
		}
	}
	return false
}

@(private = "file")
better_video :: proc(a, b: Video_Quality) -> bool {
	area_a, area_b := i64(a.width) * i64(a.height), i64(b.width) * i64(b.height)
	if area_a != area_b {return area_a > area_b}
	if a.fps != b.fps {return a.fps > b.fps}
	if a.hdr != b.hdr {return a.hdr}
	return a.bitrate > b.bitrate
}

// Pick the highest quality within max_height, or the highest overall when max_height <= 0.
// Falls back to the lowest available stream if every stream exceeds max_height.
select_quality_index :: proc(qualities: []Video_Quality, max_height: int) -> int {
	if len(qualities) == 0 {return -1}
	if max_height <= 0 {return 0}
	for q, i in qualities {
		if model.quality_bucket(q.width, q.height) <= max_height {return i}
	}
	return len(qualities) - 1
}

// Return separate direct sources and all supported quality tiers. Returned strings remain owned by the caller.
parse_player :: proc(
	data: string,
	limits: []Video_Limit = nil,
	max_height: int = 0,
	allow_opus: bool = false,
) -> (
	stream: Stream,
	error: Error,
) {
	arena: mem.Dynamic_Arena
	defer mem.dynamic_arena_destroy(&arena)
	value, err := parse_json(data, &arena)
	if err != .None {return {}, .Invalid_Response}
	status, _ := field(field(value, "playabilityStatus"), "status").(json.String)
	if status != "OK" {return {}, .Unavailable}
	adaptive, _ := field(field(value, "streamingData"), "adaptiveFormats").(json.Array)
	combined, _ := field(field(value, "streamingData"), "formats").(json.Array)
	audio := original_audio(adaptive, allow_opus)
	if audio.url == "" {
		// Some responses expose AAC only in a combined stream. Read its audio
		// without reducing the independently selected video quality.
		for format in combined {
			mime, _ := field(format, "mimeType").(json.String)
			url, _ := field(format, "url").(json.String)
			if strings.has_prefix(string(url), "https://") &&
			   strings.contains(string(mime), "mp4a.40.2") {
				audio.url = strings.clone(string(url)); break
			}
		}
	}
	if audio.url == "" {return {}, .No_Direct_Stream}

	// Keep the best supported stream per resolution bucket.
	buckets := make(map[int]Video_Quality)
	defer delete(buckets)
	for formats in ([]json.Array{adaptive, combined}) {
		for format in formats {
			url, _ := field(format, "url").(json.String)
			mime, _ := field(format, "mimeType").(json.String)
			width, _ := numeric(field(format, "width"))
			height, _ := numeric(field(format, "height"))
			fps, _ := numeric(field(format, "fps"))
			bitrate, _ := numeric(field(format, "bitrate"))
			codec := video_codec(string(mime))
			drm, _ := field(format, "drmFamilies").(json.Array)
			if len(drm) > 0 ||
			   !strings.has_prefix(string(url), "https://") ||
			   !supported_video(codec, int(width), int(height), int(fps), limits) {continue}
			transfer, _ := field(
				field(format, "colorInfo"),
				"transferCharacteristics",
			).(json.String)
			transfer_name := strings.trim_prefix(
				string(transfer),
				"COLOR_TRANSFER_CHARACTERISTICS_",
			)
			hdr := transfer_name == "SMPTEST2084" || transfer_name == "ARIB_STD_B67"
			candidate := Video_Quality {
				url     = string(url),
				width   = int(width),
				height  = int(height),
				fps     = int(fps),
				bitrate = int(bitrate),
				is_pq   = transfer_name == "SMPTEST2084",
				hdr     = hdr,
			}
			bucket := model.quality_bucket(candidate.width, candidate.height)
			if existing, found := buckets[bucket]; !found || better_video(candidate, existing) {
				buckets[bucket] = candidate
			}
		}
	}
	if len(buckets) == 0 {delete(audio.url); return {}, .No_Direct_Stream}

	stream.qualities = make([dynamic]Video_Quality, 0, len(buckets))
	for _, q in buckets {
		owned := q
		owned.url = strings.clone(q.url)
		append(&stream.qualities, owned)
	}
	slice.cold_sort_by(stream.qualities[:], proc(a, b: Video_Quality) -> bool {
		ba := model.quality_bucket(a.width, a.height)
		bb := model.quality_bucket(b.width, b.height)
		if ba != bb {return ba > bb}
		return better_video(a, b)
	})
	chosen := stream.qualities[select_quality_index(stream.qualities[:], max_height)]
	stream.url = strings.clone(chosen.url)
	stream.width, stream.height, stream.fps = chosen.width, chosen.height, chosen.fps
	stream.is_pq = chosen.is_pq
	stream.audio_url = audio.url
	channel_id, _ := field(field(value, "videoDetails"), "channelId").(json.String)
	stream.channel_id = strings.clone(string(channel_id))
	title, _ := field(field(value, "videoDetails"), "title").(json.String)
	stream.title = strings.clone(string(title))
	seconds, _ := numeric(field(field(value, "videoDetails"), "lengthSeconds"))
	if seconds > 0 {stream.duration_ms = seconds * 1000}
	return
}
