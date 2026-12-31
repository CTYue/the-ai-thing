package main

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"log"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
)

// Every Mac has its own key, so adding or removing one leaves the others alone.
// Only one Mac is in use at a time: the others are told so, and nothing they send counts.
type mac struct {
	secret []byte
	name   string
	last   int64 // seconds, by that Mac's clock, because the one here is wrong
}

type macs struct {
	dir  string // "" keeps everything in memory
	all  map[string]*mac
	used string // the id of the Mac in use
}

// macID names a key without giving it away.
func macID(secret []byte) string {
	s := sha256.Sum256(secret)
	return hex.EncodeToString(s[:8])
}

func readKey(s string) []byte {
	b, err := hex.DecodeString(strings.TrimSpace(s))
	if err != nil || len(b) != 32 {
		return nil
	}
	return b
}

// load reads keys/<id> (key, name and last use, one per line) and `secret`, the only key before there could be more.
func (m *macs) load(dir string) error {
	m.dir, m.all = dir, map[string]*mac{}
	files, _ := filepath.Glob(filepath.Join(dir, "keys", "*"))
	for _, f := range files {
		b, err := os.ReadFile(f)
		if err != nil {
			log.Printf("macs: %v", err)
			continue
		}
		p := append(strings.Split(string(b), "\n"), "", "")
		if k := readKey(p[0]); k != nil && macID(k) == filepath.Base(f) {
			last, _ := strconv.ParseInt(p[2], 10, 64)
			m.all[macID(k)] = &mac{k, p[1], last}
		}
	}
	if b, err := os.ReadFile(filepath.Join(dir, "secret")); err == nil {
		if k := readKey(string(b)); k != nil && m.all[macID(k)] == nil {
			m.all[macID(k)] = &mac{secret: k}
		}
	}
	if len(m.all) == 0 {
		return errors.New("no Mac is set up")
	}
	b, _ := os.ReadFile(filepath.Join(dir, "used"))
	if id := strings.TrimSpace(string(b)); m.all[id] != nil {
		m.used = id
	}
	return nil
}

func (m *macs) write(name, text string) {
	if m.dir == "" {
		return
	}
	f := filepath.Join(m.dir, name)
	err := os.MkdirAll(filepath.Dir(f), 0o700)
	if err == nil {
		// Hidden while it is written, so half a key is never read.
		tmp := filepath.Join(filepath.Dir(f), "."+filepath.Base(f))
		os.Remove(tmp)
		if err = os.WriteFile(tmp, []byte(text), 0o600); err == nil {
			err = os.Rename(tmp, f)
		}
		syncDir(filepath.Dir(f))
	}
	if err != nil {
		log.Printf("macs: %v", err)
	}
}

func (m *macs) use(id string) {
	if m.used != id {
		m.used = id
		m.write("used", id+"\n")
	}
}

// met notes what a Mac says about itself when it connects.
func (m *macs) met(id, name string, now int64) {
	k := m.all[id]
	name = strings.Join(strings.Fields(name), " ")
	if r := []rune(name); len(r) > 40 {
		name = string(r[:40])
	}
	if k == nil || name == "" {
		return
	}
	k.name, k.last = name, now
	m.write("keys/"+id, hex.EncodeToString(k.secret)+"\n"+name+"\n"+strconv.FormatInt(now, 10)+"\n")
}

// forget removes a Mac, but never the one in use.
func (m *macs) forget(id string) bool {
	if id == m.used || m.all[id] == nil || m.all[m.used] == nil {
		return false
	}
	delete(m.all, id)
	if m.dir != "" {
		if err := os.Remove(filepath.Join(m.dir, "keys", id)); err != nil && !os.IsNotExist(err) {
			log.Printf("macs: %v", err)
		}
		if b, _ := os.ReadFile(filepath.Join(m.dir, "secret")); macID(readKey(string(b))) == id {
			m.write("secret", hex.EncodeToString(m.all[m.used].secret)+"\n") // or it would be back after a restart
		}
	}
	return true
}

func (m *macs) name(id string) string {
	if k := m.all[id]; k != nil && k.name != "" {
		return k.name
	}
	return "another Mac"
}

func (m *macs) list() []msg {
	out := []msg{}
	for id, k := range m.all {
		out = append(out, msg{"id": id, "name": k.name, "last": k.last, "used": id == m.used})
	}
	slices.SortFunc(out, func(a, b msg) int { return strings.Compare(a["id"].(string), b["id"].(string)) })
	return out
}

// macLocked handles what is about Macs. true means the message is dealt with.
func (h *hub) macLocked(l *link, m msg) bool {
	t := m["t"]
	if t == "use" && l.mac != h.macs.used {
		was := h.activeLocked()
		h.macs.use(l.mac)
		if was != nil {
			h.sendLocked(was, msg{"t": "inuse", "inuse": h.macs.name(l.mac)})
		}
		// Nothing of the other Mac stays on the screen.
		h.state, l.greeted = msg{}, false
		h.tidyPicturesLocked()
		h.wall, h.wallKey = nil, ""
		h.publishLocked()
		h.pongLocked(l, true)
		return true
	}
	if l.mac != h.macs.used {
		if t == "ping" {
			h.sendLocked(l, msg{"t": "pong", "inuse": h.macs.name(h.macs.used)})
		}
		return true
	}
	if t == "forget" {
		id, _ := m["id"].(string)
		if h.macs.forget(id) {
			for _, x := range h.links {
				if x.mac == id {
					x.live = nil
				}
			}
		}
		h.sendLocked(l, msg{"t": "macs", "macs": h.macs.list()})
		return true
	}
	return t == "use"
}
