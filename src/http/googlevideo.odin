#+build !linux:android
package http

import "core:fmt"
import "core:strings"
import "core:sync"
import "core:time"

@(private = "file")
GOOGLEVIDEO_SUFFIX :: ".googlevideo.com"
@(private = "file")
A1_SUFFIX :: ".a1.googlevideo.com"
@(private = "file")
REDIRECTOR_HOST :: "redirector.googlevideo.com"
@(private = "file")
CDN_AVOID_TTL :: 15 * time.Minute

@(private = "file")
CDN_Bad_Entry :: struct {
	name:  [64]u8,
	len:   u8,
	until: time.Tick,
}

@(private = "file")
cdn_mu: sync.Mutex
@(private = "file")
cdn_bad: [32]CDN_Bad_Entry

@(private = "file")
is_host_label :: proc(s: string) -> bool {
	if len(s) == 0 {return false}
	for i in 0 ..< len(s) {
		ch := s[i]
		ok :=
			(ch >= 'a' && ch <= 'z') ||
			(ch >= 'A' && ch <= 'Z') ||
			(ch >= '0' && ch <= '9') ||
			ch == '-'
		if !ok {return false}
	}
	return true
}

@(private = "file")
url_host_bounds :: proc(url: string) -> (start, end: int, ok: bool) {
	scheme := strings.index(url, "://")
	if scheme < 0 {return 0, 0, false}
	start = scheme + 3
	end = len(url)
	scan: for i in start ..< len(url) {
		switch url[i] {
		case '/', '?', '#':
			end = i
			break scan
		case '@':
			return 0, 0, false
		}
	}
	if colon := strings.index_byte(url[start:end], ':'); colon >= 0 {end = start + colon}
	if end <= start {return 0, 0, false}
	return start, end, true
}

@(private = "file")
url_path :: proc(url: string) -> string {
	scheme := strings.index(url, "://")
	if scheme < 0 {return ""}
	rest := url[scheme + 3:]
	slash := strings.index_byte(rest, '/')
	if slash < 0 {return ""}
	path := rest[slash:]
	for i in 0 ..< len(path) {
		if path[i] == '?' || path[i] == '#' {return path[:i]}
	}
	return path
}

@(private = "file")
url_query_param :: proc(url, key: string) -> (string, bool) {
	q := strings.index_byte(url, '?')
	if q < 0 {return "", false}
	rest := url[q + 1:]
	if hash := strings.index_byte(rest, '#'); hash >= 0 {rest = rest[:hash]}
	for len(rest) > 0 {
		amp := strings.index_byte(rest, '&')
		part := amp >= 0 ? rest[:amp] : rest
		rest = amp >= 0 ? rest[amp + 1:] : ""
		eq := strings.index_byte(part, '=')
		if eq == len(key) && part[:eq] == key {
			return part[eq + 1:], true
		}
	}
	return "", false
}

@(private = "file")
replace_url_host :: proc(
	url, new_host, extra_query: string,
	allocator := context.allocator,
) -> (
	string,
	bool,
) {
	start, end, ok := url_host_bounds(url)
	if !ok {return "", false}
	hash := strings.index_byte(url, '#')
	base := hash >= 0 ? url[:hash] : url
	frag := hash >= 0 ? url[hash:] : ""
	sep :=
		strings.index_byte(base, '?') < 0 ? "?" : (strings.has_suffix(base, "?") || strings.has_suffix(base, "&") ? "" : "&")
	return fmt.aprintf(
			"%s%s%s%s%s%s",
			base[:start],
			new_host,
			base[end:],
			sep,
			extra_query,
			frag,
			allocator = allocator,
		),
		true
}

// Extract the media network label from a googlevideo host, e.g. "sn-4gxb5u-qo3l".
googlevideo_network :: proc(url: string) -> (string, bool) {
	start, end, ok := url_host_bounds(url)
	if !ok {return "", false}
	host := url[start:end]
	if !strings.has_suffix(host, GOOGLEVIDEO_SUFFIX) {return "", false}
	sep := strings.index(host, "---")
	net_end := len(host) - len(GOOGLEVIDEO_SUFFIX)
	if sep < 0 || sep + 3 >= net_end {return "", false}
	return host[sep + 3:net_end], true
}

@(private = "file")
mn_comma_index :: proc(s: string) -> (idx, width: int) {
	if i := strings.index(s, "%2C"); i >= 0 {return i, 3}
	if i := strings.index(s, "%2c"); i >= 0 {return i, 3}
	if i := strings.index_byte(s, ','); i >= 0 {return i, 1}
	return -1, 0
}

// Build the YouTube app's fallback host URL: r{fvip}---{mn[1]}.googlevideo.com&fallback_count=1.
googlevideo_fallback_url :: proc(url: string, allocator := context.allocator) -> (string, bool) {
	start, end, ok := url_host_bounds(url)
	if !ok {return "", false}
	host := url[start:end]
	if !strings.has_suffix(host, GOOGLEVIDEO_SUFFIX) {return "", false}
	fvip, has_fvip := url_query_param(url, "fvip")
	mn, has_mn := url_query_param(url, "mn")
	if !has_fvip || !has_mn || !is_host_label(fvip) {return "", false}

	sep, sep_len := mn_comma_index(mn)
	if sep < 0 {return "", false}
	second := mn[sep + sep_len:]
	if next, _ := mn_comma_index(second); next >= 0 {second = second[:next]}
	if !is_host_label(second) {return "", false}

	fallback_host := fmt.tprintf("r%s---%s%s", fvip, second, GOOGLEVIDEO_SUFFIX)
	if strings.equal_fold(fallback_host, host) {return "", false}
	return replace_url_host(url, fallback_host, "fallback_count=1", allocator)
}

// Build the YouTube app's last-resort redirector URL: redirector.googlevideo.com&cmo=pf%3D1.
googlevideo_redirector_url :: proc(url: string, allocator := context.allocator) -> (string, bool) {
	start, end, ok := url_host_bounds(url)
	if !ok {return "", false}
	host := url[start:end]
	if _, has_net := googlevideo_network(url); !has_net {return "", false}
	if url_path(url) != "/videoplayback" {return "", false}
	extra :=
		strings.has_suffix(host, A1_SUFFIX) ? "cmo=pf%3D1&cmo=td%3Da1.googlevideo.com" : "cmo=pf%3D1"
	return replace_url_host(url, REDIRECTOR_HOST, extra, allocator)
}

cdn_mark_bad :: proc(url: string) {
	net, ok := googlevideo_network(url)
	if !ok || len(net) == 0 || len(net) > len(cdn_bad[0].name) {return}
	now := time.tick_now()
	until := time.tick_add(now, CDN_AVOID_TTL)
	sync.mutex_lock(&cdn_mu)
	defer sync.mutex_unlock(&cdn_mu)
	slot := -1
	oldest_slot := 0
	for &e, i in cdn_bad {
		if e.len > 0 && strings.equal_fold(string(e.name[:e.len]), net) {
			e.until = until
			return
		}
		if slot < 0 && (e.len == 0 || now._nsec >= e.until._nsec) {slot = i}
		if e.until._nsec < cdn_bad[oldest_slot].until._nsec {oldest_slot = i}
	}
	if slot < 0 {slot = oldest_slot}
	e := &cdn_bad[slot]
	for i in 0 ..< len(net) {
		ch := net[i]
		e.name[i] = ch >= 'A' && ch <= 'Z' ? ch + ('a' - 'A') : ch
	}
	e.len = u8(len(net))
	e.until = until
}

cdn_is_bad :: proc(url: string) -> bool {
	net, ok := googlevideo_network(url)
	if !ok || len(net) == 0 {return false}
	now := time.tick_now()
	sync.mutex_lock(&cdn_mu)
	defer sync.mutex_unlock(&cdn_mu)
	for &e in cdn_bad {
		if e.len > 0 && strings.equal_fold(string(e.name[:e.len]), net) {
			if now._nsec < e.until._nsec {return true}
			e.len = 0
			return false
		}
	}
	return false
}

cdn_clear_bad :: proc() {
	sync.mutex_lock(&cdn_mu)
	defer sync.mutex_unlock(&cdn_mu)
	cdn_bad = {}
}
