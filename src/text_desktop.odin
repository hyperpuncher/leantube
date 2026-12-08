#+build linux:default amd64, linux:default arm64
package main

FALLBACK_FONT_PATHS :: [?]cstring {
	"fonts/NotoEmoji.ttf",
	#config(TEXT_FALLBACK_FONT_PATH, "/usr/share/fonts/noto/NotoSans-Regular.ttf"),
	"/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf",
	"/usr/share/fonts/google-noto/NotoSans-Regular.ttf",
	"/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc",
	"/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
	"fonts/NotoSansMath.ttf",
}
