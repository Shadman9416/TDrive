//go:build android && cgo

// Package main builds libtdrive_bridge.so for the Flutter Android app.
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"encoding/json"
	"unsafe"

	"TDrive/backend/mobilebridge"
)

func reply(v any) *C.char {
	b, _ := json.Marshal(v)
	return C.CString(string(b))
}

// TDriveBridgeStart starts the engine and loopback server once per process.
// It returns {"port":N,"token":"..."} or {"error":"..."}; free with
// TDriveBridgeFree.
//
//export TDriveBridgeStart
func TDriveBridgeStart(dataDir, cacheDir *C.char) *C.char {
	_, info, err := mobilebridge.StartEngine(C.GoString(dataDir), C.GoString(cacheDir), nil)
	if err != nil {
		return reply(map[string]string{"error": err.Error()})
	}
	return reply(info)
}

// TDriveBridgeStop stops the server and closes the engine. Safe to repeat.
//
//export TDriveBridgeStop
func TDriveBridgeStop() { mobilebridge.StopEngine() }

// TDriveBridgeFree releases a string returned by TDriveBridgeStart.
//
//export TDriveBridgeFree
func TDriveBridgeFree(p *C.char) { C.free(unsafe.Pointer(p)) }

func main() {}
