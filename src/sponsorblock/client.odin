package sponsorblock

import "../http"
import "../model"
import "core:encoding/endian"
import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:math/bits"
import "core:mem"

Segment :: struct {
	start_ms, end_ms, video_duration_ms: f64,
	skipped:                             bool,
}

@(private = "file", rodata)
SHA256_K := [64]u32 {
	0x428a2f98,
	0x71374491,
	0xb5c0fbcf,
	0xe9b5dba5,
	0x3956c25b,
	0x59f111f1,
	0x923f82a4,
	0xab1c5ed5,
	0xd807aa98,
	0x12835b01,
	0x243185be,
	0x550c7dc3,
	0x72be5d74,
	0x80deb1fe,
	0x9bdc06a7,
	0xc19bf174,
	0xe49b69c1,
	0xefbe4786,
	0x0fc19dc6,
	0x240ca1cc,
	0x2de92c6f,
	0x4a7484aa,
	0x5cb0a9dc,
	0x76f988da,
	0x983e5152,
	0xa831c66d,
	0xb00327c8,
	0xbf597fc7,
	0xc6e00bf3,
	0xd5a79147,
	0x06ca6351,
	0x14292967,
	0x27b70a85,
	0x2e1b2138,
	0x4d2c6dfc,
	0x53380d13,
	0x650a7354,
	0x766a0abb,
	0x81c2c92e,
	0x92722c85,
	0xa2bfe8a1,
	0xa81a664b,
	0xc24b8b70,
	0xc76c51a3,
	0xd192e819,
	0xd6990624,
	0xf40e3585,
	0x106aa070,
	0x19a4c116,
	0x1e376c08,
	0x2748774c,
	0x34b0bcb5,
	0x391c0cb3,
	0x4ed8aa4a,
	0x5b9cca4f,
	0x682e6ff3,
	0x748f82ee,
	0x78a5636f,
	0x84c87814,
	0x8cc70208,
	0x90befffa,
	0xa4506ceb,
	0xbef9a3f7,
	0xc67178f2,
}

// Pure-Odin SHA-256 avoids both OpenSSL linking on Android and core:crypto/sha2's
// broken ARM32 NEON SHA intrinsic selection.
@(private = "file")
sha256_bytes :: proc(data: []u8) -> (out: [32]u8) {
	h := [8]u32 {
		0x6a09e667,
		0xbb67ae85,
		0x3c6ef372,
		0xa54ff53a,
		0x510e527f,
		0x9b05688c,
		0x1f83d9ab,
		0x5be0cd19,
	}
	compress :: proc(h: ^[8]u32, block: []u8) {
		w: [64]u32
		for i in 0 ..< 16 {w[i], _ = endian.get_u32(block[i * 4:], .Big)}
		for i in 16 ..< 64 {
			s0 :=
				bits.rotate_left32(w[i - 15], -7) ~
				bits.rotate_left32(w[i - 15], -18) ~
				(w[i - 15] >> 3)
			s1 :=
				bits.rotate_left32(w[i - 2], -17) ~
				bits.rotate_left32(w[i - 2], -19) ~
				(w[i - 2] >> 10)
			w[i] = w[i - 16] + s0 + w[i - 7] + s1
		}
		a, b, c, d, e, f, g, hh := h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7]
		for i in 0 ..< 64 {
			s1 :=
				bits.rotate_left32(e, -6) ~ bits.rotate_left32(e, -11) ~ bits.rotate_left32(e, -25)
			ch := (e & f) ~ ((~e) & g)
			t1 := hh + s1 + ch + SHA256_K[i] + w[i]
			s0 :=
				bits.rotate_left32(a, -2) ~ bits.rotate_left32(a, -13) ~ bits.rotate_left32(a, -22)
			maj := (a & b) ~ (a & c) ~ (b & c)
			t2 := s0 + maj
			hh, g, f, e, d, c, b, a = g, f, e, d + t1, c, b, a, t1 + t2
		}
		h[0] += a; h[1] += b; h[2] += c; h[3] += d
		h[4] += e; h[5] += f; h[6] += g; h[7] += hh
	}
	off := 0
	for off + 64 <= len(data) {
		compress(&h, data[off:off + 64])
		off += 64
	}
	tail: [128]u8
	rem := len(data) - off
	copy(tail[:rem], data[off:])
	tail[rem] = 0x80
	pad_len := rem < 56 ? 64 : 128
	endian.put_u64(tail[pad_len - 8:pad_len], .Big, u64(len(data)) * 8)
	compress(&h, tail[:64])
	if pad_len == 128 {compress(&h, tail[64:128])}
	for v, i in h {endian.put_u32(out[i * 4:], .Big, v)}
	return
}

// The documented four-character prefix avoids sending the exact video ID.
// No submissions, votes, or skip-count requests are sent.
endpoint :: proc(id: string) -> string {
	digest := sha256_bytes(transmute([]u8)id)
	return fmt.aprintf("https://sponsor.ajay.app/api/skipSegments/%02x%02x", digest[0], digest[1])
}

parse :: proc(data, id: string) -> (segments: [dynamic]Segment, valid: bool) {
	arena: mem.Dynamic_Arena
	mem.dynamic_arena_init(&arena)
	defer mem.dynamic_arena_destroy(&arena)
	value, error := json.parse(data, allocator = mem.dynamic_arena_allocator(&arena))
	if error != .None {return nil, false}
	videos, root_valid := value.(json.Array)
	if !root_valid {return nil, false}
	for video in videos {
		entry, entry_valid := video.(json.Object)
		if !entry_valid {continue}
		video_id, _ := entry["videoID"].(json.String)
		if string(video_id) != id {continue}
		items, _ := entry["segments"].(json.Array)
		for item in items {
			object, item_valid := item.(json.Object)
			if !item_valid {continue}
			category, _ := object["category"].(json.String)
			action, _ := object["actionType"].(json.String)
			if category != "sponsor" || action != "skip" {continue}
			times, _ := object["segment"].(json.Array)
			if len(times) != 2 {continue}
			start, a := model.number(times[0])
			end, b := model.number(times[1])
			length, _ := model.number(object["videoDuration"])
			if !a || !b || start < 0 || end <= start {continue}
			append(
				&segments,
				Segment {
					start_ms = start * 1000,
					end_ms = end * 1000,
					video_duration_ms = length * 1000,
				},
			)
		}
	}
	return segments, true
}

fetch :: proc(client: ^http.Client, id: string) -> (segments: [dynamic]Segment) {
	url := endpoint(id)
	defer delete(url)
	response, error := http.request(client, url, timeout_ms = 2000)
	if error != nil {return nil}
	defer delete(response.body)
	if response.status != 200 {return nil} 	// 404 means that there are no segments.
	segments, _ = parse(string(response.body[:]), id)
	return
}

// Shared by the skip action and its timeline markers.
can_skip :: proc(segment: Segment, duration_ms: f64) -> bool {
	return(
		!segment.skipped &&
		segment.start_ms >= 0 &&
		segment.end_ms > segment.start_ms &&
		segment.end_ms <= duration_ms &&
		(segment.video_duration_ms <= 0 ||
				math.abs(segment.video_duration_ms - duration_ms) <= 1000) \
	)
}

// Skip an overlapping group once per playback. This avoids repeating a seek
// on stale media notifications and lets a user intentionally rewind to it.
skip_target :: proc(segments: []Segment, position_ms, duration_ms: f64) -> f64 {
	target := position_ms
	for {
		before := target
		for segment in segments {
			if !can_skip(segment, duration_ms) {continue}
			if segment.start_ms <= target &&
			   segment.end_ms > position_ms {target = max(target, segment.end_ms)}
		}
		if target == before {break}
	}
	return target > position_ms ? target : -1
}
// Find the next eligible group, including a group containing the position.
next_skip :: proc(segments: []Segment, position_ms, duration_ms: f64) -> (from, to: f64) {
	from, to = -1, -1
	for segment in segments {
		if can_skip(segment, duration_ms) &&
		   segment.end_ms > position_ms &&
		   (from < 0 || segment.start_ms < from) {from = segment.start_ms}
	}
	if from >= 0 {to = skip_target(segments, max(from, position_ms), duration_ms)}
	return
}

mark_skipped :: proc(segments: []Segment, from_ms, to_ms: f64) {
	for &segment in segments {
		if segment.start_ms <= to_ms && segment.end_ms > from_ms {segment.skipped = true}
	}
}
