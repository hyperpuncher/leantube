#+build linux:default amd64, linux:default arm64
package main

import clay "../vendor/clay"
import "./model"
import yt "./youtube"
import "core:fmt"
import "core:os"
import "core:strings"
import sdl "vendor:sdl3"

check_settings_ui :: proc(renderer: ^sdl.Renderer, surface: ^sdl.Surface) {
	saved_config := app_config
	saved_dir := config_directory
	dir := fmt.aprintf("/tmp/leantube-ui-config-%s", os.args[1])
	path := fmt.aprintf("%s/config.json", dir)
	defer {
		close_settings()
		app_config = saved_config
		config_directory = saved_dir
		_ = os.remove(path)
		_ = os.remove(dir)
		delete(path)
		delete(dir)
	}
	config_directory = dir
	reset_config()

	open_settings()
	snapshot(renderer, surface, "settings")
	menu := clay.GetElementData(clay.ID("settings-menu"))
	assert(menu.found && menu.boundingBox.width > 0 && menu.boundingBox.height > 0)
	assert(menu.boundingBox.x >= 0 && menu.boundingBox.y >= 0)
	assert(menu.boundingBox.x + menu.boundingBox.width <= view_width)
	assert(menu.boundingBox.y + menu.boundingBox.height <= view_height)

	// Cycle default section and default quality via keyboard.
	assert(settings_selected == 0)
	key(sdl.K_RIGHT)
	assert(app_config.default_section != .Subscriptions)
	key(sdl.K_DOWN)
	assert(settings_selected == 1)
	key(sdl.K_RIGHT)
	assert(app_config.default_quality == .P2160)

	// Move Subscriptions up above Search and hide Search.
	key(sdl.K_DOWN)
	assert(settings_selected == 2)
	key(sdl.K_RETURN)
	assert(!config_section_visible(.Search))
	key(sdl.K_DOWN)
	key(sdl.K_LEFT)
	assert(app_config.sections[0].id == .Subscriptions)
	assert(render(renderer))
	assert(!clay.GetElementData(clay.ID("navigation-item", u32(Navigation.Search))).found)

	key(sdl.K_AC_BACK)
	assert(!settings_open)
}

check_channels_ui :: proc(renderer: ^sdl.Renderer, surface: ^sdl.Surface) {
	saved_catalog := catalog
	saved_textures := textures
	saved_avatars := card_avatars
	saved_selected := selected
	saved_rail := rail_active
	catalog = {}
	textures = nil
	card_avatars = nil
	defer {
		clear_catalog()
		catalog = saved_catalog
		textures = saved_textures
		card_avatars = saved_avatars
		selected = saved_selected
		rail_active = saved_rail
		catalog_revision += 1
		labels_release()
		library_focus_pending = true
	}

	count := 9
	resize(&textures, count)
	resize(&card_avatars, count)
	for i in 0 ..< count {
		append(
			&catalog.videos,
			model.Video {
				browse_id = fmt.aprintf("UCchannel%014d", i),
				title = fmt.aprintf("Subscribed Channel %d", i + 1),
				meta = strings.clone("1.2M subscribers · 420 videos"),
				cover_index = i,
			},
		)
		card_avatars[i] = load_texture(renderer, "tests/ui/cover.webp")
		assert(card_avatars[i] != nil)
	}
	selected = 0
	rail_active = .Channels
	catalog_revision += 1
	labels_release()
	library_focus_pending = true
	snapshot(renderer, surface, "channels")

	first := clay.GetElementData(clay.ID("video", 0))
	avatar := clay.GetElementData(clay.ID("channel-card-avatar", 0))
	assert(first.found && avatar.found)
	assert(avatar.boundingBox.width == avatar.boundingBox.height)
	assert(first.boundingBox.height < scaled(140), "channel cards should stay compact")
}

check_quality_ui :: proc(renderer: ^sdl.Renderer, surface: ^sdl.Surface) {
	// Single-quality streams must not open a 1-item quality menu.
	single := yt.Stream {
		url    = strings.clone("https://media.example/720"),
		width  = 1280,
		height = 720,
		fps    = 30,
	}
	append(
		&single.qualities,
		yt.Video_Quality {
			url = strings.clone("https://media.example/720"),
			width = 1280,
			height = 720,
			fps = 30,
		},
	)
	set_player_stream_qualities(&single)
	yt.stream_destroy(&single)
	key(sdl.K_M)
	assert(!quality_menu, "single-quality stream must not open quality selector")

	stream := yt.Stream {
		url    = strings.clone("https://media.example/2160"),
		width  = 3840,
		height = 2160,
		fps    = 60,
		is_pq  = true,
	}
	append(
		&stream.qualities,
		yt.Video_Quality {
			url = strings.clone("https://media.example/2160"),
			width = 3840,
			height = 2160,
			fps = 60,
			is_pq = true,
			hdr = true,
		},
		yt.Video_Quality {
			url = strings.clone("https://media.example/1080"),
			width = 1920,
			height = 1080,
			fps = 60,
		},
		yt.Video_Quality {
			url = strings.clone("https://media.example/720"),
			width = 1280,
			height = 720,
			fps = 30,
		},
		yt.Video_Quality {
			url = strings.clone("https://media.example/480"),
			width = 854,
			height = 480,
			fps = 30,
		},
	)
	set_player_stream_qualities(&stream)
	yt.stream_destroy(&stream)
	defer clear_player_qualities()

	assert(render(renderer))
	qbtn := clay.GetElementData(clay.ID("quality"))
	assert(qbtn.found && qbtn.boundingBox.width > 0)
	key(sdl.K_M)
	assert(quality_menu && player_controls_visible())
	snapshot(renderer, surface, "player-quality")
	qmenu := clay.GetElementData(clay.ID("quality-menu"))
	assert(qmenu.found && qmenu.boundingBox.x >= 0 && qmenu.boundingBox.y >= 0)
	assert(qmenu.boundingBox.x + qmenu.boundingBox.width <= view_width)
	assert(qmenu.boundingBox.y + qmenu.boundingBox.height <= view_height)

	// Move down to 720p and apply it.
	key(sdl.K_DOWN)
	key(sdl.K_DOWN)
	key(sdl.K_RETURN)
	apply_pending_quality(renderer)
	assert(!quality_menu)
	assert(stream_width == 1280 && stream_height == 720)
	assert(player_quality_index == 2)
}
