//go:build !linux

package main

import "log"

// Bluetooth needs BlueZ, so desktop builds are USB/TCP only (for development).
func serveBLE(h *hub) { log.Print("bluetooth: not available in this build") }
