package main

import (
	"encoding/base64"
	"encoding/json"
	"sync"
	"time"
)

const linkTimeout = 13 * time.Second

type msg map[string]any

// link is one connection. Only a Mac whose key is here can make it live.
type link struct {
	name    string
	write   func([]byte) error
	pending map[string]*session // one for each Mac it could be
	mac     string              // whose key opened it
	live    *session
	seen    time.Time
	greeted bool // told which pictures are already here
}

type hub struct {
	listening bool
	onListen  func(bool)
	mu        sync.Mutex
	macs      macs
	links     []*link
	state     msg
	icons     map[string][]byte
	iconDir   string
	pics      pictures
	wall      []byte // your own wallpaper, only ever in memory
	wallKey   string
	wallIn    parts
	up        updater
	stateAt   time.Time
	art       []byte // cover of what is playing
	artKey    string
	artPart   []byte // cover still arriving
	artNext   int
	subs      map[chan []byte]bool
	onLost    func(string)
	onLive    func(string) // a Mac has connected, and others could too
}

func newHub(secret []byte) *hub {
	m := macs{all: map[string]*mac{}}
	if secret != nil {
		m.all[macID(secret)] = &mac{secret: secret}
	}
	return &hub{macs: m, subs: map[chan []byte]bool{}, state: msg{}, icons: map[string][]byte{}}
}

func (h *hub) addLink(name string, write func([]byte) error) *link {
	l := &link{name: name, write: write}
	h.mu.Lock()
	h.links = append(h.links, l)
	h.mu.Unlock()
	return l
}

func (h *hub) removeLink(l *link) {
	h.mu.Lock()
	for i, x := range h.links {
		if x == l {
			h.links = append(h.links[:i], h.links[i+1:]...)
			break
		}
	}
	h.publishLocked()
	h.mu.Unlock()
}

func (h *hub) receive(l *link, f []byte) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if isHello(f) {
		var reply []byte
		l.pending, reply = accept(h.macs.all, f)
		_ = l.write(reply)
		return
	}
	var p []byte
	err := errFrame
	for id, s := range l.pending {
		if p, err = s.open(f); err == nil && h.macs.all[id] != nil {
			l.live, l.pending, l.mac, l.greeted = s, nil, id, false
			if h.macs.used == "" {
				h.macs.use(id)
			}
			if h.onLive != nil && len(h.macs.all) > 1 {
				h.onLive(l.name)
			}
			break
		}
	}
	if err != nil && l.live != nil {
		p, err = l.live.open(f)
	}
	if err != nil {
		return
	}
	l.seen = time.Now()
	var m msg
	if json.Unmarshal(p, &m) != nil {
		return
	}
	h.handleLocked(l, m)
}

func (h *hub) handleLocked(l *link, m msg) {
	h.up.linked = true
	name, _ := m["mac"].(string)
	if !l.greeted && name != "" {
		now, _ := m["now"].(float64)
		h.macs.met(l.mac, name, int64(now))
	}
	if h.macLocked(l, m) {
		l.greeted = true
		return
	}
	switch m["t"] {
	case "ping":
		h.pongLocked(l, name != "")
	case "state":
		h.state, h.stateAt = m, time.Now()
		h.tidyPicturesLocked()
		if h.state["wall"] != h.wallKey {
			h.wall, h.wallKey = nil, ""
		}
		h.publishLocked()
	case "icon":
		key, _ := m["key"].(string)
		data, _ := m["jpg"].(string)
		if b, err := base64.StdEncoding.DecodeString(data); err == nil && key != "" {
			h.keepIconLocked(key, b)
			h.publishLocked()
		}
	case "art":
		key, _ := m["key"].(string)
		data, _ := m["d"].(string)
		i, _ := m["i"].(float64)
		n, _ := m["n"].(float64)
		b, err := base64.StdEncoding.DecodeString(data)
		if int(i) == 0 {
			h.artPart, h.artNext = nil, 0
		}
		if err != nil || key == "" || n > 16 || int(i) != h.artNext {
			return
		}
		h.artPart = append(h.artPart, b...)
		h.artNext++
		if h.artNext == int(n) {
			h.art, h.artKey, h.artPart = h.artPart, key, nil
			h.publishLocked()
		}
	case "pic":
		key, _ := m["key"].(string)
		data, _ := m["d"].(string)
		i, _ := m["i"].(float64)
		n, _ := m["n"].(float64)
		if h.pics.add(key, data, int(i), int(n)) {
			h.tidyPicturesLocked() // the sign may have ended meanwhile
			h.publishLocked()
		}
	case "wall":
		key, _ := m["key"].(string)
		data, _ := m["d"].(string)
		i, _ := m["i"].(float64)
		n, _ := m["n"].(float64)
		// It may have been removed meanwhile.
		if b := h.wallIn.add(key, data, int(i), int(n)); b != nil && h.state["wall"] == key {
			h.wall, h.wallKey = b, key
			h.publishLocked()
		}
	case "updq", "updd", "updgo":
		if r := h.updateLocked(m); r != nil {
			h.sendLocked(l, r)
		}
	case "result":
		h.broadcastLocked(m)
	}
}

// pongLocked answers the heartbeat. The first one says what is already here.
func (h *hub) pongLocked(l *link, knows bool) {
	m := msg{"t": "pong"}
	keys := append(h.iconKeysLocked(), h.pics.keys()...)
	if h.wall != nil {
		keys = append(keys, h.wallKey)
	}
	if !l.greeted && len(keys) > 0 {
		m["have"] = keys
	}
	if !l.greeted && h.up.web != "" {
		m["about"] = h.up.about()
	}
	if !l.greeted && knows {
		m["macs"] = h.macs.list()
	}
	l.greeted = true
	h.sendLocked(l, m)
}

func (h *hub) sendLocked(l *link, m msg) bool {
	b, err := json.Marshal(m)
	return err == nil && l.write(l.live.seal(b)) == nil
}

func (h *hub) activeLocked() *link {
	var best *link
	for _, l := range h.links {
		if l.live != nil && l.mac == h.macs.used && time.Since(l.seen) < linkTimeout && (best == nil || l.name == "usb") {
			best = l
		}
	}
	return best
}

// send never queues: a YES pressed while disconnected must not arrive later.
func (h *hub) send(m msg) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	l := h.activeLocked()
	return l != nil && h.sendLocked(l, m)
}

func (h *hub) snapshotLocked() msg {
	m := msg{"t": "state", "link": ""}
	if l := h.activeLocked(); l != nil {
		for k, v := range h.state {
			m[k] = v
		}
		m["link"] = l.name
		if !h.hasIconLocked(m["icon"]) {
			delete(m, "icon") // still on its way
		}
		if h.wall == nil || m["wall"] != h.wallKey {
			delete(m, "wall") // the weather stays until it is here
		}
		if apps, ok := m["apps"].([]any); ok {
			row := []msg{}
			for _, a := range apps {
				a, ok := a.(map[string]any)
				if !ok {
					continue
				}
				c := msg{}
				for k, v := range a {
					if k != "icon" || h.hasIconLocked(v) {
						c[k] = v
					}
				}
				row = append(row, c)
			}
			m["apps"] = row
		}
		if sign, ok := m["sign"].(map[string]any); ok {
			c := msg{}
			for k, v := range sign {
				c[k] = v
			}
			if key, _ := c["pic"].(string); key != "" && !h.pics.has(key) {
				c["wait"] = true // still on its way
			}
			// The clock here is wrong, so the Mac sends how long is left and it counts down from there.
			if left, ok := c["left"].(float64); ok {
				c["left"] = max(0, int64(left)-time.Since(h.stateAt).Milliseconds())
			}
			m["sign"] = c
		}
		if song, ok := m["media"].(map[string]any); ok {
			c := msg{"age": time.Since(h.stateAt).Milliseconds()}
			for k, v := range song {
				if k == "art" && v != h.artKey || k == "icon" && !h.hasIconLocked(v) {
					continue // still on its way
				}
				c[k] = v
			}
			m["media"] = c
		}
	}
	return m
}

// tidyPicturesLocked keeps only the picture of the sign that is up.
func (h *hub) tidyPicturesLocked() {
	sign, _ := h.state["sign"].(map[string]any)
	key, _ := sign["pic"].(string)
	h.pics.only(key)
}

func (h *hub) hasIconLocked(key any) bool {
	k, _ := key.(string)
	return h.icons[k] != nil
}

func (h *hub) publishLocked() {
	m := h.snapshotLocked()
	h.broadcastLocked(m)
	if on := m["listening"] == true; on != h.listening && h.onListen != nil {
		h.listening = on
		h.onListen(on)
	}
}

func (h *hub) broadcastLocked(m msg) {
	b, _ := json.Marshal(m)
	for c := range h.subs {
		select {
		case c <- b:
		default:
		}
	}
}

func (h *hub) subscribe() chan []byte {
	c := make(chan []byte, 16)
	h.mu.Lock()
	defer h.mu.Unlock()
	h.subs[c] = true
	b, _ := json.Marshal(h.snapshotLocked())
	c <- b
	return c
}

func (h *hub) unsubscribe(c chan []byte) {
	h.mu.Lock()
	delete(h.subs, c)
	h.mu.Unlock()
}

func (h *hub) watch() {
	for range time.Tick(time.Second) {
		h.mu.Lock()
		var lost []string
		for _, l := range h.links {
			if l.live != nil && time.Since(l.seen) >= linkTimeout {
				l.live = nil
				lost = append(lost, l.name)
			}
		}
		if len(lost) > 0 {
			h.publishLocked()
		}
		h.mu.Unlock()
		for _, n := range lost {
			if h.onLost != nil {
				h.onLost(n)
			}
		}
	}
}
