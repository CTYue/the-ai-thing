package main

import (
	"encoding/base64"
	"log"
	"os"
	"path/filepath"
	"strings"
)

const maxPictureSize = 150_000

// pictures holds the photo of the sign that is up, on disk so it survives a restart. It arrives in parts.
type pictures struct {
	dir string
	in  parts
}

// parts puts a picture back together. A part out of order drops the whole picture.
type parts struct {
	key  string
	data []byte
	next int
}

// add returns the picture once its last part has arrived.
func (p *parts) add(key, data string, i, n int) []byte {
	if i == 0 {
		*p = parts{key: key}
	}
	b, err := base64.StdEncoding.DecodeString(data)
	if err != nil || key != p.key || !iconKey.MatchString(key) || i != p.next || len(p.data)+len(b) > maxPictureSize {
		*p = parts{}
		return nil
	}
	p.data = append(p.data, b...)
	if p.next++; p.next < n {
		return nil
	}
	whole := p.data
	*p = parts{}
	return whole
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
	b := p.in.add(key, data, i, n)
	if b == nil || p.dir == "" {
		return false
	}
	f := filepath.Join(p.dir, key+".jpg")
	err := os.WriteFile(f+".new", b, 0o644)
	if err == nil {
		err = os.Rename(f+".new", f)
	}
	if err != nil {
		log.Printf("pictures: %v", err)
		return false
	}
	return true
}

// only removes every picture but this one.
func (p *pictures) only(keep string) {
	for _, k := range p.keys() {
		if k != keep {
			if err := os.Remove(filepath.Join(p.dir, k+".jpg")); err != nil {
				log.Printf("pictures: %v", err)
			}
		}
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
