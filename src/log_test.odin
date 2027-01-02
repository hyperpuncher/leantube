#+test
package main

import "core:log"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"

@(test)
rotating_log_writes_and_rotates :: proc(t: ^testing.T) {
	dir, err := os.make_directory_temp("", "leantube-log-*", context.temp_allocator)
	if !testing.expect(t, err == nil) {return}
	defer _ = os.remove_all(dir)

	path, _ := filepath.join({dir, "leantube.log"}, context.temp_allocator)
	backup := strings.concatenate({path, ".1"}, context.temp_allocator)

	sink: Rotating_Log
	logger := rotating_log_init(&sink, path, 160, false, .Info)
	defer rotating_log_close(&sink)

	context.logger = logger
	log.info("info line")
	log.warn("stall detected")
	if data, read_err := os.read_entire_file(path, context.temp_allocator);
	   testing.expect(t, read_err == nil) {
		txt := string(data)
		testing.expect(t, strings.contains(txt, "[INFO ] info line"))
		testing.expect(t, strings.contains(txt, "[WARN ] stall detected"))
	}

	// Exceeding max_bytes rotates current file to .1 and bounds active file size.
	for _ in 0 ..< 8 {
		log.error("0123456789abcdef0123456789abcdef")
	}
	testing.expect(t, os.exists(backup))
	if info, stat_err := os.stat(path, context.temp_allocator);
	   testing.expect(t, stat_err == nil) {
		testing.expect(t, info.size > 0 && info.size <= 160)
	}

	// Exported logs must include the .1 backup tail when the active file just rotated.
	log.info("after rotation")
	prev_data, prev_err := os.read_entire_file(backup, context.temp_allocator)
	testing.expect(t, prev_err == nil && len(prev_data) > 0)
	old_sink := app_log_sink
	app_log_sink = sink
	defer {app_log_sink = old_sink}
	exported := collect_export_logs(context.temp_allocator)
	testing.expect(t, strings.contains(exported, string(prev_data)))
	testing.expect(t, strings.contains(exported, "after rotation"))
}
