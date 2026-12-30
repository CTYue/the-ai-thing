package main

import (
	"errors"
	"log"
	"sync"
	"time"

	"github.com/godbus/dbus/v5"
)

const (
	bluez   = "org.bluez"
	svcUUID = "7a1c0001-5e0b-4c57-9a55-a1ce75c0de01"
	rxUUID  = "7a1c0002-5e0b-4c57-9a55-a1ce75c0de01" // Mac writes
	txUUID  = "7a1c0003-5e0b-4c57-9a55-a1ce75c0de01" // device notifies

	appPath = dbus.ObjectPath("/aikeys")
	svcPath = appPath + "/service0"
	rxPath  = svcPath + "/char0"
	txPath  = svcPath + "/char1"
	advPath = appPath + "/adv0"

	ifProps = "org.freedesktop.DBus.Properties"
	ifSvc   = "org.bluez.GattService1"
	ifChar  = "org.bluez.GattCharacteristic1"
	ifAdv   = "org.bluez.LEAdvertisement1"
)

type propMap = map[string]map[string]dbus.Variant

var objects = map[dbus.ObjectPath]propMap{
	svcPath: {ifSvc: {"UUID": dbus.MakeVariant(svcUUID), "Primary": dbus.MakeVariant(true)}},
	rxPath: {ifChar: {"UUID": dbus.MakeVariant(rxUUID), "Service": dbus.MakeVariant(svcPath),
		"Flags": dbus.MakeVariant([]string{"write"})}},
	txPath: {ifChar: {"UUID": dbus.MakeVariant(txUUID), "Service": dbus.MakeVariant(svcPath),
		"Flags": dbus.MakeVariant([]string{"notify"})}},
}

var advert = propMap{ifAdv: {"Type": dbus.MakeVariant("peripheral"),
	"ServiceUUIDs": dbus.MakeVariant([]string{svcUUID}), "LocalName": dbus.MakeVariant("The Ai Thing")}}

type manager struct{}

func (manager) GetManagedObjects() (map[dbus.ObjectPath]propMap, *dbus.Error) { return objects, nil }

type props struct{ p propMap }

func (o props) GetAll(iface string) (map[string]dbus.Variant, *dbus.Error) {
	if m, ok := o.p[iface]; ok {
		return m, nil
	}
	return map[string]dbus.Variant{}, nil
}

func (o props) Get(iface, name string) (dbus.Variant, *dbus.Error) {
	if v, ok := o.p[iface][name]; ok {
		return v, nil
	}
	return dbus.Variant{}, dbus.MakeFailedError(errors.New("no such property"))
}

type adv struct{}

func (adv) Release() *dbus.Error { return nil }

type bleServer struct {
	mu   sync.Mutex
	conn *dbus.Conn
	mtu  int
	join joiner
	hub  *hub
	link *link
}

type rxChar struct{ s *bleServer }

func (c rxChar) WriteValue(v []byte, opts map[string]dbus.Variant) *dbus.Error {
	c.s.mu.Lock()
	if m, ok := opts["mtu"].Value().(uint16); ok && m >= 23 {
		c.s.mtu = int(m)
	}
	f := c.s.join.add(v)
	c.s.mu.Unlock()
	if f != nil {
		c.s.hub.receive(c.s.link, f)
	}
	return nil
}

type txChar struct{}

func (txChar) StartNotify() *dbus.Error { return nil }
func (txChar) StopNotify() *dbus.Error  { return nil }

func (s *bleServer) notify(f []byte) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.conn == nil {
		return errors.New("bluetooth is down")
	}
	for _, p := range split(f, min(s.mtu-3, 180)) {
		err := s.conn.Emit(txPath, ifProps+".PropertiesChanged", ifChar,
			map[string]dbus.Variant{"Value": dbus.MakeVariant(p)}, []string{})
		if err != nil {
			return err
		}
	}
	return nil
}

func (s *bleServer) run(lost <-chan struct{}) error {
	conn, err := dbus.ConnectSystemBus()
	if err != nil {
		return err
	}
	defer conn.Close()
	export := func(v any, p dbus.ObjectPath, i string) {
		if e := conn.Export(v, p, i); e != nil && err == nil {
			err = e
		}
	}
	export(manager{}, appPath, "org.freedesktop.DBus.ObjectManager")
	for p, m := range objects {
		export(props{m}, p, ifProps)
	}
	export(props{advert}, advPath, ifProps)
	export(adv{}, advPath, ifAdv)
	export(rxChar{s}, rxPath, ifChar)
	export(txChar{}, txPath, ifChar)
	if err != nil {
		return err
	}
	if err = conn.AddMatchSignal(dbus.WithMatchInterface("org.freedesktop.DBus"),
		dbus.WithMatchMember("NameOwnerChanged"), dbus.WithMatchArg(0, bluez)); err != nil {
		return err
	}
	sig := make(chan *dbus.Signal, 8)
	conn.Signal(sig)

	hci := conn.Object(bluez, "/org/bluez/hci0")
	if err = hci.SetProperty("org.bluez.Adapter1.Powered", dbus.MakeVariant(true)); err != nil {
		return err
	}
	none := map[string]dbus.Variant{}
	if err = hci.Call("org.bluez.GattManager1.RegisterApplication", 0, appPath, none).Err; err != nil {
		return err
	}
	register := func() error {
		return hci.Call("org.bluez.LEAdvertisingManager1.RegisterAdvertisement", 0, advPath, none).Err
	}
	if err = register(); err != nil {
		return err
	}
	s.mu.Lock()
	s.conn, s.mtu, s.join = conn, 23, joiner{}
	s.mu.Unlock()
	defer func() { s.mu.Lock(); s.conn = nil; s.mu.Unlock() }()
	log.Print("bluetooth: ready")
	for {
		select {
		case _, ok := <-sig:
			if !ok {
				return errors.New("lost the system bus")
			}
			return errors.New("bluetoothd restarted")
		case <-lost:
			// This controller can keep a stale advertisement after a link drops.
			_ = hci.Call("org.bluez.LEAdvertisingManager1.UnregisterAdvertisement", 0, advPath).Err
			if err := register(); err != nil {
				return err
			}
		}
	}
}

func serveBLE(h *hub) {
	s := &bleServer{hub: h, mtu: 23}
	s.link = h.addLink("bt", s.notify)
	lost := make(chan struct{}, 1)
	h.onLost = func(n string) {
		if n == "bt" {
			select {
			case lost <- struct{}{}:
			default:
			}
		}
	}
	for {
		log.Printf("bluetooth: %v; retrying", s.run(lost))
		time.Sleep(3 * time.Second)
	}
}
