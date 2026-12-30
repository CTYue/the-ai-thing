package main

import (
	"encoding/base64"
	"log"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

const maxPictures, maxPictureSize = 6, 150_000

// pictures keeps the photos shown as signs on disk. They arrive in parts.
type pictures struct {
	dir, key string
	part     []byte
	next     int
}

func (p *pictures) open(dir string) {
	if err := os.MkdirAll(dir, 0o755); err != nil {
		log.Printf("pictures: %v", err)
		return
	}
	p.dir = dir
}

// add returns true when the last part of a picture has arrived.
func (p *pictures) add(key, data string, i, n int) bool {
	if i == 0 {
		p.key, p.part, p.next = key, nil, 0
	}
	b, err := base64.StdEncoding.DecodeString(data)
	if err != nil || p.dir == "" || key != p.key || !iconKey.MatchString(key) || i != p.next || len(p.part)+len(b) > maxPictureSize {
		p.key, p.part = "", nil
		return false
	}
	p.part = append(p.part, b...)
	if p.next++; p.next < n {
		return false
	}
	f := filepath.Join(p.dir, key+".jpg")
	err = os.WriteFile(f+".new", p.part, 0o644)
	if err == nil {
		err = os.Rename(f+".new", f)
	}
	p.key, p.part = "", nil
	if err != nil {
		log.Printf("pictures: %v", err)
		return false
	}
	p.prune(key)
	return true
}

func (p *pictures) prune(keep string) {
	type old struct {
		key string
		at  int64
	}
	var all []old
	for _, k := range p.keys() {
		if s, err := os.Stat(filepath.Join(p.dir, k+".jpg")); err == nil && k != keep {
			all = append(all, old{k, s.ModTime().UnixNano()})
		}
	}
	sort.Slice(all, func(a, b int) bool { return all[a].at < all[b].at })
	for len(all) > maxPictures-1 {
		_ = os.Remove(filepath.Join(p.dir, all[0].key+".jpg"))
		all = all[1:]
	}
}

func (p *pictures) keys() []string {
	if p.dir == "" {
		return nil
	}
	var keys []string
	files, _ := filepath.Glob(filepath.Join(p.dir, "*.jpg"))
	for _, f := range files {
		keys = append(keys, strings.TrimSuffix(filepath.Base(f), ".jpg"))
	}
	return keys
}

// file is the path of a finished picture, or "".
func (p *pictures) file(key string) string {
	if p.dir == "" || !iconKey.MatchString(key) {
		return ""
	}
	f := filepath.Join(p.dir, key+".jpg")
	if _, err := os.Stat(f); err != nil {
		return ""
	}
	return f
}

func (p *pictures) has(key string) bool { return p.file(key) != "" }
