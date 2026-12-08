#+build linux:default arm32
package main

// Keep emoji priority; use the installed text fonts only for missing glyphs.
// LG Display Regular covers broad scripts. LGIndia supplies U+2024 instead.
FALLBACK_FONT_GROUPS :: [?][]cstring {
	{"fonts/NotoEmoji.ttf"},
	{"/usr/share/fonts/LG_Display-Regular.ttf"},
	{"/usr/share/fonts/LG_Display_IN.ttf"},
	{"fonts/NotoSansMath.ttf"},
}
