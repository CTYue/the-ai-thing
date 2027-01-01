package main

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/binary"
	"errors"
)

// Wire protocol, identical over USB and Bluetooth:
//
//	Mac -> device  "AK1" + 16 random bytes
//	device -> Mac  "AK1" + 16 random bytes
//	then, both ways, 8-byte counter + AES-256-GCM(JSON)
//
// Keys derive from the secret of that Mac, copied during install, plus both random values, so
// a recorded button press cannot be replayed into a later session.
const magic = "AK1"

var errFrame = errors.New("bad frame")

type session struct {
	in, out       cipher.AEAD
	inCtr, outCtr uint64
}

func derive(secret []byte, label string, cn, dn []byte) cipher.AEAD {
	m := hmac.New(sha256.New, secret)
	m.Write([]byte(label))
	m.Write(cn)
	m.Write(dn)
	block, err := aes.NewCipher(m.Sum(nil))
	if err != nil {
		panic(err)
	}
	g, err := cipher.NewGCM(block)
	if err != nil {
		panic(err)
	}
	return g
}

func isHello(f []byte) bool { return len(f) == 19 && string(f[:3]) == magic }

// accept answers a hello. It does not say which Mac it is, so there is one session to try for each.
func accept(all map[string]*mac, hello []byte) (map[string]*session, []byte) {
	dn := make([]byte, 16)
	if _, err := rand.Read(dn); err != nil {
		panic(err)
	}
	cn := hello[3:]
	s := map[string]*session{}
	for id, m := range all {
		s[id] = &session{in: derive(m.secret, "mac", cn, dn), out: derive(m.secret, "dev", cn, dn)}
	}
	return s, append([]byte(magic), dn...)
}

func nonce(c uint64) []byte {
	n := make([]byte, 12)
	binary.BigEndian.PutUint64(n[4:], c)
	return n
}

func (s *session) seal(p []byte) []byte {
	s.outCtr++
	b := binary.BigEndian.AppendUint64(nil, s.outCtr)
	return s.out.Seal(b, nonce(s.outCtr), p, nil)
}

func (s *session) open(f []byte) ([]byte, error) {
	if len(f) < 24 {
		return nil, errFrame
	}
	c := binary.BigEndian.Uint64(f)
	if c <= s.inCtr {
		return nil, errFrame
	}
	p, err := s.in.Open(nil, nonce(c), f[8:], nil)
	if err != nil {
		return nil, err
	}
	s.inCtr = c
	return p, nil
}

// Bluetooth packets are small, so frames are split. Byte 0 is the part number,
// with the top bit set on the last part.
func split(f []byte, size int) [][]byte {
	var out [][]byte
	for i := 0; ; i++ {
		n := min(len(f), size-1)
		h := byte(i & 0x7f)
		if n == len(f) {
			h |= 0x80
		}
		out = append(out, append([]byte{h}, f[:n]...))
		if f = f[n:]; len(f) == 0 {
			return out
		}
	}
}

type joiner struct {
	buf  []byte
	next byte
}

func (j *joiner) add(p []byte) []byte {
	if len(p) == 0 {
		return nil
	}
	idx := p[0] & 0x7f
	if idx == 0 {
		j.buf, j.next = nil, 0
	}
	if idx != j.next || len(j.buf) > 8192 {
		j.buf, j.next = nil, 0xff
		return nil
	}
	j.buf = append(j.buf, p[1:]...)
	j.next++
	if p[0]&0x80 == 0 {
		return nil
	}
	f := j.buf
	j.buf, j.next = nil, 0
	return f
}
