package main

import (
	"archive/tar"
	"bytes"
	"compress/gzip"
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"log"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"time"
)

// code names the Go sources this program was built from. scripts/build sets it.
var code = "dev"

const (
	program    = "the-ai-thing"
	maxPacked  = 16 << 20
	maxProgram = 48 << 20
	maxWeb     = 6 << 20
)

var hexName = regexp.MustCompile(`^[0-9a-f]{64}$`)

// updater takes a new program or new screen files from the paired Mac in parts, over USB or Bluetooth.
// The parts are on disk, so a lost connection or a restart continues where it stopped.
//
//	Mac: updq kind sha size   ->  upd at start
//	Mac: updd sha at d        ->  upd at [done]
//	Mac: updgo sha            ->  upd going, then a restart, and upd kept once the new version works
type updater struct {
	dir       string
	root      fs.FS  // the screen files in use
	web       string // and their name
	kind, sha string
	size, at  int64
	busy      bool
	seen      bool // the screen shows the version in use
	linked    bool // the Mac has been reached since the start
	quit      func()
}

func (u *updater) path(n string) string { return filepath.Join(u.dir, n) }

func (u *updater) open(dir string, embedded fs.FS) {
	u.dir, u.root = dir, embedded
	// Screen files that came by themselves belong to one program. A newer program brings its own.
	if b, err := os.ReadFile(u.path("web/.base")); err == nil && string(b) == code {
		u.root = os.DirFS(u.path("web"))
	}
	u.web = webName(u.root)
	if u.quit == nil {
		u.quit = func() { os.Exit(0) }
	}
}

// webName is one name for all screen files together.
func webName(root fs.FS) string {
	h := sha256.New()
	err := fs.WalkDir(root, ".", func(p string, d fs.DirEntry, err error) error {
		if err != nil || d.IsDir() || strings.HasPrefix(d.Name(), ".") {
			return err
		}
		b, err := fs.ReadFile(root, p)
		fmt.Fprintf(h, "%s %x\n", p, sha256.Sum256(b))
		return err
	})
	if err != nil {
		log.Printf("update: %v", err)
	}
	return hex.EncodeToString(h.Sum(nil))
}

// version is the number in web/version. A Mac with a lower one must not put its older files here.
func version(root fs.FS) int {
	b, _ := fs.ReadFile(root, "version")
	n, _ := strconv.Atoi(strings.TrimSpace(string(b)))
	return n
}

func (u *updater) about() msg {
	m := msg{"code": code, "web": u.web, "version": version(u.root)}
	if b, err := os.ReadFile(u.path("bad")); err == nil {
		m["bad"] = strings.TrimSpace(string(b))
	}
	if _, err := os.Stat(u.path("trying")); err == nil {
		m["trying"] = true // it may still go back
	}
	return m
}

func (u *updater) part() string { return u.path("update/" + u.sha + ".part") }

func (u *updater) offer(kind, sha string, size int64) msg {
	no := func(why string) msg { return msg{"t": "upd", "sha": sha, "err": why} }
	if (kind != "app" && kind != "web") || !hexName.MatchString(sha) || size < 1 || size > maxPacked {
		return no("Not a valid update")
	}
	if u.busy {
		return no("Already updating")
	}
	if _, err := os.Stat(u.path("run")); err != nil {
		return no("Connect by USB and run scripts/install-device once")
	}
	u.kind, u.sha, u.size = kind, sha, size
	if err := os.MkdirAll(u.path("update"), 0o755); err != nil {
		return no(err.Error())
	}
	old, _ := filepath.Glob(u.path("update/*.part"))
	for _, f := range old {
		if f != u.part() {
			os.Remove(f)
		}
	}
	u.at = 0
	if st, err := os.Stat(u.part()); err == nil {
		u.at = st.Size()
	}
	return u.progress(true)
}

// progress says how much has arrived, and checks the whole once everything has.
func (u *updater) progress(start bool) msg {
	m := msg{"t": "upd", "sha": u.sha, "at": u.at}
	if start {
		m["start"] = true
	}
	if u.at < u.size {
		return m
	}
	b, err := os.ReadFile(u.part())
	if sum := sha256.Sum256(b); err != nil || hex.EncodeToString(sum[:]) != u.sha {
		log.Print("update: arrived damaged, starting over")
		os.Remove(u.part())
		u.at = 0
		return msg{"t": "upd", "sha": u.sha, "at": 0, "start": true, "damaged": true}
	}
	m["done"] = true
	return m
}

func (u *updater) take(sha string, at int64, data string) msg {
	if u.sha == "" || sha != u.sha || u.busy {
		return nil
	}
	b, err := base64.StdEncoding.DecodeString(data)
	if err != nil || at != u.at || at+int64(len(b)) > u.size {
		return u.progress(true)
	}
	f, err := os.OpenFile(u.part(), os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o644)
	if err == nil {
		_, err = f.Write(b)
		err = errors.Join(err, f.Close())
	}
	if err != nil {
		os.Remove(u.part())
		sha, u.sha = u.sha, ""
		return msg{"t": "upd", "sha": sha, "err": "Could not save the update: " + err.Error()}
	}
	u.at += int64(len(b))
	return u.progress(false)
}

// install switches to what has arrived. The caller restarts the program afterwards.
func (u *updater) install() error {
	b, err := os.ReadFile(u.part())
	if err != nil {
		return err
	}
	z, err := gzip.NewReader(bytes.NewReader(b))
	if err != nil {
		return err
	}
	if u.kind == "app" {
		err = u.prepareApp(z)
	} else {
		err = u.prepareWeb(z)
	}
	if err != nil {
		return err
	}
	os.Remove(u.path("bad"))
	// From here on, `run` can undo a half finished switch.
	if err = save(u.path("trying"), []byte("- 0 "+u.sha+"\n")); err != nil {
		return err
	}
	if u.kind == "app" {
		os.Remove(u.path(program + ".old"))
		if err = os.Link(u.path(program), u.path(program+".old")); err == nil {
			if err = save(u.path("trying"), []byte("app 0 "+u.sha+"\n")); err == nil {
				err = os.Rename(u.path(program+".new"), u.path(program))
			}
		}
	} else {
		if err = os.RemoveAll(u.path("web.old")); err == nil {
			if _, e := os.Stat(u.path("web")); e == nil {
				err = os.Rename(u.path("web"), u.path("web.old"))
			}
		}
		if err == nil {
			if err = save(u.path("trying"), []byte("web 0 "+u.sha+"\n")); err == nil {
				err = os.Rename(u.path("web.new"), u.path("web"))
			}
		}
	}
	syncDir(u.dir)
	return err
}

func (u *updater) prepareApp(r io.Reader) error {
	b, err := io.ReadAll(io.LimitReader(r, maxProgram+1))
	if err != nil || len(b) > maxProgram {
		return errors.Join(errors.New("the program is damaged"), err)
	}
	f := u.path(program + ".new")
	if err = save(f, b); err != nil {
		return err
	}
	if err = os.Chmod(f, 0o755); err != nil {
		return err
	}
	ctx, stop := context.WithTimeout(context.Background(), 20*time.Second)
	defer stop()
	out, err := exec.CommandContext(ctx, f, "-about").Output()
	var m struct{ Code string }
	if err != nil || json.Unmarshal(out, &m) != nil || m.Code == "" {
		os.Remove(f)
		return fmt.Errorf("the new program does not run here: %v", err)
	}
	return nil
}

func (u *updater) prepareWeb(r io.Reader) error {
	to := u.path("web.new")
	if err := os.RemoveAll(to); err != nil {
		return err
	}
	total := int64(0)
	for t := tar.NewReader(r); ; {
		h, err := t.Next()
		if err == io.EOF {
			break
		}
		if err != nil {
			return err
		}
		if total += h.Size; h.Typeflag != tar.TypeReg || !fs.ValidPath(h.Name) || strings.Contains(h.Name, `\`) || total > maxWeb {
			return errors.New("unexpected file in the update")
		}
		b, err := io.ReadAll(t)
		if err != nil {
			return err
		}
		f := filepath.Join(to, filepath.FromSlash(h.Name))
		if err = os.MkdirAll(filepath.Dir(f), 0o755); err == nil {
			err = save(f, b)
		}
		if err != nil {
			return err
		}
	}
	if _, err := os.Stat(filepath.Join(to, "index.html")); err != nil {
		return errors.New("the update has no page")
	}
	return save(filepath.Join(to, ".base"), []byte(code))
}

func save(f string, b []byte) error {
	w, err := os.Create(f)
	if err != nil {
		return err
	}
	_, err = w.Write(b)
	return errors.Join(err, w.Sync(), w.Close())
}

func syncDir(d string) {
	if f, err := os.Open(d); err == nil {
		f.Sync()
		f.Close()
	}
}

// keep ends the trial: the new version works, so the old one can go.
func (u *updater) keep() {
	// Screen files of the program before.
	if b, err := os.ReadFile(u.path("web/.base")); err == nil && string(b) != code {
		os.RemoveAll(u.path("web"))
	}
	for _, n := range []string{"trying", program + ".old", program + ".new", "web.old", "web.new", "update"} {
		if err := os.RemoveAll(u.path(n)); err != nil {
			log.Printf("update: %v", err)
		}
	}
}

// proveUpdate keeps a new version only once its page is on screen and the Mac can reach it.
func (h *hub) proveUpdate(patience time.Duration) {
	f := h.up.path("trying")
	b, err := os.ReadFile(f)
	if err != nil {
		return
	}
	for end := time.Now().Add(patience); time.Now().Before(end); time.Sleep(200 * time.Millisecond) {
		h.mu.Lock()
		ok := h.up.seen && h.up.linked
		if ok {
			h.up.keep()
		}
		h.mu.Unlock()
		if ok {
			log.Print("update: the new version works")
			h.send(msg{"t": "upd", "kept": true})
			return
		}
	}
	log.Print("update: the new version did not come up, going back")
	if p := strings.Fields(string(b)); len(p) == 3 {
		if err := save(f, []byte(p[0]+" 9 "+p[2]+"\n")); err != nil {
			log.Printf("update: %v", err)
		}
	}
	h.up.quit()
}

func (h *hub) updateLocked(m msg) msg {
	sha, _ := m["sha"].(string)
	switch m["t"] {
	case "updq":
		kind, _ := m["kind"].(string)
		size, _ := m["size"].(float64)
		return h.up.offer(kind, sha, int64(size))
	case "updd":
		at, _ := m["at"].(float64)
		data, _ := m["d"].(string)
		return h.up.take(sha, int64(at), data)
	case "updgo":
		if u := &h.up; u.sha != "" && sha == u.sha && !u.busy && u.at == u.size {
			u.busy = true
			go func() {
				if err := u.install(); err != nil {
					log.Printf("update: %v", err)
					h.mu.Lock()
					u.busy = false
					h.mu.Unlock()
					h.send(msg{"t": "upd", "sha": sha, "err": "The update could not be installed"})
					return
				}
				h.send(msg{"t": "upd", "sha": sha, "going": true})
				time.Sleep(300 * time.Millisecond)
				u.quit()
			}()
		}
	}
	return nil
}

// pack writes what the Mac app carries: the program, the screen files and their names.
func pack(to, app string) error {
	root, _ := fs.Sub(web, "web")
	b, err := os.ReadFile(app)
	if err != nil {
		return err
	}
	squeeze := func(name string, fill func(io.Writer) error) error {
		var out bytes.Buffer
		z, _ := gzip.NewWriterLevel(&out, gzip.BestCompression)
		if err := errors.Join(fill(z), z.Close()); err != nil {
			return err
		}
		return os.WriteFile(filepath.Join(to, name), out.Bytes(), 0o644)
	}
	if err := squeeze("app", func(w io.Writer) error { _, err := w.Write(b); return err }); err != nil {
		return err
	}
	if err := squeeze("web", func(w io.Writer) error {
		t := tar.NewWriter(w)
		return errors.Join(fs.WalkDir(root, ".", func(p string, d fs.DirEntry, err error) error {
			if err != nil || d.IsDir() || strings.HasPrefix(d.Name(), ".") {
				return err
			}
			b, err := fs.ReadFile(root, p)
			if err == nil {
				err = t.WriteHeader(&tar.Header{Name: p, Mode: 0o644, Size: int64(len(b)), Typeflag: tar.TypeReg})
			}
			if err == nil {
				_, err = t.Write(b)
			}
			return err
		}), t.Close())
	}); err != nil {
		return err
	}
	info, _ := json.Marshal(msg{"code": code, "web": webName(root), "version": version(root)})
	return os.WriteFile(filepath.Join(to, "info.json"), info, 0o644)
}
