#+build linux:default amd64, linux:default arm64
package main

when ODIN_ARCH == .arm64 {
	@(export)
	foreign import qr "../build/arm64-qr/qrcodegen.a"
} else {
	@(export)
	foreign import qr "../build/host-qr/qrcodegen.a"
}
