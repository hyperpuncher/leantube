package main

import "./http"
import "base:runtime"
import "core:fmt"
import "core:log"
import "core:os"
import "core:strings"
import "core:sync"
import "core:time"
import sdl "vendor:sdl3"

LOG_MAX_BYTES :: i64(512 * 1024) // 512 KiB per file; 2 files = 1 MiB max in tmpfs RAM.
LOG_EXPORT_URL :: "https://leantube.app/log"
LOG_EXPORT_MAX_BYTES :: 96 * 1024

app_logger: log.Logger

Rotating_Log :: struct {
	mutex:         sync.Mutex,
	path:          string,
	backup_path:   string,
	file:          ^os.File,
	written:       i64,
	max_bytes:     i64,
	mirror_stderr: bool,
}

@(private = "package")
app_log_sink: Rotating_Log

@(private = "file")
parse_log_level :: proc() -> log.Level {
	raw := os.get_env("LEANTUBE_LOG", context.temp_allocator)
	switch strings.to_lower(strings.trim_space(raw), context.temp_allocator) {
	case "debug":
		return .Debug
	case "warn", "warning":
		return .Warning
	case "error":
		return .Error
	}
	return .Info
}

@(private = "file")
log_level_tag :: proc(level: log.Level) -> string {
	switch {
	case level >= .Fatal:
		return "FATAL"
	case level >= .Error:
		return "ERROR"
	case level >= .Warning:
		return "WARN "
	case level >= .Info:
		return "INFO "
	case:
		return "DEBUG"
	}
}

@(private = "file")
rotating_log_open_file :: proc(s: ^Rotating_Log) {
	if s.path == "" {return}
	f, err := os.open(s.path, {.Create, .Write, .Append}, os.Permissions{.Read_User, .Write_User})
	if err != nil {return}
	s.file = f
	if sz, sz_err := os.file_size(f); sz_err == nil {
		s.written = sz
	} else {
		s.written = 0
	}
}

@(private = "file")
rotating_log_rotate_locked :: proc(s: ^Rotating_Log) {
	if s.file != nil {
		_ = os.close(s.file)
		s.file = nil
	}
	if s.path != "" && s.backup_path != "" {
		_ = os.rename(s.path, s.backup_path)
	}
	s.written = 0
	if s.path != "" {
		f, err := os.open(
			s.path,
			{.Create, .Write, .Trunc},
			os.Permissions{.Read_User, .Write_User},
		)
		if err == nil {s.file = f}
	}
}

@(private = "file")
rotating_log_write :: proc(
	data: rawptr,
	level: log.Level,
	text: string,
	options: log.Options,
	location := #caller_location,
) {
	_ = options
	_ = location
	s := cast(^Rotating_Log)data
	if s == nil {return}

	now := time.now()
	y, m, d := time.date(now)
	h, min, sec := time.clock_from_time(now)
	trimmed := strings.trim_right(text, "\r\n")

	line_buf: [1024]u8
	line := fmt.bprintf(
		line_buf[:],
		"%04d-%02d-%02d %02d:%02d:%02d [%s] %s\n",
		y,
		int(m),
		d,
		h,
		min,
		sec,
		log_level_tag(level),
		trimmed,
	)

	sync.guard(&s.mutex)
	bytes := transmute([]u8)line
	if s.mirror_stderr {
		_, _ = os.write(os.stderr, bytes)
	}
	if s.file == nil || len(bytes) == 0 {return}
	if s.max_bytes > 0 && s.written + i64(len(bytes)) > s.max_bytes {
		rotating_log_rotate_locked(s)
	}
	if s.file != nil {
		if n, err := os.write(s.file, bytes); err == nil {
			s.written += i64(n)
		}
	}
}

rotating_log_init :: proc(
	s: ^Rotating_Log,
	path: string,
	max_bytes: i64,
	mirror_stderr: bool,
	lowest: log.Level,
) -> log.Logger {
	s^ = {
		max_bytes     = max_bytes,
		mirror_stderr = mirror_stderr,
	}
	if path != "" {
		s.path = strings.clone(path)
		s.backup_path = strings.concatenate({path, ".1"})
		rotating_log_open_file(s)
	}
	return log.Logger{procedure = rotating_log_write, data = s, lowest_level = lowest}
}

rotating_log_close :: proc(s: ^Rotating_Log) {
	sync.guard(&s.mutex)
	if s.file != nil {
		_ = os.close(s.file)
		s.file = nil
	}
	delete(s.path)
	delete(s.backup_path)
	s.path = ""
	s.backup_path = ""
}

@(private = "file")
sdl_log_callback :: proc "c" (
	userdata: rawptr,
	category: sdl.LogCategory,
	priority: sdl.LogPriority,
	message: cstring,
) {
	_ = userdata
	_ = category
	if message == nil {return}
	context = runtime.default_context()
	context.logger = app_logger
	txt := strings.trim_right(string(message), "\r\n")
	if txt == "" {return}
	#partial switch priority {
	case .CRITICAL, .ERROR:
		log.errorf("sdl: %s", txt)
	case .WARN:
		log.warnf("sdl: %s", txt)
	case .INFO:
		log.infof("sdl: %s", txt)
	case:
		log.debugf("sdl: %s", txt)
	}
}

@(private = "file")
default_runtime_log_path :: proc(allocator := context.temp_allocator) -> string {
	if dir := os.get_env("XDG_RUNTIME_DIR", allocator); dir != "" && os.exists(dir) {
		return strings.concatenate({strings.trim_right(dir, "/"), "/leantube.log"}, allocator)
	}
	return "/tmp/leantube.log"
}

init_logging :: proc() -> log.Logger {
	level := parse_log_level()
	when ODIN_PLATFORM_SUBTARGET == .Android {
		// Odin's core:log writes natively to Android logcat via __android_log_write.
		app_logger = log.create_console_logger(
			lowest = level,
			opt = {.Short_File_Path, .Line},
			ident = "LeanTube",
		)
	} else when ODIN_PLATFORM_SUBTARGET == .Default && ODIN_ARCH == .arm32 {
		// webOS redirects fd 1/2 to /tmp/leantube.log in setup_logging(); write timestamped lines there.
		app_logger = rotating_log_init(&app_log_sink, "", 0, true, level)
	} else {
		path := ""
		when !UI_TEST && !UI_SHOWCASE {
			path = default_runtime_log_path()
		}
		app_logger = rotating_log_init(
			&app_log_sink,
			path,
			LOG_MAX_BYTES,
			os.is_tty(os.stderr),
			level,
		)
	}
	sdl.SetLogOutputFunction(sdl_log_callback, nil)
	return app_logger
}

close_logging :: proc() {
	sdl.SetLogOutputFunction(sdl.GetDefaultLogOutputFunction(), nil)
	when ODIN_PLATFORM_SUBTARGET == .Android {
		log.destroy_console_logger(app_logger)
	} else {
		rotating_log_close(&app_log_sink)
	}
	app_logger = log.nil_logger()
}

collect_export_logs :: proc(allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	fmt.sbprintf(
		&b,
		"leantube %s (%v/%v %v)\n",
		APP_VERSION,
		ODIN_OS,
		ODIN_ARCH,
		ODIN_PLATFORM_SUBTARGET,
	)

	raw: []u8
	when ODIN_PLATFORM_SUBTARGET == .Android {
		pid_arg := fmt.tprintf("--pid=%d", os.get_pid())
		state, stdout, _, exec_err := os.process_exec(
			{command = {"logcat", "-d", "-v", "threadtime", "-t", "400", pid_arg}},
			context.temp_allocator,
		)
		if exec_err == nil && state.exit_code == 0 {raw = stdout}
	} else when ODIN_PLATFORM_SUBTARGET == .Default && ODIN_ARCH == .arm32 {
		if data, err := os.read_entire_file(APP_TEMP_PREFIX + ".log", context.temp_allocator);
		   err == nil {
			raw = data
		}
	} else {
		path, backup_path: string
		{
			sync.guard(&app_log_sink.mutex)
			path = strings.clone(app_log_sink.path, context.temp_allocator)
			backup_path = strings.clone(app_log_sink.backup_path, context.temp_allocator)
		}
		if path != "" {
			if data, err := os.read_entire_file(path, context.temp_allocator); err == nil {
				raw = data
			}
		}
		if len(raw) < LOG_EXPORT_MAX_BYTES && backup_path != "" {
			if prev, err := os.read_entire_file(backup_path, context.temp_allocator);
			   err == nil && len(prev) > 0 {
				need := LOG_EXPORT_MAX_BYTES - len(raw)
				if len(prev) > need {prev = prev[len(prev) - need:]}
				joined := make([]u8, len(prev) + len(raw), context.temp_allocator)
				copy(joined, prev)
				copy(joined[len(prev):], raw)
				raw = joined
			}
		}
	}

	if len(raw) == 0 {
		strings.write_string(&b, "(no log output captured)\n")
		return strings.to_string(b)
	}
	text := string(raw)
	if len(text) > LOG_EXPORT_MAX_BYTES {
		text = text[len(text) - LOG_EXPORT_MAX_BYTES:]
		if nl := strings.index_byte(text, '\n'); nl >= 0 && nl + 1 < len(text) {
			text = text[nl + 1:]
		}
	}
	strings.write_string(&b, text)
	return strings.to_string(b)
}

upload_logs :: proc(client: ^http.Client) -> (string, bool) {
	body := collect_export_logs(context.temp_allocator)
	resp, err := http.request(
		client,
		LOG_EXPORT_URL,
		post_body = body,
		headers = {"Content-Type: text/plain; charset=utf-8"},
		timeout_ms = 10000,
	)
	defer delete(resp.body)
	if err != nil || resp.status != 201 {
		log.warnf("log export failed err=%v status=%d", err, resp.status)
		return "", false
	}
	link := strings.trim_space(string(resp.body[:]))
	if !strings.has_prefix(link, "https://") {return "", false}
	return strings.clone(link), true
}
