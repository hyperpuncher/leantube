#+build linux:default amd64, linux:default arm64
package main

// One fallback font is opened per group, in priority order.
FALLBACK_FONT_GROUPS :: [?][]cstring {
	{"fonts/NotoEmoji.ttf"},
	{
		#config(TEXT_FALLBACK_FONT_PATH, "/usr/share/fonts/noto/NotoSans-Regular.ttf"),
		"/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf",
		"/usr/share/fonts/google-noto/NotoSans-Regular.ttf",
	},
	{
		"/usr/share/fonts/noto/NotoSansSymbols-Regular.ttf",
		"/usr/share/fonts/truetype/noto/NotoSansSymbols-Regular.ttf",
		"/usr/share/fonts/google-noto/NotoSansSymbols-Regular.ttf",
	},
	{
		"/usr/share/fonts/noto/NotoSansSymbols2-Regular.ttf",
		"/usr/share/fonts/truetype/noto/NotoSansSymbols2-Regular.ttf",
		"/usr/share/fonts/google-noto/NotoSansSymbols2-Regular.ttf",
	},
	{
		"/usr/share/fonts/noto/NotoSansMath-Regular.ttf",
		"/usr/share/fonts/truetype/noto/NotoSansMath-Regular.ttf",
		"/usr/share/fonts/google-noto/NotoSansMath-Regular.ttf",
		"fonts/NotoSansMath.ttf",
	},
	{
		"/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc",
		"/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
	},
}
