package main

import (
	"fmt"
	"log"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
)

func runningSlot(cmdline string) (string, bool) {
	slot, n := "", 0
	for _, f := range strings.Fields(cmdline) {
		if v, ok := strings.CutPrefix(f, "superbird.slot="); ok {
			slot = v
			n++
		}
	}
	return slot, n == 1 && (slot == "a" || slot == "b")
}

var bootOnce sync.Once

// markBootGood does what Nocturne's own page normally does. Without it the
// bootloader counts every boot as failed and rolls back after three.
// It runs only once our page is really on screen.
func markBootGood() {
	bootOnce.Do(func() {
		b, err := os.ReadFile("/proc/cmdline")
		if err != nil {
			return // not on the device
		}
		slot, ok := runningSlot(string(b))
		if !ok {
			log.Print("boot: cannot tell which slot is running")
			return
		}
		if out, err := exec.Command("fw_setenv", "slot_"+slot+"_tries", "3").CombinedOutput(); err != nil {
			log.Printf("boot: could not mark slot %s good: %v %s", slot, err, out)
			return
		}
		log.Printf("boot: slot %s marked good", slot)
	})
}

var levels = []int{15, 45, 100}

type screen struct {
	mu    sync.Mutex
	file  string
	level int
}

func newScreen(dir string) *screen {
	s := &screen{file: filepath.Join(dir, "brightness"), level: 1}
	if b, err := os.ReadFile(s.file); err == nil {
		if n, err := strconv.Atoi(strings.TrimSpace(string(b))); err == nil && n >= 0 && n < len(levels) {
			s.level = n
		}
	}
	return s
}

func (s *screen) apply() {
	dirs, _ := filepath.Glob("/sys/class/backlight/*")
	for _, d := range dirs {
		b, err := os.ReadFile(d + "/max_brightness")
		if err != nil {
			continue
		}
		top, _ := strconv.Atoi(strings.TrimSpace(string(b)))
		v := max(1, top*levels[s.level]/100)
		if err := os.WriteFile(d+"/brightness", []byte(strconv.Itoa(v)), 0o644); err != nil {
			log.Printf("screen: %v", err)
		}
	}
}

func (s *screen) next() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.level = (s.level + 1) % len(levels)
	s.apply()
	if err := os.WriteFile(s.file, []byte(strconv.Itoa(s.level)), 0o644); err != nil {
		log.Printf("screen: %v", err)
	}
	return fmt.Sprintf("Brightness %d%%", levels[s.level])
}

func backToNocturne(dir string) error {
	if err := os.WriteFile(filepath.Join(dir, "mode"), []byte("nocturne\n"), 0o644); err != nil {
		return err
	}
	if out, err := exec.Command("systemctl", "--no-block", "restart", "chromium-kiosk").CombinedOutput(); err != nil {
		return fmt.Errorf("%v %s", err, out)
	}
	return exec.Command("systemctl", "--no-block", "stop", "the-ai-thing").Run()
}
