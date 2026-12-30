// the-ai-thing shows four AI control keys on a Car Thing and sends presses to a Mac
// over USB networking or Bluetooth LE.
package main

import (
	"embed"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"io/fs"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync/atomic"
	"time"
)

//go:embed web
var web embed.FS

var actions = map[string]bool{"audio": true, "audio_end": true, "send": true, "yes": true, "no": true, "stop": true,
	"music_play": true, "music_next": true, "music_prev": true, "music_up": true, "music_down": true}

// wallpaper picks the picture for the weather, or the plain one if there is none.
func wallpaper(root fs.FS, scene string) string {
	if name := "weather/" + scene + ".jpg"; fs.ValidPath(name) {
		if _, err := fs.Stat(root, name); err == nil {
			return name
		}
	}
	return "wallpaper.jpg"
}

func routes(h *hub, scr *screen, dir string) http.Handler {
	var id atomic.Int64
	id.Store(time.Now().UnixMilli())
	mux := http.NewServeMux()
	root := h.up.root
	files := http.FileServerFS(root)
	mux.HandleFunc("GET /", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-cache")
		if r.URL.Path == "/" {
			// Tells apart a page from before an update and the one that belongs to this program.
			http.SetCookie(w, &http.Cookie{Name: "page", Value: h.up.web, Path: "/", SameSite: http.SameSiteStrictMode})
		}
		files.ServeHTTP(w, r)
	})
	mux.HandleFunc("GET /wallpaper", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		own := filepath.Join(dir, "wallpaper.jpg")
		if _, err := os.Stat(own); err == nil {
			w.Header().Set("X-Own-Photo", "1")
			http.ServeFile(w, r, own)
			return
		}
		http.ServeFileFS(w, r, root, wallpaper(root, r.URL.Query().Get("scene")))
	})
	picture := func(w http.ResponseWriter, r *http.Request, b []byte, key string) {
		if key == "" || r.PathValue("key") != key {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Type", "image/jpeg")
		w.Write(b)
	}
	mux.HandleFunc("GET /icon/{key}", func(w http.ResponseWriter, r *http.Request) {
		h.mu.Lock()
		key := r.PathValue("key")
		b := h.icons[key]
		h.mu.Unlock()
		if b == nil {
			key = ""
		}
		picture(w, r, b, key)
	})
	mux.HandleFunc("GET /pic/{key}", func(w http.ResponseWriter, r *http.Request) {
		h.mu.Lock()
		f := h.pics.file(r.PathValue("key"))
		h.mu.Unlock()
		if f == "" {
			http.NotFound(w, r)
			return
		}
		http.ServeFile(w, r, f)
	})
	mux.HandleFunc("GET /wall/{key}", func(w http.ResponseWriter, r *http.Request) {
		h.mu.Lock()
		b, key := h.wall, h.wallKey
		h.mu.Unlock()
		w.Header().Set("Cache-Control", "no-store")
		picture(w, r, b, key)
	})
	mux.HandleFunc("GET /art/{key}", func(w http.ResponseWriter, r *http.Request) {
		h.mu.Lock()
		b, key := h.art, h.artKey
		h.mu.Unlock()
		picture(w, r, b, key)
	})
	mux.HandleFunc("GET /events", func(w http.ResponseWriter, r *http.Request) {
		fl, ok := w.(http.Flusher)
		if !ok {
			http.Error(w, "no streaming", 500)
			return
		}
		w.Header().Set("Content-Type", "text/event-stream")
		w.Header().Set("Cache-Control", "no-store")
		c := h.subscribe()
		defer h.unsubscribe(c)
		go markBootGood()
		if page, err := r.Cookie("page"); err == nil {
			if page.Value != h.up.web {
				fmt.Fprint(w, "data: {\"t\":\"reload\"}\n\n")
				fl.Flush()
				return
			}
			h.mu.Lock()
			h.up.seen = true
			h.mu.Unlock()
		}
		beat := time.NewTicker(10 * time.Second)
		defer beat.Stop()
		for {
			select {
			case <-r.Context().Done():
				return
			case b := <-c:
				fmt.Fprintf(w, "data: %s\n\n", b)
			case <-beat.C:
				fmt.Fprint(w, ": beat\n\n")
			}
			fl.Flush()
		}
	})
	mux.HandleFunc("POST /pick/{app}", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(msg{"ok": h.send(msg{"t": "target", "app": r.PathValue("app")})})
	})
	mux.HandleFunc("POST /do/{what}", func(w http.ResponseWriter, r *http.Request) {
		what := r.PathValue("what")
		out := msg{"ok": true}
		n := id.Add(1)
		switch {
		case actions[what]:
			out["id"] = n
			out["ok"] = h.send(msg{"t": "press", "id": n, "act": what})
		case what == "next" || what == "prev" || what == "auto":
			out["ok"] = h.send(msg{"t": "target", "dir": map[string]int{"next": 1, "prev": -1, "auto": 0}[what]})
		case what == "unsign":
			n, err := strconv.ParseInt(r.URL.Query().Get("n"), 10, 64)
			out["ok"] = err == nil && h.send(msg{"t": "unsign", "n": n})
		case what == "brightness":
			out["msg"] = scr.next()
		case what == "nocturne":
			if err := backToNocturne(dir); err != nil {
				log.Printf("nocturne: %v", err)
				out["ok"], out["msg"] = false, "Could not switch to Nocturne"
			}
		default:
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(out)
	})
	return mux
}

func main() {
	dir := flag.String("dir", "/opt/nocturne/the-ai-thing", "data folder")
	page := flag.String("http", "127.0.0.1:8090", "page address")
	usb := flag.String("usb", ":47800", "USB link address")
	micTest := flag.Bool("mic-test", false, "print voice levels for 3 seconds, then exit")
	patience := flag.Duration("patience", 5*time.Minute, "how long a new version may take to come up")
	about := flag.Bool("about", false, "print the version, then exit")
	packTo := flag.String("pack", "", "write the update files for the program given as argument to this folder, then exit")
	flag.Parse()
	embedded, _ := fs.Sub(web, "web")
	if *about {
		json.NewEncoder(os.Stdout).Encode(msg{"code": code, "web": webName(embedded)})
		return
	}
	if *packTo != "" {
		if err := pack(*packTo, flag.Arg(0)); err != nil {
			log.Fatal(err)
		}
		return
	}
	if *micTest {
		h := newHub(nil)
		c, want := h.subscribe(), make(chan bool, 2)
		want <- true
		time.AfterFunc(3*time.Second, func() { want <- false; close(want) })
		go func() {
			for b := range c {
				fmt.Println(string(b))
			}
		}()
		meterLoop(h, want)
		time.Sleep(100 * time.Millisecond)
		return
	}

	b, err := os.ReadFile(filepath.Join(*dir, "secret"))
	if err != nil {
		log.Fatal(err)
	}
	secret, err := hex.DecodeString(strings.TrimSpace(string(b)))
	if err != nil || len(secret) != 32 {
		log.Fatal("secret must be 64 hex characters")
	}
	h := newHub(secret)
	h.loadIcons(filepath.Join(*dir, "icons"))
	h.pics.open(filepath.Join(*dir, "pictures"))
	h.up.open(*dir, embedded)
	go h.proveUpdate(*patience)
	scr := newScreen(*dir)
	scr.apply()
	want := make(chan bool, 16)
	h.onListen = func(on bool) { want <- on }
	go meterLoop(h, want)
	go h.watch()
	go serveUSB(h, *usb)
	go serveBLE(h)
	log.Fatal(http.ListenAndServe(*page, routes(h, scr, *dir)))
}
