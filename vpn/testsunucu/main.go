// Yalniz sinama icin: ikinci WireGuard ucu. Tunelin icindeki 10.9.0.1:PORT adresini bu makinedeki 127.0.0.1:PORT'a tasir.
//
//	go run ./testsunucu 9100 /tmp/istemci.conf
package main

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"fmt"
	"io"
	"net"
	"net/netip"
	"os"

	"golang.org/x/crypto/curve25519"
	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun/netstack"
)

func must(err error) {
	if err != nil {
		panic(err)
	}
}
func pair() (k, p []byte) {
	k = make([]byte, 32)
	_, err := rand.Read(k)
	must(err)
	k[0] &= 248
	k[31] = k[31]&127 | 64
	p, err = curve25519.X25519(k, curve25519.Basepoint)
	must(err)
	return
}
func main() {
	port := os.Args[1]
	sk, sp := pair()
	ck, cp := pair()
	u, err := net.ListenPacket("udp", "127.0.0.1:0")
	must(err)
	wg := u.LocalAddr().(*net.UDPAddr).Port
	u.Close()
	tun, tnet, err := netstack.CreateNetTUN([]netip.Addr{netip.MustParseAddr("10.9.0.1")}, nil, 1420)
	must(err)
	dev := device.NewDevice(tun, conn.NewDefaultBind(), device.NewLogger(device.LogLevelError, "sunucu "))
	must(dev.IpcSet(fmt.Sprintf("private_key=%s\nlisten_port=%d\npublic_key=%s\nallowed_ip=10.9.0.2/32\n", hex.EncodeToString(sk), wg, hex.EncodeToString(cp))))
	must(dev.Up())
	var n int
	fmt.Sscan(port, &n)
	l, err := tnet.ListenTCP(&net.TCPAddr{Port: n})
	must(err)
	b := base64.StdEncoding.EncodeToString
	must(os.WriteFile(os.Args[2], []byte(fmt.Sprintf("[Interface]\nPrivateKey = %s\nAddress = 10.9.0.2/32\nDNS = 10.9.0.1\n\n[Peer]\nPublicKey = %s\nAllowedIPs = 0.0.0.0/0\nEndpoint = 127.0.0.1:%d\n", b(ck), b(sp), wg)), 0o600))
	for {
		c, err := l.Accept()
		must(err)
		go func() {
			defer c.Close()
			d, err := net.Dial("tcp", "127.0.0.1:"+port)
			if err != nil {
				return
			}
			defer d.Close()
			go func() { io.Copy(d, c); d.Close() }()
			io.Copy(c, d)
		}()
	}
}
