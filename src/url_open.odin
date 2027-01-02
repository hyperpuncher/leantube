package main

import "./model"
import yt "./youtube"
import "core:net"
import "core:strconv"
import "core:strings"
import sdl "vendor:sdl3"

Parsed_Link_Kind :: enum {
	None,
	Video,
	Playlist,
	Channel,
}

Parsed_Link :: struct {
	kind:        Parsed_Link_Kind,
	id:          string,
	position_ms: f64,
}

@(private = "file")
extract_http_token :: proc(raw: string) -> string {
	trimmed := strings.trim_space(raw)
	for prefix in ([2]string{"https://", "http://"}) {
		if idx := strings.index(trimmed, prefix); idx >= 0 {
			rest := trimmed[idx:]
			for r, i in rest {
				if r == ' ' ||
				   r == '\t' ||
				   r == '\n' ||
				   r == '\r' ||
				   r == '<' ||
				   r == '>' ||
				   r == '"' {
					return rest[:i]
				}
			}
			return rest
		}
	}
	return trimmed
}

@(private = "file")
parse_timestamp_seconds :: proc(raw: string) -> f64 {
	if raw == "" {return 0}
	if secs, ok := strconv.parse_int(raw, 10); ok && secs >= 0 {
		return f64(secs)
	}
	total: f64
	num: int
	has_digit := false
	for i in 0 ..< len(raw) {
		ch := raw[i]
		if ch >= '0' && ch <= '9' {
			num = num * 10 + int(ch - '0')
			has_digit = true
			continue
		}
		if !has_digit {return 0}
		switch ch {
		case 'h', 'H':
			total += f64(num) * 3600
		case 'm', 'M':
			total += f64(num) * 60
		case 's', 'S':
			total += f64(num)
		case:
			return 0
		}
		num = 0
		has_digit = false
	}
	if has_digit {total += f64(num)}
	return total
}

parse_youtube_link :: proc(raw: string) -> Parsed_Link {
	token := extract_http_token(raw)
	if token == "" {return {}}
	if yt.video_id_valid(token) {
		return {kind = .Video, id = token}
	}
	scheme, host, raw_path, queries, _ := net.split_url(token, context.temp_allocator)
	if scheme != "https" && scheme != "http" {return {}}
	path := strings.trim_prefix(raw_path, "/")
	host_lower := strings.to_lower(host, context.temp_allocator)
	pos_ms := parse_timestamp_seconds(queries["t"]) * 1000
	if pos_ms == 0 {
		pos_ms = parse_timestamp_seconds(queries["start"]) * 1000
	}

	if host_lower == "youtu.be" || host_lower == "www.youtu.be" {
		seg := path
		if slash := strings.index_byte(seg, '/'); slash >= 0 {seg = seg[:slash]}
		if yt.video_id_valid(seg) {
			return {kind = .Video, id = seg, position_ms = pos_ms}
		}
		return {}
	}
	if host_lower != "youtube.com" &&
	   host_lower != "www.youtube.com" &&
	   host_lower != "m.youtube.com" &&
	   host_lower != "music.youtube.com" {
		return {}
	}
	if path == "watch" {
		if v := queries["v"]; yt.video_id_valid(v) {
			return {kind = .Video, id = v, position_ms = pos_ms}
		}
	}
	for prefix in ([3]string{"shorts/", "live/", "embed/"}) {
		if strings.has_prefix(path, prefix) {
			seg := path[len(prefix):]
			if slash := strings.index_byte(seg, '/'); slash >= 0 {seg = seg[:slash]}
			if yt.video_id_valid(seg) {
				return {kind = .Video, id = seg, position_ms = pos_ms}
			}
		}
	}
	if path == "playlist" {
		if list := queries["list"]; len(list) >= 2 {
			return {kind = .Playlist, id = list}
		}
	}
	if strings.has_prefix(path, "channel/") {
		seg := path[len("channel/"):]
		if slash := strings.index_byte(seg, '/'); slash >= 0 {seg = seg[:slash]}
		if strings.has_prefix(seg, "UC") && len(seg) >= 4 {
			return {kind = .Channel, id = seg}
		}
	}
	return {}
}

open_video_by_id :: proc(id: string, position_ms: f64 = 0, start_paused: bool = false) {
	clear_catalog()
	append(&catalog.videos, model.Video{id = strings.clone(id), title = strings.clone(id)})
	resize(&textures, 1)
	resize(&card_avatars, 1)
	selected = 0
	resolve_selected(position_ms, start_paused)
}

open_youtube_link :: proc(raw: string, window: ^sdl.Window = nil) -> bool {
	link := parse_youtube_link(raw)
	if link.kind == .None {return false}
	if search.editing {finish_search_input(window)}
	close_login_screen()
	close_card_menu()
	close_settings()
	close_channel_sort()
	auth.menu_open = false
	stop_playback()
	switch link.kind {
	case .Video:
		open_video_by_id(link.id, link.position_ms, false)
	case .Playlist:
		if strings.has_prefix(link.id, "VL") {
			start_browse(link.id)
		} else {
			start_browse(strings.concatenate({"VL", link.id}, context.temp_allocator))
		}
	case .Channel:
		start_browse(link.id)
	case .None:
		return false
	}
	dirty = true
	return true
}
