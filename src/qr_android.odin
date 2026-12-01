#+build linux:android
package main

// The Android build links libqrcodegen.a with the Odin shared library.
@(export)
foreign import qr "system:qrcodegen"
