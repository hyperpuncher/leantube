package youtube

import "../http"
import "../model"
import "core:encoding/json"
import "core:mem"
import "core:strings"

browse :: proc(
	client: ^http.Client,
	id: string,
	continuation: string = "",
	params: string = "",
	filter: string = "",
	visitor_data: string = "",
) -> (
	model.Catalog,
	Error,
	string,
) {
	if strings.has_prefix(id, "UC") {
		return channel_browse(client, id, params, continuation, filter, visitor_data)
	}
	request := struct {
		ctx:          struct {
			client: Client_Context,
		} `json:"context"`,
		browseId:     string `json:",omitempty"`,
		continuation: string `json:",omitempty"`,
	} {
		ctx = {
			client = {
				clientName = "TVHTML5",
				clientVersion = TV_VERSION,
				hl = "en",
				gl = "US",
				userAgent = TV_AGENT,
				visitorData = visitor_data,
			},
		},
		browseId = continuation == "" ? id : "",
		continuation = continuation,
	}
	body, err := json.marshal(request)
	if err != nil {return {}, .Invalid_Response, ""}
	defer delete(body)
	response, error := api_post(client, "browse", body, .TV)
	if error != .None {return {}, error, ""}
	defer delete(response.body)
	return parse_browse(string(response.body[:]), videos_only = id == "FEwhat_to_watch")
}

parse_browse :: proc(
	data: string,
	videos_only: bool = false,
) -> (
	catalog: model.Catalog,
	error: Error,
	visitor: string,
) {
	arena: mem.Dynamic_Arena
	defer mem.dynamic_arena_destroy(&arena)
	value, err := parse_json(data, &arena)
	if err != .None {return {}, .Invalid_Response, ""}
	contents := feed_contents(value)
	if contents == nil {return {}, .Invalid_Response, ""}
	if text, ok := field(field(value, "responseContext"), "visitorData").(json.String); ok {
		visitor = strings.clone(string(text))
	}
	collect_tiles(contents, &catalog, videos_only)
	catalog.continuation = browse_continuation(contents)
	return
}

collect_tiles :: proc(value: json.Value, catalog: ^model.Catalog, videos_only: bool = false) {
	#partial switch item in value {
	case json.Array:
		for child in item {collect_tiles(child, catalog, videos_only)}
	case json.Object:
		// Ads and navigation tabs are not feed cards. Only the selected tab's
		// content is a feed; its sibling tabs can contain unrelated channel data.
		if item["adSlotRenderer"] != nil || item["inFeedAdLayoutRenderer"] != nil {return}
		if tab := item["tabRenderer"]; tab != nil {
			selected, _ := field(tab, "selected").(json.Boolean)
			if bool(selected) {collect_tiles(field(tab, "content"), catalog, videos_only)}
			return
		}
		if tile := item["tileRenderer"]; tile != nil {
			card := parse_tile(tile, videos_only)
			if card.id == "" && card.browse_id == "" {return}
			for existing in catalog.videos {
				if existing.id == card.id && existing.browse_id == card.browse_id {
					model.video_destroy(&card)
					return
				}
			}
			append(&catalog.videos, card)
			return
		}
		for _, child in item {collect_tiles(child, catalog, videos_only)}
	}
}

parse_tile :: proc(tile: json.Value, videos_only: bool) -> (card: model.Video) {
	command := field(tile, "onSelectCommand")
	id, _ := field(field(command, "watchEndpoint"), "videoId").(json.String)
	browse_id, _ := field(field(command, "browseEndpoint"), "browseId").(json.String)
	playlist := strings.has_prefix(string(browse_id), "VL")
	if playlist && videos_only {return}
	if !playlist && !video_id_valid(string(id)) {return}
	header := field(field(tile, "header"), "tileHeaderRenderer")
	stamp: string
	overlays, _ := field(header, "thumbnailOverlays").(json.Array)
	for overlay in overlays {
		if status := field(overlay, "thumbnailOverlayTimeStatusRenderer"); status != nil {
			stamp = text(field(status, "text"))
			break
		}
	}
	ms := playlist ? 0 : duration(stamp)
	if !playlist && ms <= 0 {delete(stamp); return}
	metadata := field(field(tile, "metadata"), "tileMetadataRenderer")
	title := text(field(metadata, "title"))
	if title == "" {delete(stamp); return}
	card = {
		id              = strings.clone(string(id)),
		watched_percent = playlist ? 0 : watched_percent(field(header, "thumbnailOverlays")),
		watch_later     = watch_later_state(field(header, "thumbnailOverlays")),
		browse_id       = playlist ? strings.clone(string(browse_id)) : "",
		title           = title,
		duration_label  = stamp,
		duration_ms     = ms,
	}
	if !playlist {read_resume_position(&card, command)}
	labels: [dynamic]string
	defer {
		for label in labels {delete(label)}
		delete(labels)
	}
	lines, _ := field(metadata, "lines").(json.Array)
	for line in lines {
		items, _ := field(field(line, "lineRenderer"), "items").(json.Array)
		for item in items {
			label := text(field(field(item, "lineItemRenderer"), "text"))
			if label != "" {append(&labels, label)}
		}
	}
	fill_card_labels(&card, labels[:])
	card.actions = parse_card_actions(field(tile, "onLongPressCommand"))
	card.avatar_url = card_avatar(metadata)
	thumbnails, _ := field(field(header, "thumbnail"), "thumbnails").(json.Array)
	for thumbnail in thumbnails {
		if url, ok := field(thumbnail, "url").(json.String);
		   ok && strings.has_prefix(string(url), "https://") {
			card.thumbnail_url = string(url)
		}
	}
	card.thumbnail_url = strings.clone(card.thumbnail_url)
	return
}

browse_continuation :: proc(value: json.Value) -> string {
	#partial switch item in value {
	case json.Array:
		for child in item {
			if token := browse_continuation(child); token != "" {return token}
		}
	case json.Object:
		if item["adSlotRenderer"] != nil ||
		   item["tileRenderer"] != nil ||
		   item["lockupViewModel"] != nil ||
		   item["chipViewModel"] != nil ||
		   item["listItemViewModel"] != nil ||
		   item["menuRenderer"] != nil {return ""}
		if node := item["continuationItemRenderer"]; node != nil {
			token, _ := field(
				field(field(node, "continuationEndpoint"), "continuationCommand"),
				"token",
			).(json.String)
			return strings.clone(string(token))
		}
		if tab := item["tabRenderer"]; tab != nil {
			selected, _ := field(tab, "selected").(json.Boolean)
			if bool(selected) {return browse_continuation(field(tab, "content"))}
			return ""
		}
		continuations, _ := item["continuations"].(json.Array)
		for entry in continuations {
			if token, ok := field(
				   field(entry, "nextContinuationData"),
				   "continuation",
			   ).(json.String); ok {
				return strings.clone(string(token))
			}
		}
		for _, child in item {
			if token := browse_continuation(child); token != "" {return token}
		}
	}
	return ""
}
