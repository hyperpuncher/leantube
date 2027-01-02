package main

import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strings"

Quality_Preference :: enum {
	Best,
	P2160,
	P1440,
	P1080,
	P720,
	P480,
	P360,
}

QUALITY_PREFS := [Quality_Preference]struct {
	key, label: string,
	max_height: int,
} {
	.Best  = {"best", "Best", 0},
	.P2160 = {"2160p", "2160p", 2160},
	.P1440 = {"1440p", "1440p", 1440},
	.P1080 = {"1080p", "1080p", 1080},
	.P720  = {"720p", "720p", 720},
	.P480  = {"480p", "480p", 480},
	.P360  = {"360p", "360p", 360},
}

// webOS Starfish hardware audio supports 0.5x-2x; Linux mpv and Android Media3 support 0.25x-4x.
IS_WEBOS :: ODIN_ARCH == .arm32 && ODIN_PLATFORM_SUBTARGET == .Default
SPEED_MIN_PCT :: 50 when IS_WEBOS else 25
SPEED_MAX_PCT :: 200 when IS_WEBOS else 400

MIN_SPEED_OPTIONS := [?]int{50, 75, 100} when IS_WEBOS else [?]int{25, 50, 75, 100}
MAX_SPEED_OPTIONS := [?]int{125, 150, 175, 200} when IS_WEBOS else [?]int{150, 200, 250, 300, 400}

Speed_Step :: enum {
	S05,
	S10,
	S25,
	S50,
}

SPEED_STEPS := [Speed_Step]struct {
	key, label: string,
	pct:        int,
} {
	.S05 = {"0.05", "0.05×", 5},
	.S10 = {"0.1", "0.1×", 10},
	.S25 = {"0.25", "0.25×", 25},
	.S50 = {"0.5", "0.5×", 50},
}

CONFIGURABLE_SECTIONS :: [8]Navigation {
	.Search,
	.Subscriptions,
	.Channels,
	.Watch_Later,
	.History,
	.Home,
	.Playlists,
	.Liked,
}

Section_Config :: struct {
	id:      Navigation,
	visible: bool,
}

App_Config :: struct {
	default_section: Navigation,
	default_quality: Quality_Preference,
	default_speed:   f64,
	speed_step:      Speed_Step,
	min_speed:       f64,
	max_speed:       f64,
	sections:        [len(CONFIGURABLE_SECTIONS)]Section_Config,
}

DEFAULT_MIN_SPEED :: 0.5
DEFAULT_MAX_SPEED :: 2.0 when IS_WEBOS else 3.0

DEFAULT_CONFIG :: App_Config {
	default_section = .Subscriptions,
	default_quality = .Best,
	default_speed   = 1,
	speed_step      = .S25,
	min_speed       = DEFAULT_MIN_SPEED,
	max_speed       = DEFAULT_MAX_SPEED,
	sections        = {
		{.Search, true},
		{.Subscriptions, true},
		{.Channels, true},
		{.Watch_Later, true},
		{.History, true},
		{.Home, true},
		{.Playlists, true},
		{.Liked, true},
	},
}

app_config: App_Config = DEFAULT_CONFIG
config_directory: string

reset_config :: proc() {
	app_config = DEFAULT_CONFIG
}

quality_from_key :: proc(key: string) -> (Quality_Preference, bool) {
	for pref, q in QUALITY_PREFS {
		if pref.key == key {return q, true}
	}
	return .Best, false
}

speed_step_from_key :: proc(key: string) -> (Speed_Step, bool) {
	for pref, step in SPEED_STEPS {
		if pref.key == key {return step, true}
	}
	return .S25, false
}

@(private = "file")
clamp_speed_pct :: proc(v: f64, lo, hi, fallback: int) -> int {
	if math.is_nan(v) || math.is_inf(v) || v <= 0 {return fallback}
	return clamp(int(math.round(v * 100)), lo, hi)
}

config_min_speed_pct :: proc() -> int {
	return clamp_speed_pct(app_config.min_speed, SPEED_MIN_PCT, 100, int(DEFAULT_MIN_SPEED * 100))
}

config_max_speed_pct :: proc() -> int {
	return clamp_speed_pct(app_config.max_speed, 100, SPEED_MAX_PCT, int(DEFAULT_MAX_SPEED * 100))
}

config_default_speed :: proc() -> f64 {
	pct := clamp_speed_pct(
		app_config.default_speed,
		config_min_speed_pct(),
		config_max_speed_pct(),
		100,
	)
	return f64(pct) / 100
}

// Return the aligned speed grid (in hundredths) for step within configured min/max bounds.
speed_bounds :: proc(
	step: Speed_Step = app_config.speed_step,
) -> (
	first_pct, step_pct, count: int,
) {
	step_pct = SPEED_STEPS[step].pct
	min_pct := config_min_speed_pct()
	max_pct := config_max_speed_pct()
	first_pct = ((min_pct + step_pct - 1) / step_pct) * step_pct
	last_pct := (max_pct / step_pct) * step_pct
	if last_pct < first_pct {last_pct = first_pct}
	count = (last_pct - first_pct) / step_pct + 1
	return
}

speed_option_value :: proc(index: int, step: Speed_Step = app_config.speed_step) -> f64 {
	first, step_pct, count := speed_bounds(step)
	return f64(first + clamp(index, 0, count - 1) * step_pct) / 100
}

speed_option_index :: proc(value: f64, step: Speed_Step = app_config.speed_step) -> int {
	first, step_pct, count := speed_bounds(step)
	pct := int(math.round(value * 100))
	return clamp((pct - first + step_pct / 2) / step_pct, 0, count - 1)
}

format_speed :: proc(value: f64, allocator := context.temp_allocator) -> string {
	pct := int(math.round(value * 100))
	if pct % 100 == 0 {return fmt.aprintf("%d×", pct / 100, allocator = allocator)}
	if pct % 10 == 0 {
		return fmt.aprintf("%d.%d×", pct / 100, (pct % 100) / 10, allocator = allocator)
	}
	return fmt.aprintf("%d.%02d×", pct / 100, pct % 100, allocator = allocator)
}

config_path :: proc() -> string {
	directory := config_directory
	if directory == "" {directory = auth.directory}
	if directory == "" {directory = app_directory}
	return fmt.aprintf("%s/config.json", directory)
}

CONFIG_SCHEMA_URL :: "https://raw.githubusercontent.com/hyperpuncher/leantube/main/config.schema.json"

@(private = "file")
Config_Section_JSON :: struct {
	id:      string `json:"id"`,
	visible: bool `json:"visible"`,
}

@(private = "file")
Config_JSON :: struct {
	schema:          string `json:"$schema,omitempty"`,
	default_section: string `json:"default_section"`,
	default_quality: string `json:"default_quality"`,
	default_speed:   f64 `json:"default_speed,omitempty"`,
	speed_step:      string `json:"speed_step,omitempty"`,
	min_speed:       f64 `json:"min_speed,omitempty"`,
	max_speed:       f64 `json:"max_speed,omitempty"`,
	sections:        []Config_Section_JSON `json:"sections"`,
}

save_config :: proc() -> bool {
	path := config_path()
	defer delete(path)
	sections: [len(CONFIGURABLE_SECTIONS)]Config_Section_JSON
	for section, i in app_config.sections {
		sections[i] = {
			id      = section_key(section.id),
			visible = section.visible,
		}
	}
	payload := Config_JSON {
		schema          = CONFIG_SCHEMA_URL,
		default_section = section_key(app_config.default_section),
		default_quality = QUALITY_PREFS[app_config.default_quality].key,
		default_speed   = config_default_speed(),
		speed_step      = SPEED_STEPS[app_config.speed_step].key,
		min_speed       = f64(config_min_speed_pct()) / 100,
		max_speed       = f64(config_max_speed_pct()) / 100,
		sections        = sections[:],
	}
	data, error := json.marshal(payload, {pretty = true, use_spaces = false})
	if error != nil {return false}
	defer delete(data)
	return write_atomic_file(path, data)
}

write_atomic_file :: proc(
	path: string,
	data: []u8,
	perm: os.Permissions = os.Permissions_Default_File,
) -> bool {
	if dir := filepath.dir(path); dir != "" && dir != "." {
		_ = os.make_directory_all(dir)
	}
	temporary := strings.concatenate({path, ".new"})
	defer delete(temporary)
	_ = os.remove(temporary)
	defer os.remove(temporary)
	if os.write_entire_file(temporary, data, perm) != nil {return false}
	return os.rename(temporary, path) == nil
}

load_config :: proc() -> bool {
	reset_config()
	path := config_path()
	defer delete(path)
	data, read_error := os.read_entire_file(path, context.allocator)
	if read_error != nil {return false}
	defer delete(data)
	stored: Config_JSON
	defer {
		delete(stored.schema)
		delete(stored.default_section)
		delete(stored.default_quality)
		delete(stored.speed_step)
		for section in stored.sections {delete(section.id)}
		delete(stored.sections)
	}
	if !unmarshal_json(data, &stored) {return false}
	if sec, ok := section_from_key(stored.default_section); ok {
		app_config.default_section = sec
	}
	if q, ok := quality_from_key(stored.default_quality); ok {
		app_config.default_quality = q
	}
	if step, ok := speed_step_from_key(stored.speed_step); ok {
		app_config.speed_step = step
	}
	app_config.min_speed =
		f64(clamp_speed_pct(stored.min_speed, SPEED_MIN_PCT, 100, int(DEFAULT_MIN_SPEED * 100))) /
		100
	app_config.max_speed =
		f64(clamp_speed_pct(stored.max_speed, 100, SPEED_MAX_PCT, int(DEFAULT_MAX_SPEED * 100))) /
		100
	app_config.default_speed =
		f64(
			clamp_speed_pct(
				stored.default_speed,
				config_min_speed_pct(),
				config_max_speed_pct(),
				100,
			),
		) /
		100
	if len(stored.sections) > 0 {
		seen: [Navigation]bool
		count := 0
		for entry in stored.sections {
			id, ok := section_from_key(entry.id)
			if !ok || seen[id] {continue}
			seen[id] = true
			app_config.sections[count] = {
				id      = id,
				visible = entry.visible,
			}
			count += 1
		}
		// Append any newly added sections not yet listed in an older config file.
		for id in CONFIGURABLE_SECTIONS {
			if seen[id] {continue}
			app_config.sections[count] = {
				id      = id,
				visible = true,
			}
			count += 1
		}
		if config_visible_section_count() == 0 {
			app_config.sections[0].visible = true
		}
	}
	config_enforce_mobile_limit()
	return true
}

MOBILE_MAX_SECTIONS :: 5

is_feed_section :: proc(item: Navigation) -> bool {
	return item != .Account && item != .Search && item != .Settings
}

config_visible_section_count :: proc() -> int {
	count := 0
	for section in app_config.sections {
		if section.visible {count += 1}
	}
	return count
}

config_visible_feed_section_count :: proc() -> int {
	count := 0
	for section in app_config.sections {
		if section.visible && is_feed_section(section.id) {count += 1}
	}
	return count
}

config_can_show_section :: proc(index: int) -> bool {
	if index < 0 || index >= len(app_config.sections) {return false}
	section := app_config.sections[index]
	if !view.mobile || section.visible || !is_feed_section(section.id) {return true}
	return config_visible_feed_section_count() < MOBILE_MAX_SECTIONS
}

// On compact phones, keep at most MOBILE_MAX_SECTIONS feed sections visible so Settings
// matches the portrait bottom bar and landscape rail 1-to-1.
config_enforce_mobile_limit :: proc() {
	if !view.mobile {return}
	seen := 0
	for &section in app_config.sections {
		if !section.visible || !is_feed_section(section.id) {continue}
		if seen >= MOBILE_MAX_SECTIONS {
			section.visible = false
		} else {
			seen += 1
		}
	}
	if !config_section_visible(app_config.default_section) {
		app_config.default_section = config_effective_default_section()
	}
}

config_section_visible :: proc(item: Navigation) -> bool {
	if item == .Account || item == .Settings {return true}
	for section in app_config.sections {
		if section.id == item {return section.visible}
	}
	return false
}

config_visible_rail :: proc(out: ^[len(Navigation)]Navigation) -> []Navigation {
	count := 0
	out[count] = .Account
	count += 1
	for section in app_config.sections {
		if !section.visible {continue}
		out[count] = section.id
		count += 1
	}
	out[count] = .Settings
	count += 1
	return out[:count]
}

config_move_section :: proc(index, delta: int) -> bool {
	target := index + delta
	if index < 0 || index >= len(app_config.sections) {return false}
	if target < 0 || target >= len(app_config.sections) {return false}
	app_config.sections[index], app_config.sections[target] =
		app_config.sections[target], app_config.sections[index]
	return true
}

config_toggle_section :: proc(index: int) -> bool {
	if index < 0 || index >= len(app_config.sections) {return false}
	if app_config.sections[index].visible && config_visible_section_count() <= 1 {
		return false
	}
	if !app_config.sections[index].visible && !config_can_show_section(index) {
		return false
	}
	app_config.sections[index].visible = !app_config.sections[index].visible
	if !config_section_visible(app_config.default_section) {
		app_config.default_section = config_effective_default_section()
	}
	return true
}

config_effective_default_section :: proc() -> Navigation {
	if config_section_visible(app_config.default_section) {
		return app_config.default_section
	}
	for section in app_config.sections {
		if section.visible {return section.id}
	}
	return .Home
}

config_default_max_height :: proc() -> int {
	return QUALITY_PREFS[app_config.default_quality].max_height
}
