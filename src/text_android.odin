#+build linux:android
package main

// Android ships Noto and Roboto system fonts under /system/fonts.
// Keep emoji priority and fall back to CJK and Latin scripts.
FALLBACK_FONT_PATHS :: [?]cstring {
	"/system/fonts/NotoColorEmoji.ttf",
	"/system/fonts/NotoSansCJK-Regular.ttc",
	"/system/fonts/Roboto-Regular.ttf",
	"fonts/NotoSansMath.ttf",
}
