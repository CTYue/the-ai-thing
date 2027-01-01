package main

import (
	"archive/tar"
	"bytes"
	"crypto/rand"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"io/fs"
	mrand "math/rand"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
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

func TestSignCountsDownWithoutTheMac(t *testing.T) {
	secret := bytes.Repeat([]byte{7}, 32)
	h := newHub(secret)
	var got [][]byte
	l := h.addLink("bt", func(f []byte) error { got = append(got, f); return nil })
	hi := hello()
	h.receive(l, hi)
	c := client(secret, hi, got[0])
	b, _ := json.Marshal(msg{"t": "state", "sign": msg{"n": 5, "left": 60000}})
	h.receive(l, c.seal(b))
	left := func() int64 { return h.snapshotLocked()["sign"].(msg)["left"].(int64) }
	if v := left(); v > 60000 || v < 59000 {
		t.Fatalf("left %d", v)
	}
	h.stateAt = h.stateAt.Add(-45 * time.Second)
	if v := left(); v > 15000 || v < 14000 {
		t.Fatalf("left %d after 45 s", v)
	}
	h.stateAt = h.stateAt.Add(-time.Hour)
	if v := left(); v != 0 {
		t.Fatalf("left %d after the end", v)
	}
}

func TestSignPictureArrivesInPartsAndStays(t *testing.T) {
	dir, secret := t.TempDir(), bytes.Repeat([]byte{7}, 32)
	h := newHub(secret)
	h.pics.open(dir)
	var got [][]byte
	l := h.addLink("bt", func(f []byte) error { got = append(got, f); return nil })
	hi := hello()
	h.receive(l, hi)
	c := client(secret, hi, got[0])
	say := func(m msg) { b, _ := json.Marshal(m); h.receive(l, c.seal(b)) }
	say(msg{"t": "state", "sign": msg{"n": 5, "pic": "aa11"}})
	sign := func() msg { return h.snapshotLocked()["sign"].(msg) }
	if sign()["wait"] != true {
		t.Fatal("picture announced before it arrived")
	}
	part := func(i int, s string) {
		say(msg{"t": "pic", "key": "aa11", "i": i, "n": 2, "d": base64.StdEncoding.EncodeToString([]byte(s))})
	}
	part(1, "lost start")
	part(0, "he")
	part(1, "llo")
	if b, _ := os.ReadFile(h.pics.file("aa11")); string(b) != "hello" || sign()["wait"] != nil {
		t.Fatalf("got %q", b)
	}
	h.pics.add("../evil", "aGk=", 0, 1)
	big := base64.StdEncoding.EncodeToString(make([]byte, maxPictureSize+1))
	if h.pics.add("bb22", big, 0, 1) || h.pics.has("bb22") || h.pics.file("../aa11") != "" {
		t.Fatal("accepted a bad picture")
	}
	h.pics.add("cc33", "aGk=", 0, 1)
	say(msg{"t": "state", "sign": msg{"n": 6, "pic": "cc33"}})
	if h.pics.has("aa11") || !h.pics.has("cc33") {
		t.Fatal("an old picture was kept")
	}
	say(msg{"t": "state"})
	part(0, "la")
	part(1, "te")
	if k := h.pics.keys(); len(k) != 0 {
		t.Fatalf("kept after the sign ended: %v", k)
	}
}

func TestWallpaperStaysInMemoryUntilRemoved(t *testing.T) {
	dir, secret := t.TempDir(), bytes.Repeat([]byte{7}, 32)
	h := newHub(secret)
	h.pics.open(dir)
	h.up.root, _ = fs.Sub(web, "web")
	var got [][]byte
	l := h.addLink("bt", func(f []byte) error { got = append(got, f); return nil })
	hi := hello()
	h.receive(l, hi)
	c := client(secret, hi, got[0])
	say := func(m msg) { b, _ := json.Marshal(m); h.receive(l, c.seal(b)) }
	part := func(key string, i int, s string) {
		say(msg{"t": "wall", "key": key, "i": i, "n": 2, "d": base64.StdEncoding.EncodeToString([]byte(s))})
	}
	web := routes(h, nil, dir)
	get := func(key string) (int, string) {
		w := httptest.NewRecorder()
		web.ServeHTTP(w, httptest.NewRequest("GET", "/wall/"+key, nil))
		return w.Code, w.Body.String()
	}
	say(msg{"t": "state", "wall": "aa11"})
	part("aa11", 0, "he")
	if h.snapshotLocked()["wall"] != nil {
		t.Fatal("wallpaper announced before it arrived")
	}
	part("aa11", 1, "llo")
	if code, b := get("aa11"); h.snapshotLocked()["wall"] != "aa11" || code != 200 || b != "hello" {
		t.Fatalf("got %d %q", code, b)
	}
	if code, _ := get("bb22"); code != 404 {
		t.Fatal("served a picture that is not here")
	}
	say(msg{"t": "ping"})
	m := msg{}
	p, _ := c.open(got[len(got)-1])
	json.Unmarshal(p, &m)
	if have, _ := m["have"].([]any); len(have) != 1 || have[0] != "aa11" {
		t.Fatalf("have %v", m["have"])
	}
	if files, _ := os.ReadDir(dir); len(files) != 0 {
		t.Fatalf("written to disk: %v", files)
	}
	say(msg{"t": "state"})
	if code, _ := get("aa11"); h.wall != nil || h.snapshotLocked()["wall"] != nil || code != 404 {
		t.Fatal("kept after it was removed")
	}
	part("aa11", 0, "la")
	part("aa11", 1, "te")
	if h.wall != nil {
		t.Fatal("came back after it was removed")
	}
}

func TestUpdateKeepsOutWhatDoesNotBelong(t *testing.T) {
	root, _ := fs.Sub(web, "web")
	u := &updater{quit: func() {}}
	u.open(t.TempDir(), root)
	good := strings.Repeat("ab", 32)
	if u.offer("web", good, 9)["err"] == nil {
		t.Fatal("took an update without a way back")
	}
	os.WriteFile(u.path("run"), nil, 0o755)
	for _, bad := range []msg{u.offer("web", "../../etc/passwd", 9), u.offer("other", good, 9), u.offer("app", good, 1<<40)} {
		if bad["err"] == nil {
			t.Fatalf("accepted %v", bad)
		}
	}
	if m := u.offer("web", good, 4); m["at"] != int64(0) {
		t.Fatal(m)
	}
	u.take(good, 0, "aGk=")
	if m := u.take(good, 0, "aGk="); m["start"] == nil || m["at"] != int64(2) {
		t.Fatalf("a repeated part was added twice: %v", m)
	}
	if m := u.take(good, 2, "aGk="); m["damaged"] == nil || m["at"] != 0 {
		t.Fatalf("a wrong file was accepted: %v", m)
	}
	for _, name := range []string{"../out", "/etc/x", "a/../../x"} {
		var b bytes.Buffer
		w := tar.NewWriter(&b)
		w.WriteHeader(&tar.Header{Name: name, Mode: 0o644, Size: 1, Typeflag: tar.TypeReg})
		w.Write([]byte("x"))
		w.Close()
		if u.prepareWeb(&b) == nil {
			t.Fatalf("wrote outside its folder: %s", name)
		}
	}
}

func TestKeepRemovesOnlyWhatIsOld(t *testing.T) {
	root, _ := fs.Sub(web, "web")
	u := &updater{quit: func() {}}
	u.open(t.TempDir(), root)
	for _, base := range []string{code, "older"} {
		os.MkdirAll(u.path("web"), 0o755)
		os.WriteFile(u.path("web/.base"), []byte(base), 0o644)
		os.WriteFile(u.path("trying"), nil, 0o644)
		u.keep()
		_, web := os.Stat(u.path("web"))
		if _, err := os.Stat(u.path("trying")); err == nil || (web == nil) != (base == code) {
			t.Fatalf("base %s: web %v, trying %v", base, web, err)
		}
	}
}

// fake is a Mac with a key of its own.
type fake struct {
	h    *hub
	l    *link
	s    *session
	key  []byte
	got  [][]byte
	name string
}

func (f *fake) connect(link string) {
	f.l = f.h.addLink(link, func(b []byte) error { f.got = append(f.got, b); return nil })
	hi := hello()
	f.h.receive(f.l, hi)
	f.s = client(f.key, hi, f.got[len(f.got)-1])
	f.got = nil
	f.say(msg{"t": "ping", "mac": f.name, "now": 1000})
}

func (f *fake) say(m msg) { b, _ := json.Marshal(m); f.h.receive(f.l, f.s.seal(b)) }

func (f *fake) heard() (all []msg) {
	for _, b := range f.got {
		if p, err := f.s.open(b); err == nil {
			m := msg{}
			json.Unmarshal(p, &m)
			all = append(all, m)
		}
	}
	f.got = nil
	return
}

func TestSongWaitsForItsPictures(t *testing.T) {
	secret := bytes.Repeat([]byte{7}, 32)
	h := newHub(secret)
	var got [][]byte
	l := h.addLink("usb", func(f []byte) error { got = append(got, f); return nil })
	hi := hello()
	h.receive(l, hi)
	h.receive(l, client(secret, hi, got[0]).seal([]byte(`{"t":"state","media":{"title":"Golden Hour","icon":"aa11","art":"bb22"}}`)))
	song := func() msg { return h.snapshotLocked()["media"].(msg) }
	if s := song(); s["title"] != "Golden Hour" || s["icon"] != nil || s["art"] != nil {
		t.Fatalf("shows pictures that are not here: %v", s)
	}
	h.keepIconLocked("aa11", []byte("logo"))
	h.art, h.artKey = []byte("cover"), "bb22"
	if s := song(); s["icon"] != "aa11" || s["art"] != "bb22" {
		t.Fatalf("pictures are missing: %v", s)
	}
}

func TestOneMacAtATime(t *testing.T) {
	dir := t.TempDir()
	home, office := &fake{key: bytes.Repeat([]byte{1}, 32), name: "Home"}, &fake{key: bytes.Repeat([]byte{2}, 32), name: "Office"}
	// Home was set up before there could be more than one.
	os.WriteFile(filepath.Join(dir, "secret"), []byte(strings.Repeat("01", 32)+"\n"), 0o600)
	os.Mkdir(filepath.Join(dir, "keys"), 0o700)
	os.WriteFile(filepath.Join(dir, "keys", macID(office.key)), []byte(strings.Repeat("02", 32)+"\nOffice\n"), 0o600)
	start := func() *hub {
		h := newHub(nil)
		if err := h.macs.load(dir); err != nil || len(h.macs.all) != 2 {
			t.Fatal(err, len(h.macs.all))
		}
		home.h, office.h = h, h
		return h
	}
	h := start()
	home.connect("bt")
	if m := home.heard(); len(m) != 1 || m[0]["inuse"] != nil || len(m[0]["macs"].([]any)) != 2 {
		t.Fatalf("home got %v", m)
	}
	home.say(msg{"t": "state", "name": "Claude", "sign": msg{"n": 1}})

	office.connect("usb") // the cable does not make it the one in use
	if m := office.heard(); len(m) != 1 || m[0]["inuse"] != "Home" || m[0]["macs"] != nil || m[0]["about"] != nil {
		t.Fatalf("office got %v", m)
	}
	office.say(msg{"t": "state", "name": "Muse"})
	office.say(msg{"t": "forget", "id": macID(home.key)})
	office.say(msg{"t": "updq", "kind": "web", "sha": strings.Repeat("ab", 32), "size": 9})
	if h.snapshotLocked()["name"] != "Claude" || len(h.macs.all) != 2 || h.up.sha != "" || len(office.heard()) != 0 {
		t.Fatal("a Mac that is not in use changed something")
	}
	h.send(msg{"t": "press", "act": "yes"})
	if a, b := home.heard(), office.heard(); len(a) != 1 || a[0]["act"] != "yes" || len(b) != 0 {
		t.Fatalf("Yes went to %v and %v", a, b)
	}

	office.say(msg{"t": "use"})
	if m := home.heard(); len(m) != 1 || m[0]["t"] != "inuse" || m[0]["inuse"] != "Office" {
		t.Fatalf("home was told %v", m)
	}
	if s := h.snapshotLocked(); s["name"] != nil || s["sign"] != nil || s["link"] != "usb" {
		t.Fatalf("still shows the other Mac: %v", s)
	}
	home.say(msg{"t": "state", "name": "Claude"}) // sent just before it heard
	h.send(msg{"t": "press", "act": "yes"})
	if a, b := home.heard(), office.heard(); len(a) != 0 || len(b) != 2 || b[0]["macs"] == nil || b[1]["act"] != "yes" || h.snapshotLocked()["name"] != nil {
		t.Fatalf("after switching: %v and %v", a, b)
	}
	// The Mac in use is gone: a press must not reach the other one instead.
	office.l.seen = time.Now().Add(-linkTimeout)
	if h.send(msg{"t": "press", "act": "yes"}) || len(home.heard()) != 0 {
		t.Fatal("a press went to a Mac that is not in use")
	}

	h = start() // it remembers which Mac, and Home's name
	if h.macs.name(h.macs.used) != "Office" || h.macs.name(macID(home.key)) != "Home" {
		t.Fatal("forgot after a restart")
	}
	home.connect("bt")
	office.connect("bt")
	home.heard()
	office.say(msg{"t": "forget", "id": macID(office.key)})
	office.say(msg{"t": "forget", "id": macID(home.key)})
	if len(h.macs.all) != 1 || home.l.live != nil {
		t.Fatal("wrong Mac removed, or still connected")
	}
	h = newHub(nil)
	if err := h.macs.load(dir); err != nil || len(h.macs.all) != 1 || h.macs.all[macID(office.key)] == nil {
		t.Fatal("a removed Mac came back after a restart")
	}
	home.h = h
	home.connect("bt")
	if home.l.live != nil {
		t.Fatal("a removed Mac still connects")
	}
}

func TestAppFromBeforeStillConnects(t *testing.T) {
	h := newHub(bytes.Repeat([]byte{1}, 32))
	m := &fake{h: h, key: bytes.Repeat([]byte{1}, 32)} // sends no name
	m.connect("bt")
	m.say(msg{"t": "state", "name": "Claude"})
	if h.snapshotLocked()["name"] != "Claude" || m.heard()[0]["macs"] != nil {
		t.Fatal("an older Mac app no longer works as before")
	}
}
