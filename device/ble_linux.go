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

	appPath = dbus.ObjectPath("/theaithing")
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
		"Flags": dbus.MakeVariant([]string{"write", "write-without-response"})}},
	txPath: {ifChar: {"UUID": dbus.MakeVariant(txUUID), "Service": dbus.MakeVariant(svcPath),
		"Flags": dbus.MakeVariant([]string{"notify"})}},
}

var advert = propMap{ifAdv: {"Type": dbus.MakeVariant("peripheral"),
	"ServiceUUIDs": dbus.MakeVariant([]string{svcUUID}), "LocalName": dbus.MakeVariant("The Ai Thing"),
	// In milliseconds. BlueZ's own 1280 is so rare that a Mac, which listens only in short moments,
	// needed up to 2 minutes to connect.
	"MinInterval": dbus.MakeVariant(uint32(150)), "MaxInterval": dbus.MakeVariant(uint32(160))}}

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
	hub  *hub
	macs map[dbus.ObjectPath]*bleMac
}

// bleMac is one Mac on the air. Everything sent reaches each of them, but only the right one can read it.
type bleMac struct {
	mtu   int
	join  joiner
	link  *link
	heard time.Time
}

type rxChar struct{}

// WriteValue only acknowledges: took has already read the packet.
func (rxChar) WriteValue([]byte, map[string]dbus.Variant) *dbus.Error { return nil }

// took reads what the Mac writes. godbus runs exported methods in parallel, which
// could swap packets sent back to back, so they are read here, in order of arrival.
func (s *bleServer) took(m *dbus.Message) {
	path, _ := m.Headers[dbus.FieldPath].Value().(dbus.ObjectPath)
	name, _ := m.Headers[dbus.FieldMember].Value().(string)
	if m.Type != dbus.TypeMethodCall || path != rxPath || name != "WriteValue" || len(m.Body) != 2 {
		return
	}
	v, ok := m.Body[0].([]byte)
	opts, _ := m.Body[1].(map[string]dbus.Variant)
	if !ok {
		return
	}
	from, _ := opts["device"].Value().(dbus.ObjectPath)
	c := s.macOn(from)
	s.mu.Lock()
	if n, ok := opts["mtu"].Value().(uint16); ok && n >= 23 {
		c.mtu = int(n)
	}
	c.heard = time.Now()
	f := c.join.add(v)
	s.mu.Unlock()
	if f != nil {
		s.hub.receive(c.link, f)
	}
}

// macOn finds the Mac at this address. Macs change their address, so silent ones are dropped.
// The hub calls notify with its lock held, so nothing here may call the hub while holding s.mu.
func (s *bleServer) macOn(from dbus.ObjectPath) *bleMac {
	s.mu.Lock()
	c := s.macs[from]
	s.mu.Unlock()
	if c != nil {
		return c
	}
	s.drop(time.Minute)
	c = &bleMac{mtu: 23, heard: time.Now()}
	c.link = s.hub.addLink("bt", func(f []byte) error { return s.notify(c, f) })
	s.mu.Lock()
	s.macs[from] = c
	s.mu.Unlock()
	return c
}

func (s *bleServer) drop(silent time.Duration) {
	var old []*link
	s.mu.Lock()
	for p, c := range s.macs {
		if time.Since(c.heard) >= silent {
			old = append(old, c.link)
			delete(s.macs, p)
		}
	}
	s.mu.Unlock()
	for _, l := range old {
		s.hub.removeLink(l)
	}
}

type txChar struct{}

func (txChar) StartNotify() *dbus.Error { return nil }
func (txChar) StopNotify() *dbus.Error  { return nil }

func (s *bleServer) notify(c *bleMac, f []byte) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.conn == nil {
		return errors.New("bluetooth is down")
	}
	for _, p := range split(f, min(c.mtu-3, 180)) {
		err := s.conn.Emit(txPath, ifProps+".PropertiesChanged", ifChar,
			map[string]dbus.Variant{"Value": dbus.MakeVariant(p)}, []string{})
		if err != nil {
			return err
		}
	}
	return nil
}

func (s *bleServer) run(lost <-chan struct{}) error {
	conn, err := dbus.ConnectSystemBus(dbus.WithIncomingInterceptor(s.took))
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
	export(rxChar{}, rxPath, ifChar)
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
	s.drop(0)
	s.mu.Lock()
	s.conn = conn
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
			// This controller can keep a stale advertisement after a link drops, and may stop
			// announcing once a Mac is connected, when another one still has to find it.
			_ = hci.Call("org.bluez.LEAdvertisingManager1.UnregisterAdvertisement", 0, advPath).Err
			if err := register(); err != nil {
				return err
			}
		}
	}
}

func serveBLE(h *hub) {
	s := &bleServer{hub: h, macs: map[dbus.ObjectPath]*bleMac{}}
	lost := make(chan struct{}, 1)
	again := func(n string) {
		if n == "bt" {
			select {
			case lost <- struct{}{}:
			default:
			}
		}
	}
	h.mu.Lock()
	h.onLost, h.onLive = again, again
	h.mu.Unlock()
	for {
		log.Printf("bluetooth: %v; retrying", s.run(lost))
		time.Sleep(3 * time.Second)
	}
}
