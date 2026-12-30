package main

import (
	"encoding/binary"
	"io"
	"log"
	"net"
	"time"
)

func serveUSB(h *hub, addr string) {
	for {
		ln, err := net.Listen("tcp", addr)
		if err != nil {
			log.Printf("usb: %v", err)
			time.Sleep(2 * time.Second)
			continue
		}
		for {
			c, err := ln.Accept()
			if err != nil {
				log.Printf("usb: %v", err)
				ln.Close()
				break
			}
			go handleUSB(h, c)
		}
	}
}

func handleUSB(h *hub, c net.Conn) {
	defer c.Close()
	l := h.addLink("usb", func(f []byte) error {
		c.SetWriteDeadline(time.Now().Add(2 * time.Second))
		_, err := c.Write(append(binary.BigEndian.AppendUint16(nil, uint16(len(f))), f...))
		return err
	})
	defer h.removeLink(l)
	for {
		c.SetReadDeadline(time.Now().Add(linkTimeout))
		var n [2]byte
		if _, err := io.ReadFull(c, n[:]); err != nil {
			return
		}
		size := binary.BigEndian.Uint16(n[:])
		if size > 8192 {
			return
		}
		f := make([]byte, size)
		if _, err := io.ReadFull(c, f); err != nil {
			return
		}
		h.receive(l, f)
	}
}
