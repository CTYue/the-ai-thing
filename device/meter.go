package main

import (
	"encoding/binary"
	"io"
	"log"
	"math"
	"os/exec"
	"time"
)

const (
	micChannels = 4
	micRate     = 48000
	frameTime   = 60 * time.Millisecond
	frameBytes  = micRate * 60 / 1000 * micChannels * 4
)

// meter turns sound into "how strongly are you talking", 0 to 1. Each frame is
// reduced to one number and thrown away; no audio is stored or sent.
type meter struct {
	floor  float64 // background noise in dB
	frames int
	hold   int
}

func (m *meter) frame(b []byte) float64 {
	var sum, prev float64
	n := 0
	for i := 0; i+4 <= len(b); i += micChannels * 4 {
		x := float64(int32(binary.LittleEndian.Uint32(b[i:]))) / (1 << 31)
		if n > 0 {
			d := x - prev // drops hum and the microphone's constant offset
			sum += d * d
		}
		prev = x
		n++
	}
	db := 10 * math.Log10(sum/float64(max(n-1, 1))+1e-14)
	m.frames++
	switch {
	case m.frames == 1 || db < m.floor:
		m.floor = db
	default:
		m.floor += math.Min(0.05, (db-m.floor)*0.02) // follow a noisier room, slowly
	}
	over := db - m.floor
	if over > 9 {
		m.hold = 4 // bridge the gaps between words
	} else if m.hold > 0 {
		m.hold--
	}
	if m.hold == 0 {
		return 0
	}
	return min(1, max(0.2, over/30))
}

func (h *hub) level(v float64) {
	h.mu.Lock()
	h.broadcastLocked(msg{"t": "level", "v": math.Round(v*20) / 20})
	h.mu.Unlock()
}

// meterLoop runs the microphone only while the Mac says it is listening.
func meterLoop(h *hub, want <-chan bool) {
	for on := range want {
		for on {
			on = measure(h, want)
		}
	}
}

func measure(h *hub, want <-chan bool) (again bool) {
	for _, c := range []string{"A", "B"} {
		if out, err := exec.Command("amixer", "-c", "0", "cset", "name=TODDR_"+c+" SRC SEL", "IN 4").CombinedOutput(); err != nil {
			log.Printf("mic: %v %s", err, out)
		}
	}
	cmd := exec.Command("arecord", "-q", "-D", "hw:0,1", "-f", "S32_LE", "-c", "4", "-r", "48000", "-t", "raw")
	out, err := cmd.StdoutPipe()
	if err == nil {
		err = cmd.Start()
	}
	if err != nil {
		log.Printf("mic: %v", err)
		return waitOff(want)
	}
	done := make(chan struct{})
	go func() {
		defer close(done)
		var m meter
		buf, last := make([]byte, frameBytes), 0.0
		for {
			if _, err := io.ReadFull(out, buf); err != nil {
				return
			}
			if m.frames < 2 {
				// The microphone clicks as it powers up; do not learn from that.
				m.frame(buf)
				m.floor = math.Inf(1)
				continue
			}
			if v := m.frame(buf); v != last || v > 0 {
				h.level(v)
				last = v
			}
		}
	}()
	defer func() {
		cmd.Process.Kill()
		<-done
		cmd.Wait()
		h.level(0)
	}()
	for {
		select {
		case v := <-want:
			if !v {
				return false
			}
		case <-done:
			log.Print("mic: stopped early")
			return waitOff(want)
		}
	}
}

// waitOff returns once listening ends.
func waitOff(want <-chan bool) bool {
	for v := range want {
		if !v {
			return false
		}
	}
	return false
}
