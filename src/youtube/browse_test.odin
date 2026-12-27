#+test
package youtube

import "../model"
import "core:strings"
import "core:testing"

@(test)
home_reads_selected_videos_and_skips_ads_playlists_live_and_duplicates :: proc(t: ^testing.T) {
	data := `{"contents":{"tvBrowseRenderer":{"content":{"tvSecondaryNavRenderer":{"tabs":[
	{"tabRenderer":{"selected":false,"content":{"tileRenderer":{"onSelectCommand":{"watchEndpoint":{"videoId":"C5WDBA2i9nE"}},"header":{"tileHeaderRenderer":{"thumbnailOverlays":[{"thumbnailOverlayTimeStatusRenderer":{"text":{"simpleText":"1:00"}}}]}},"metadata":{"tileMetadataRenderer":{"title":{"simpleText":"not selected"}}}}}}},
	{"tabRenderer":{"selected":true,"content":{"sectionListRenderer":{"contents":[
	{"adSlotRenderer":{"tileRenderer":{"onSelectCommand":{"watchEndpoint":{"videoId":"C5WDBA2i9nE"}}}}},
	{"tileRenderer":{"onSelectCommand":{"browseEndpoint":{"browseId":"VLPL-example"}},"metadata":{"tileMetadataRenderer":{"title":{"simpleText":"A podcast"}}}}},
	{"tileRenderer":{"onSelectCommand":{"watchEndpoint":{"videoId":"DN953UW8iJ8"}},"header":{"tileHeaderRenderer":{"thumbnail":{"thumbnails":[{"url":"https://images.example/cover"}]},"thumbnailOverlays":[{"thumbnailOverlayResumePlaybackRenderer":{"percentDurationWatched":35}},{"thumbnailOverlayTimeStatusRenderer":{"text":{"simpleText":"15:51"}}}]}},"metadata":{"tileMetadataRenderer":{"title":{"simpleText":"A video"},"lines":[{"lineRenderer":{"items":[{"lineItemRenderer":{"text":{"runs":[{"text":"A channel"}]}}}]}}]}}}},
	{"tileRenderer":{"onSelectCommand":{"watchEndpoint":{"videoId":"DN953UW8iJ8"}},"header":{"tileHeaderRenderer":{"thumbnailOverlays":[{"thumbnailOverlayTimeStatusRenderer":{"text":{"simpleText":"15:51"}}}]}},"metadata":{"tileMetadataRenderer":{"title":{"simpleText":"duplicate"}}}}},
	{"tileRenderer":{"onSelectCommand":{"watchEndpoint":{"videoId":"C5WDBA2i9nE"}},"metadata":{"tileMetadataRenderer":{"title":{"simpleText":"live"}}}}}
	],"continuations":[{"nextContinuationData":{"continuation":"next-page"}}]}}}}
	]}}}}}`
	catalog, error, visitor := parse_browse(data, videos_only = true)
	defer model.catalog_destroy(&catalog)
	defer delete(visitor)
	if !testing.expect_value(t, error, .None) {return}
	if !testing.expect_value(t, len(catalog.videos), 1) {return}
	testing.expect_value(t, catalog.videos[0].id, "DN953UW8iJ8")
	testing.expect_value(t, catalog.videos[0].channel, "A channel")
	testing.expect_value(t, catalog.videos[0].watched_percent, f32(35))
	testing.expect_value(t, catalog.videos[0].thumbnail_url, "https://images.example/cover")
	testing.expect_value(t, catalog.continuation, "next-page")
}

@(test)
home_skips_playlists_without_changing_other_feeds_or_continuations :: proc(t: ^testing.T) {
	for prefix in ([]string{`{"contents":{"gridRenderer":`, `{"continuationContents":{"gridContinuation":`, `{"contents":{},"continuationContents":{"gridContinuation":`}) {
		data := strings.concatenate(
			{
				prefix,
				`{"items":[{"tileRenderer":{"onSelectCommand":{"browseEndpoint":{"browseId":"VLPL-example"}},"metadata":{"tileMetadataRenderer":{"title":{"simpleText":"My podcast"}}},"header":{"tileHeaderRenderer":{"thumbnailOverlays":[{"thumbnailOverlayTimeStatusRenderer":{"text":{"simpleText":"12 episodes"}}}]}}}}],"continuations":[{"nextContinuationData":{"continuation":"next-page"}}]}`,
				"}}",
			},
		)
		defer delete(data)
		for videos_only in ([]bool{false, true}) {
			catalog, error, visitor := parse_browse(data, videos_only)
			defer model.catalog_destroy(&catalog)
			defer delete(visitor)
			if !testing.expect_value(t, error, .None) {return}
			testing.expect_value(t, catalog.continuation, "next-page")
			if !testing.expect_value(t, len(catalog.videos), videos_only ? 0 : 1) {return}
			if videos_only {continue}
			testing.expect_value(t, catalog.videos[0].id, "")
			testing.expect_value(t, catalog.videos[0].browse_id, "VLPL-example")
			testing.expect_value(t, catalog.videos[0].duration_label, "12 episodes")
		}
	}
}

@(test)
empty_browse_and_continuation_responses_are_not_transport_errors :: proc(t: ^testing.T) {
	for data in ([]string{`{"contents":{"gridRenderer":{"items":[]}}}`, `{"continuationContents":{"gridContinuation":{"items":[]}}}`}) {
		catalog, error, visitor := parse_browse(data)
		defer model.catalog_destroy(&catalog)
		defer delete(visitor)
		testing.expect_value(t, error, .None)
		testing.expect_value(t, len(catalog.videos), 0)
	}
	for data in ([]string{`{`, `{}`, `{"error":{"code":403}}`}) {
		catalog, error, visitor := parse_browse(data)
		defer model.catalog_destroy(&catalog)
		defer delete(visitor)
		testing.expect_value(t, error, .Invalid_Response)
	}
}

@(test)
browse_cards_read_views_and_the_relative_date :: proc(t: ^testing.T) {
	catalog, error, visitor := parse_browse(
		`{"contents":{"gridRenderer":{"items":[{"tileRenderer":{"onSelectCommand":{"watchEndpoint":{"videoId":"DN953UW8iJ8"}},"metadata":{"tileMetadataRenderer":{"title":{"simpleText":"WAN Show"},"lines":[{"lineRenderer":{"items":[{"lineItemRenderer":{"text":{"runs":[{"text":"Linus Tech Tips"}]}}}]}},{"lineRenderer":{"items":[{"lineItemRenderer":{"text":{"simpleText":"179K views"}}},{"lineItemRenderer":{"text":{"simpleText":"•"}}},{"lineItemRenderer":{"text":{"simpleText":"Streamed 5 months ago"}}}]}}]}},"header":{"tileHeaderRenderer":{"thumbnailOverlays":[{"thumbnailOverlayTimeStatusRenderer":{"text":{"simpleText":"4:19:51"}}}]}}}}]}}}`,
	)
	defer model.catalog_destroy(&catalog)
	defer delete(visitor)
	if !testing.expect_value(t, error, .None) {return}
	if !testing.expect_value(t, len(catalog.videos), 1) {return}
	testing.expect_value(t, catalog.videos[0].channel, "Linus Tech Tips")
	testing.expect_value(t, catalog.videos[0].meta, "179K · Streamed 5 months ago")
	testing.expect_value(t, catalog.videos[0].published_age_s, i64(5 * 30 * 24 * 60 * 60))
}

@(test)
channels_feed_parses_channel_renderers_deduplicates_and_normalizes_avatars :: proc(t: ^testing.T) {
	data := `{"contents":{"gridRenderer":{"items":[
	{"tileRenderer":{"onSelectCommand":{"browseEndpoint":{"browseId":"UC1111111111111111111111"}},"header":{"tileHeaderRenderer":{"thumbnail":{"thumbnails":[{"url":"https://images.example/tile-small","width":88},{"url":"https://images.example/tile-large","width":176}]}}},"metadata":{"tileMetadataRenderer":{"title":{"simpleText":"Channel One"},"lines":[{"lineRenderer":{"items":[{"lineItemRenderer":{"text":{"simpleText":"1.2M subscribers"}}}]}}]}}}},
	{"gridChannelRenderer":{"channelId":"UC2222222222222222222222","title":{"simpleText":"Channel Two"},"thumbnail":{"thumbnails":[{"url":"//yt3.example/proto-rel","width":176},{"url":"http://insecure.example/skip","width":512}]},"subscriberCountText":{"simpleText":"500K subscribers"},"videoCountText":{"simpleText":"120 videos"}}},
	{"channelRenderer":{"channelId":"UC1111111111111111111111","title":{"simpleText":"Duplicate One"}}},
	{"compactChannelRenderer":{"channelId":"UC3333333333333333333333","displayName":{"simpleText":"Channel Three"},"thumbnail":{"thumbnails":[{"url":"https://images.example/compact","width":176}]}}},
	{"lockupViewModel":{"contentType":"LOCKUP_CONTENT_TYPE_CHANNEL","contentId":"UC4444444444444444444444","metadata":{"lockupMetadataViewModel":{"title":{"content":"Channel Four"},"metadata":{"contentMetadataViewModel":{"metadataRows":[{"metadataParts":[{"text":{"content":"@chfour"}},{"text":{"content":"90K subscribers"}}]}]}}}},"contentImage":{"avatarViewModel":{"image":{"sources":[{"url":"https://images.example/lockup","width":176}]}}}}}
	],"continuations":[{"nextContinuationData":{"continuation":"channels-next"}}]}}}`
	catalog, error, visitor := parse_browse(data, channels_only = true)
	defer model.catalog_destroy(&catalog)
	defer delete(visitor)
	if !testing.expect_value(t, error, .None) {return}
	testing.expect_value(t, catalog.continuation, "channels-next")
	if !testing.expect_value(t, len(catalog.videos), 4) {return}
	testing.expect_value(t, catalog.videos[0].browse_id, "UC1111111111111111111111")
	testing.expect_value(t, catalog.videos[0].title, "Channel One")
	testing.expect_value(t, catalog.videos[0].avatar_url, "https://images.example/tile-large")
	testing.expect_value(t, catalog.videos[0].meta, "1.2M subscribers")
	testing.expect(t, model.video_is_channel(catalog.videos[0]))
	testing.expect_value(t, catalog.videos[1].browse_id, "UC2222222222222222222222")
	testing.expect_value(t, catalog.videos[1].avatar_url, "https://yt3.example/proto-rel")
	testing.expect_value(t, catalog.videos[1].meta, "500K subscribers · 120 videos")
	testing.expect_value(t, catalog.videos[2].title, "Channel Three")
	testing.expect_value(t, catalog.videos[3].title, "Channel Four")
	testing.expect_value(t, catalog.videos[3].meta, "@chfour · 90K subscribers")
}

@(test)
guide_fallback_extracts_subscribed_channels_including_collapsible_items :: proc(t: ^testing.T) {
	data := `{"items":[{"guideSubscriptionsSectionRenderer":{"items":[
	{"guideEntryRenderer":{"formattedTitle":{"simpleText":"Guide One"},"navigationEndpoint":{"browseEndpoint":{"browseId":"UCaaaaaaaaaaaaaaaaaaaaaa"}},"thumbnail":{"thumbnails":[{"url":"https://images.example/g1","width":88}]}}},
	{"guideCollapsibleEntryRenderer":{"expandableItems":[
		{"guideEntryRenderer":{"formattedTitle":{"simpleText":"Guide Two"},"navigationEndpoint":{"browseEndpoint":{"browseId":"UCbbbbbbbbbbbbbbbbbbbbbb"}},"thumbnail":{"thumbnails":[{"url":"//yt3.example/g2","width":88}]}}}
	]}}
	]}}]}`
	catalog, error, visitor := parse_guide_channels(data)
	defer model.catalog_destroy(&catalog)
	defer delete(visitor)
	if !testing.expect_value(t, error, .None) {return}
	if !testing.expect_value(t, len(catalog.videos), 2) {return}
	testing.expect_value(t, catalog.videos[0].browse_id, "UCaaaaaaaaaaaaaaaaaaaaaa")
	testing.expect_value(t, catalog.videos[0].title, "Guide One")
	testing.expect_value(t, catalog.videos[1].browse_id, "UCbbbbbbbbbbbbbbbbbbbbbb")
	testing.expect_value(t, catalog.videos[1].avatar_url, "https://yt3.example/g2")
}

@(test)
subscriptions_skip_most_relevant_and_shorts_shelves :: proc(t: ^testing.T) {
	data := `{"contents":{"sectionListRenderer":{"contents":[
	{"shelfRenderer":{"headerRenderer":{"shelfHeaderRenderer":{"title":{"simpleText":"Most relevant"}}},"content":{"horizontalListRenderer":{"items":[
		{"tileRenderer":{"onSelectCommand":{"watchEndpoint":{"videoId":"oldRel12345"}},"header":{"tileHeaderRenderer":{"thumbnailOverlays":[{"thumbnailOverlayTimeStatusRenderer":{"text":{"simpleText":"10:00"}}}]}},"metadata":{"tileMetadataRenderer":{"title":{"simpleText":"Old Relevant"}}}}} 
	]}}}},
	{"shelfRenderer":{"tvhtml5Metadata":{"retainShelfIndex":true},"content":{"horizontalListRenderer":{"items":[
		{"tileRenderer":{"onSelectCommand":{"watchEndpoint":{"videoId":"newSub12345"}},"header":{"tileHeaderRenderer":{"thumbnailOverlays":[{"thumbnailOverlayTimeStatusRenderer":{"text":{"simpleText":"8:00"}}}]}},"metadata":{"tileMetadataRenderer":{"title":{"simpleText":"Latest Sub"}}}}}
	]}}}},
	{"shelfRenderer":{"tvhtml5ShelfRendererType":"TVHTML5_SHELF_RENDERER_TYPE_SHORTS","content":{"horizontalListRenderer":{"items":[
		{"tileRenderer":{"onSelectCommand":{"watchEndpoint":{"videoId":"shrt1234567"}},"header":{"tileHeaderRenderer":{"thumbnailOverlays":[{"thumbnailOverlayTimeStatusRenderer":{"text":{"simpleText":"0:30"}}}]}},"metadata":{"tileMetadataRenderer":{"title":{"simpleText":"A Short"}}}}}
	]}}}}
	]}}}`
	catalog, error, visitor := parse_browse(data, subscriptions = true)
	defer model.catalog_destroy(&catalog)
	defer delete(visitor)
	if !testing.expect_value(t, error, .None) {return}
	if !testing.expect_value(t, len(catalog.videos), 1) {return}
	testing.expect_value(t, catalog.videos[0].id, "newSub12345")

	// Continuations without retainShelfIndex keep normal shelves while still skipping Shorts.
	cont := `{"continuationContents":{"sectionListContinuation":{"contents":[
	{"shelfRenderer":{"content":{"horizontalListRenderer":{"items":[
		{"tileRenderer":{"onSelectCommand":{"watchEndpoint":{"videoId":"contSub1234"}},"header":{"tileHeaderRenderer":{"thumbnailOverlays":[{"thumbnailOverlayTimeStatusRenderer":{"text":{"simpleText":"5:00"}}}]}},"metadata":{"tileMetadataRenderer":{"title":{"simpleText":"Page Two"}}}}}
	]}}}},
	{"shelfRenderer":{"tvhtml5ShelfRendererType":"TVHTML5_SHELF_RENDERER_TYPE_SHORTS","content":{"horizontalListRenderer":{"items":[
		{"tileRenderer":{"onSelectCommand":{"watchEndpoint":{"videoId":"shrt2345678"}},"header":{"tileHeaderRenderer":{"thumbnailOverlays":[{"thumbnailOverlayTimeStatusRenderer":{"text":{"simpleText":"0:20"}}}]}},"metadata":{"tileMetadataRenderer":{"title":{"simpleText":"Short Two"}}}}}
	]}}}}
	]}}}`
	next, next_err, next_visitor := parse_browse(cont, subscriptions = true)
	defer model.catalog_destroy(&next)
	defer delete(next_visitor)
	if !testing.expect_value(t, next_err, .None) {return}
	if !testing.expect_value(t, len(next.videos), 1) {return}
	testing.expect_value(t, next.videos[0].id, "contSub1234")
}

@(test)
browse_cards_read_compact_tv_views_and_dates :: proc(t: ^testing.T) {
	data := `{"contents":{"gridRenderer":{"items":[{"tileRenderer":{"onSelectCommand":{"watchEndpoint":{"videoId":"DN953UW8iJ8"}},"header":{"tileHeaderRenderer":{"thumbnailOverlays":[{"thumbnailOverlayTimeStatusRenderer":{"text":{"simpleText":"15:51"}}}]}},"metadata":{"tileMetadataRenderer":{"title":{"simpleText":"Compact card"},"lines":[{"lineRenderer":{"items":[{"lineItemRenderer":{"text":{"simpleText":"A channel"}}},{"lineItemRenderer":{"text":{"simpleText":" \u00a0 "}}},{"lineItemRenderer":{"icon":{"iconType":"PLAY_ARROW_OUTLINED"}}},{"lineItemRenderer":{"text":{"simpleText":"51K"}}},{"lineItemRenderer":{"text":{"simpleText":" \u00a0 "}}},{"lineItemRenderer":{"text":{"simpleText":"8d ago"}}}]}}]}}}}]}}}`
	catalog, error, visitor := parse_browse(data)
	defer model.catalog_destroy(&catalog)
	defer delete(visitor)
	if !testing.expect_value(t, error, .None) {return}
	if !testing.expect_value(t, len(catalog.videos), 1) {return}
	testing.expect_value(t, catalog.videos[0].channel, "A channel")
	testing.expect(t, catalog.videos[0].has_views)
	testing.expect_value(t, catalog.videos[0].meta, "51K · 8d ago")
	testing.expect_value(t, catalog.videos[0].published_age_s, i64(8 * 24 * 60 * 60))
}
