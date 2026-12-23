package main

import (
	"bufio"
	"context"
	"errors"
	"io"
	"net"
	"net/http"
	"strconv"
	"strings"
	"time"

	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun/netstack"
)

// Tunnel: uygulamanin icinde calisan WireGuard + yalniz bu cihaza acik (127.0.0.1) HTTP vekili.
// Sistem VPN'i degildir; ayricalik istemez ve yalniz bu uygulamanin trafigini tasir.
type Tunnel struct {
	dev  *device.Device
	ln   net.Listener
	srv  *http.Server
	Port int
	dial func(ctx context.Context, network, addr string) (net.Conn, error)
}

func Open(text string) (*Tunnel, error) {
	c, err := ParseConf(text)
	if err != nil {
		return nil, err
	}
	u, err := c.uapi()
	if err != nil {
		return nil, err
	}
	tun, tnet, err := netstack.CreateNetTUN(c.Addrs, c.DNS, c.MTU)
	if err != nil {
		return nil, errors.New("Tünel oluşturulamadı: " + err.Error())
	}
	dev := device.NewDevice(tun, conn.NewDefaultBind(), device.NewLogger(device.LogLevelSilent, ""))
	if err = dev.IpcSet(u); err == nil {
		err = dev.Up()
	}
	if err != nil {
		dev.Close()
		return nil, errors.New("WireGuard başlatılamadı: " + err.Error())
	}
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		dev.Close()
		return nil, errors.New("Yerel bağlantı noktası açılamadı: " + err.Error())
	}
	t := &Tunnel{dev: dev, ln: ln, Port: ln.Addr().(*net.TCPAddr).Port, dial: tnet.DialContext}
	t.srv = &http.Server{Handler: t.handler(), ReadHeaderTimeout: 20 * time.Second}
	go t.srv.Serve(ln)
	return t, nil
}

func (t *Tunnel) Close() { t.srv.Close(); t.dev.Close() }

// Status: son el sikisma (epoch sn), alinan ve gonderilen bayt.
func (t *Tunnel) Status() (hs, rx, tx int64) {
	s, err := t.dev.IpcGet()
	if err != nil {
		return
	}
	sc := bufio.NewScanner(strings.NewReader(s))
	for sc.Scan() {
		k, v, _ := strings.Cut(sc.Text(), "=")
		n, _ := strconv.ParseInt(v, 10, 64)
		switch k {
		case "last_handshake_time_sec":
			hs = max(hs, n)
		case "rx_bytes":
			rx += n
		case "tx_bytes":
			tx += n
		}
	}
	return
}

func (t *Tunnel) handler() http.Handler {
	tr := &http.Transport{Proxy: nil, DialContext: t.dial, DisableCompression: true, MaxIdleConnsPerHost: 8, IdleConnTimeout: 60 * time.Second, ResponseHeaderTimeout: 30 * time.Second}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodConnect {
			t.connect(w, r)
			return
		}
		if !r.URL.IsAbs() {
			http.Error(w, "vekil istegi degil", http.StatusBadRequest)
			return
		}
		q := r.Clone(r.Context())
		q.RequestURI = ""
		for _, h := range []string{"Proxy-Connection", "Proxy-Authorization", "Connection", "Keep-Alive", "Te", "Trailer", "Upgrade"} {
			q.Header.Del(h)
		}
		if _, ok := q.Header["User-Agent"]; !ok {
			q.Header.Set("User-Agent", "") // Go'nun kendi kimligini eklemesini onler
		}
		res, err := tr.RoundTrip(q)
		if err != nil {
			http.Error(w, "VPN: "+err.Error(), http.StatusBadGateway)
			return
		}
		defer res.Body.Close()
		for k, v := range res.Header {
			if k != "Connection" && k != "Keep-Alive" && k != "Transfer-Encoding" {
				w.Header()[k] = v
			}
		}
		w.WriteHeader(res.StatusCode)
		f, _ := w.(http.Flusher)
		b := make([]byte, 64<<10)
		for {
			n, e := res.Body.Read(b)
			if n > 0 {
				if _, we := w.Write(b[:n]); we != nil {
					return
				}
				if f != nil {
					f.Flush() // canli yayin beklemeden aksin
				}
			}
			if e == io.EOF {
				return
			}
			if e != nil {
				panic(http.ErrAbortHandler) // yarim kalan govdeyi "tamam" gibi gosterme
			}
		}
	})
}

func (t *Tunnel) connect(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
	up, err := t.dial(ctx, "tcp", r.Host)
	cancel()
	if err != nil {
		http.Error(w, "VPN: "+err.Error(), http.StatusBadGateway)
		return
	}
	defer up.Close()
	h, ok := w.(http.Hijacker)
	if !ok {
		http.Error(w, "desteklenmiyor", http.StatusInternalServerError)
		return
	}
	c, rw, err := h.Hijack()
	if err != nil {
		return
	}
	defer c.Close()
	if _, err = c.Write([]byte("HTTP/1.1 200 Connection established\r\n\r\n")); err != nil {
		return
	}
	done := make(chan struct{}, 2)
	go func() { io.Copy(up, rw); done <- struct{}{} }()
	go func() { io.Copy(c, up); done <- struct{}{} }()
	<-done
}
