package main

import (
	"context"
	"crypto/tls"
	"encoding/base64"
	"encoding/hex"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"strings"
	"testing"
	"time"

	"golang.org/x/crypto/curve25519"
	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun/netstack"
)

func pair(seed byte) (priv, pub string, phex, pubhex string) {
	k := make([]byte, 32)
	for i := range k {
		k[i] = seed + byte(i)
	}
	k[0] &= 248
	k[31] = k[31]&127 | 64
	p, _ := curve25519.X25519(k, curve25519.Basepoint)
	e := base64.StdEncoding.EncodeToString
	return e(k), e(p), hex.EncodeToString(k), hex.EncodeToString(p)
}

func freeUDP(t *testing.T) int {
	c, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	return c.LocalAddr().(*net.UDPAddr).Port
}

// Gercek bir ikinci WireGuard ucu kurar; web sunucusu yalniz tunelin icindedir (10.9.0.1).
func setup(t *testing.T) (conf string) {
	cPriv, _, _, cPubH := pair(3)
	_, sPub, sPrivH, _ := pair(90)
	port := freeUDP(t)
	tun, tnet, err := netstack.CreateNetTUN([]netip.Addr{netip.MustParseAddr("10.9.0.1")}, nil, 1420)
	if err != nil {
		t.Fatal(err)
	}
	dev := device.NewDevice(tun, conn.NewDefaultBind(), device.NewLogger(device.LogLevelError, "sunucu "))
	if err = dev.IpcSet(fmt.Sprintf("private_key=%s\nlisten_port=%d\npublic_key=%s\nallowed_ip=10.9.0.2/32\n", sPrivH, port, cPubH)); err != nil {
		t.Fatal(err)
	}
	if err = dev.Up(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(dev.Close)
	mux := http.NewServeMux()
	mux.HandleFunc("/kim", func(w http.ResponseWriter, r *http.Request) {
		h, _, _ := net.SplitHostPort(r.RemoteAddr)
		fmt.Fprintf(w, "%s|%s|%s|%s", h, r.UserAgent(), r.Header.Get("Range"), r.Header.Get("Proxy-Connection"))
	})
	mux.HandleFunc("/buyuk", func(w http.ResponseWriter, r *http.Request) {
		b := make([]byte, 1<<20)
		for i := 0; i < 40; i++ {
			w.Write(b)
		}
	})
	mux.HandleFunc("/yarim", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Length", "1000")
		w.Write([]byte("yarim"))
		w.(http.Flusher).Flush()
		panic(http.ErrAbortHandler)
	})
	l, err := tnet.ListenTCP(&net.TCPAddr{Port: 80})
	if err != nil {
		t.Fatal(err)
	}
	go http.Serve(l, mux)
	ts := httptest.NewUnstartedServer(mux)
	ts.StartTLS()
	l2, err := tnet.ListenTCP(&net.TCPAddr{Port: 443})
	if err != nil {
		t.Fatal(err)
	}
	go (&http.Server{Handler: mux, TLSConfig: ts.TLS}).ServeTLS(l2, "", "")
	t.Cleanup(ts.Close)
	return fmt.Sprintf("[Interface]\nPrivateKey = %s\nAddress = 10.9.0.2/32, fd00::2/128\nDNS = 10.9.0.1, ornek.local\n\n[Peer] # sunucu\nPublicKey = %s\nAllowedIPs = 0.0.0.0/0, ::/0\nEndpoint = 127.0.0.1:%d\n", cPriv, sPub, port)
}

func client(p int) *http.Client {
	u, _ := url.Parse(fmt.Sprintf("http://127.0.0.1:%d", p))
	return &http.Client{Timeout: 20 * time.Second, Transport: &http.Transport{Proxy: func(*http.Request) (*url.URL, error) { return u, nil }, TLSClientConfig: &tls.Config{InsecureSkipVerify: true}}} // yalniz test sertifikasi
}

func TestTunel(t *testing.T) {
	tn, err := Open(setup(t))
	if err != nil {
		t.Fatal(err)
	}
	defer tn.Close()
	c := client(tn.Port)
	for _, u := range []string{"http://10.9.0.1/kim", "https://10.9.0.1/kim"} {
		q, _ := http.NewRequest("GET", u, nil)
		q.Header.Set("User-Agent", "Oynatici/1")
		q.Header.Set("Range", "bytes=0-")
		r, err := c.Do(q)
		if err != nil {
			t.Fatal(u, err)
		}
		b, _ := io.ReadAll(r.Body)
		r.Body.Close()
		if string(b) != "10.9.0.2|Oynatici/1|bytes=0-|" {
			t.Errorf("%s: %q", u, b)
		}
	}
	t0 := time.Now()
	r, err := c.Get("http://10.9.0.1/buyuk")
	if err != nil {
		t.Fatal(err)
	}
	n, err := io.Copy(io.Discard, r.Body)
	if n != 40<<20 || err != nil {
		t.Errorf("buyuk: %d %v", n, err)
	}
	t.Logf("tunel hizi: %.0f Mbps", float64(n)*8/1e6/time.Since(t0).Seconds())
	if r, err = c.Get("http://10.9.0.1/yarim"); err == nil {
		if _, err = io.ReadAll(r.Body); err == nil {
			t.Error("yarim govde hatasiz bitti")
		}
	}
	hs, rx, _ := tn.Status()
	if time.Now().Unix()-hs > 30 || rx < 40<<20 {
		t.Errorf("durum: el sikisma=%d rx=%d", hs, rx)
	}
}

// Tunelin disindaki bir adrese dogrudan (tunelsiz) gidilmedigini dogrular.
func TestSizinti(t *testing.T) {
	hit := false
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { hit = true }))
	defer s.Close()
	tn, err := Open(setup(t))
	if err != nil {
		t.Fatal(err)
	}
	defer tn.Close()
	c := client(tn.Port)
	c.Timeout = 3 * time.Second
	if r, err := c.Get(strings.Replace(s.URL, "127.0.0.1", "localhost", 1)); err == nil && r.StatusCode < 500 {
		t.Error("istek tunel disina cikti", r.StatusCode)
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	if _, err := tn.dial(ctx, "tcp", s.Listener.Addr().String()); err == nil {
		t.Error("yerel sunucuya tunelden ulasildi")
	}
	if hit {
		t.Error("yerel sunucuya istek geldi")
	}
}

func TestConf(t *testing.T) {
	ok := setup(t)
	if c, err := ParseConf(ok); err != nil || len(c.DNS) != 1 || len(c.Addrs) != 2 {
		t.Fatal(err)
	}
	for in, want := range map[string]string{
		"merhaba": "PrivateKey yok", strings.Replace(ok, "PrivateKey = ", "PrivateKey = x", 1): "privatekey satırı",
		strings.Split(ok, "[Peer]")[0]: "[Peer] bölümü yok", strings.Replace(ok, "Endpoint", "Baska", 1): "Endpoint",
		strings.Replace(ok, "[Interface]", "[Interface]\nJc = 4", 1): "AmneziaWG",
	} {
		if _, err := ParseConf(in); err == nil || !strings.Contains(err.Error(), want) {
			t.Errorf("beklenen %q, gelen %v", want, err)
		}
	}
}
