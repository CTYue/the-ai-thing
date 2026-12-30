package main

import (
	"log"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
)

const maxIcons = 60 // about 300 KB

var iconKey = regexp.MustCompile(`^[0-9A-Za-z_-]{1,64}$`)

// loadIcons keeps app pictures across restarts, so a slow Bluetooth link need not send them again.
func (h *hub) loadIcons(dir string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.iconDir = dir
	if err := os.MkdirAll(dir, 0o755); err != nil {
		log.Printf("icons: %v", err)
		return
	}
	files, _ := filepath.Glob(filepath.Join(dir, "*.jpg"))
	for _, f := range files {
		key := strings.TrimSuffix(filepath.Base(f), ".jpg")
		b, err := os.ReadFile(f)
		// A power cut can leave half a picture. A whole JPEG ends in FF D9.
		if err != nil || !iconKey.MatchString(key) || len(b) < 4 || b[len(b)-2] != 0xff || b[len(b)-1] != 0xd9 || len(h.icons) >= maxIcons {
			_ = os.Remove(f)
			continue
		}
		h.icons[key] = b
	}
}

func (h *hub) keepIconLocked(key string, b []byte) {
	if !iconKey.MatchString(key) {
		return
	}
	if len(h.icons) >= maxIcons { // start over; the Mac sends what it still needs
		for k := range h.icons {
			h.dropIconLocked(k)
		}
	}
	h.icons[key] = b
	if h.iconDir == "" {
		return
	}
	f := filepath.Join(h.iconDir, key+".jpg")
	if err := os.WriteFile(f+".new", b, 0o644); err != nil {
		log.Printf("icons: %v", err)
	} else if err := os.Rename(f+".new", f); err != nil {
		log.Printf("icons: %v", err)
	}
}

func (h *hub) dropIconLocked(key string) {
	delete(h.icons, key)
	if h.iconDir != "" {
		_ = os.Remove(filepath.Join(h.iconDir, key+".jpg"))
	}
}

func (h *hub) iconKeysLocked() []string {
	keys := make([]string, 0, len(h.icons))
	for k := range h.icons {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return keys
}
