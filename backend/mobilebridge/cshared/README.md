# libtdrive_bridge.so (Android only)

C exports for the Flutter app (loaded from Dart/Kotlin; see flutter_app).

- `char* TDriveBridgeStart(char* dataDir, char* cacheDir)` returns `{"port":N,"token":"..."}` or `{"error":"..."}`
- `void TDriveBridgeStop(void)`
- `void TDriveBridgeFree(char*)`

Build tag `android && cgo`; it cannot compile on the VPS (no NDK). CI builds it:
`CGO_ENABLED=1 GOOS=android GOARCH=arm64 CC=<ndk aarch64-linux-android21-clang> go build -buildmode=c-shared -o libtdrive_bridge.so ./backend/mobilebridge/cshared`
