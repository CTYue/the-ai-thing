package main

import (
	"bytes"
	"crypto/rand"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"io/fs"
	mrand "math/rand"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func client(secret, hello, reply []byte) *session {
	cn, dn := hello[3:], reply[3:]
	return &session{in: derive(secret, "dev", cn, dn), out: derive(secret, "mac", cn, dn)}
}

func hello() []byte {
	n := make([]byte, 16)
	rand.Read(n)
	return append([]byte(magic), n...)
}

func TestLinkNeedsTheSecretAndRefusesReplay(t *testing.T) {
	secret := bytes.Repeat([]byte{7}, 32)
	h := newHub(secret)
	var got [][]byte
	l := h.addLink("bt", func(f []byte) error { got = append(got, f); return nil })
	ping, _ := json.Marshal(msg{"t": "ping"})

	hi := hello()
	h.receive(l, hi)
	bad := client(bytes.Repeat([]byte{8}, 32), hi, got[0])
	h.receive(l, bad.seal(ping))
	if h.send(msg{"t": "press"}) {
		t.Fatal("wrong secret must not open the link")
	}
	good := client(secret, hi, got[0])
	f := good.seal(ping)
	h.receive(l, f)
	if len(got) != 2 {
		t.Fatalf("want pong, got %d frames", len(got))
	}
	if p, err := good.open(got[1]); err != nil || string(p) != `{"t":"pong"}` {
		t.Fatal(string(p), err)
	}
	h.receive(l, f)
	if len(got) != 2 {
		t.Fatal("replayed frame was accepted")
	}
	h.receive(l, hello()) // a stranger's hello must not drop the live session
	if !h.send(msg{"t": "press"}) {
		t.Fatal("live session was dropped by an unauthenticated hello")
	}
	l.seen = time.Now().Add(-linkTimeout)
	if h.send(msg{"t": "press"}) {
		t.Fatal("silent link must count as down")
	}
}

func TestIconShowsOnlyOnceItHasArrived(t *testing.T) {
	secret := bytes.Repeat([]byte{7}, 32)
	h := newHub(secret)
	var got [][]byte
	l := h.addLink("usb", func(f []byte) error { got = append(got, f); return nil })
	hi := hello()
	h.receive(l, hi)
	c := client(secret, hi, got[0])
	h.receive(l, c.seal([]byte(`{"t":"state","name":"N","icon":"k1"}`)))
	if _, ok := h.snapshotLocked()["icon"]; ok {
		t.Fatal("icon announced before it arrived")
	}
	h.receive(l, c.seal([]byte(`{"t":"icon","key":"k1","jpg":"aGk="}`)))
	if h.snapshotLocked()["icon"] != "k1" || string(h.icons["k1"]) != "hi" {
		t.Fatal("icon missing")
	}
	h.receive(l, c.seal([]byte(`{"t":"state","name":"Claude"}`)))
	if _, ok := h.snapshotLocked()["icon"]; ok {
		t.Fatal("icon must not follow another app")
	}
}

func TestAppRowWaitsForPictures(t *testing.T) {
	h := newHub(nil)
	l := h.addLink("usb", func([]byte) error { return nil })
	l.live, l.seen = &session{}, time.Now()
	h.state = msg{"apps": []any{map[string]any{"id": "a", "icon": "k1"}, map[string]any{"id": "b", "icon": "k2"}}}
	h.icons["k2"] = []byte("x")
	row := h.snapshotLocked()["apps"].([]msg)
	if len(row) != 2 || row[0]["icon"] != nil || row[1]["icon"] != "k2" {
		t.Fatalf("got %v", row)
	}
}

func TestMeterFollowsTalkingAndPauses(t *testing.T) {
	r := mrand.New(mrand.NewSource(1))
	sound := func(amp float64) []byte {
		b := make([]byte, frameBytes)
		for i := 0; i < len(b); i += 4 {
			binary.LittleEndian.PutUint32(b[i:], uint32(int32((0.02+amp*r.NormFloat64())*(1<<31))))
		}
		return b
	}
	var m meter
	run := func(amp float64, n int) (active int, last float64) {
		for range n {
			if last = m.frame(sound(amp)); last > 0 {
				active++
			}
		}
		return
	}
	if a, _ := run(0.0005, 50); a != 0 {
		t.Fatalf("quiet room lit up %d times", a)
	}
	if a, _ := run(0.01, 50); a != 50 {
		t.Fatalf("talking lit %d of 50", a)
	}
	if a, last := run(0.0005, 20); last != 0 || a > 5 {
		t.Fatalf("kept pulsing after a pause: %d", a)
	}
	if a, _ := run(0.01, 200); a != 200 {
		t.Fatalf("faded during a long sentence: %d of 200", a)
	}
}

func TestWallpaperForEveryWeather(t *testing.T) {
	root, _ := fs.Sub(web, "web")
	for _, w := range []string{"clear", "partly", "cloudy", "fog", "rain", "snow", "storm"} {
		for _, d := range []string{"-day", "-night"} {
			if got := wallpaper(root, w+d); got != "weather/"+w+d+".jpg" {
				t.Errorf("%s: %s", w+d, got)
			}
		}
	}
	for _, bad := range []string{"", "hail-day", "../index", "../../main"} {
		if got := wallpaper(root, bad); got != "wallpaper.jpg" {
			t.Errorf("%q: %s", bad, got)
		}
	}
}

func TestCoverArrivesInParts(t *testing.T) {
	h := newHub(nil)
	l := h.addLink("usb", func([]byte) error { return nil })
	part := func(key string, i, n int, s string) msg {
		return msg{"t": "art", "key": key, "i": float64(i), "n": float64(n), "d": base64.StdEncoding.EncodeToString([]byte(s))}
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	h.handleLocked(l, part("a", 0, 2, "one"))
	if h.artKey != "" {
		t.Fatal("cover shown before it was complete")
	}
	h.handleLocked(l, part("b", 0, 2, "new "))
	h.handleLocked(l, part("b", 1, 2, "cover"))
	if h.artKey != "b" || string(h.art) != "new cover" {
		t.Fatalf("got %q %q", h.artKey, h.art)
	}
	h.handleLocked(l, part("c", 1, 2, "late"))
	if h.artKey != "b" {
		t.Fatal("a part without its start was accepted")
	}
}

func TestSplitJoin(t *testing.T) {
	for _, n := range []int{0, 1, 19, 20, 500} {
		in := bytes.Repeat([]byte{9}, n)
		var j joiner
		var out []byte
		for _, p := range split(in, 20) {
			if len(p) > 20 {
				t.Fatal("part too long")
			}
			if f := j.add(p); f != nil {
				out = f
			}
		}
		if !bytes.Equal(in, out) {
			t.Fatalf("size %d did not survive", n)
		}
	}
}

func TestRunningSlot(t *testing.T) {
	for in, want := range map[string]string{"ro superbird.slot=b x": "b", "superbird.slot=a\n": "a",
		"superbird.slot=c": "", "superbird.slot=a superbird.slot=b": "", "": ""} {
		if got, ok := runningSlot(in); ok != (want != "") || (ok && got != want) {
			t.Errorf("%q: %q %v", in, got, ok)
		}
	}
}

func TestPicturesSurviveARestart(t *testing.T) {
	dir, secret := filepath.Join(t.TempDir(), "icons"), bytes.Repeat([]byte{7}, 32)
	jpg := []byte{0xff, 0xd8, 1, 2, 0xff, 0xd9}
	h := newHub(secret)
	h.loadIcons(dir)
	h.keepIconLocked("aa11", jpg)
	h.keepIconLocked("../evil", jpg)
	if err := os.WriteFile(filepath.Join(dir, "bb22.jpg"), jpg[:4], 0o644); err != nil {
		t.Fatal(err)
	}
	h = newHub(secret)
	h.loadIcons(dir)
	if !bytes.Equal(h.icons["aa11"], jpg) || len(h.icons) != 1 {
		t.Fatalf("want only the whole picture, got %d", len(h.icons))
	}
	var got [][]byte
	l := h.addLink("bt", func(f []byte) error { got = append(got, f); return nil })
	hi := hello()
	h.receive(l, hi)
	c := client(secret, hi, got[0])
	for _, want := range []string{`{"have":["aa11"],"t":"pong"}`, `{"t":"pong"}`} {
		h.receive(l, c.seal([]byte(`{"t":"ping"}`)))
		if p, err := c.open(got[len(got)-1]); err != nil || string(p) != want {
			t.Fatalf("want %s, got %s %v", want, p, err)
		}
	}
	for i := 0; i <= maxIcons; i++ {
		h.keepIconLocked(string(rune('a'+i%26))+string(rune('a'+i/26)), jpg)
	}
	if f, _ := filepath.Glob(filepath.Join(dir, "*")); len(h.icons) > maxIcons || len(f) != len(h.icons) {
		t.Fatalf("store not kept small: %d in memory, %d files", len(h.icons), len(f))
	}
}
