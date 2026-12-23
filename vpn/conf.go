package main

import (
	"bufio"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"strconv"
	"strings"
)

// Config, bir WireGuard .conf dosyasinin kullandigimiz alanlari.
type Config struct {
	Addrs, DNS []netip.Addr
	MTU        int
	private    string
	listen     int
	peers      []peer
}
type peer struct {
	public, psk, endpoint string
	keep                  int
	allowed               []string
}

func key(s string) (string, error) {
	b, err := base64.StdEncoding.DecodeString(s)
	if err != nil || len(b) != 32 {
		return "", errors.New("anahtar bozuk")
	}
	return hex.EncodeToString(b), nil
}

// ParseConf metni denetler; hatalar kullaniciya gosterildigi icin Turkce ve satira ozeldir.
func ParseConf(text string) (*Config, error) {
	c := &Config{MTU: 1420}
	sec := ""
	sc := bufio.NewScanner(strings.NewReader(strings.TrimPrefix(text, "\ufeff")))
	for sc.Scan() {
		l := strings.TrimSpace(sc.Text())
		if i := strings.IndexAny(l, "#;"); i >= 0 {
			l = strings.TrimSpace(l[:i])
		}
		if l == "" {
			continue
		}
		if strings.HasPrefix(l, "[") {
			sec = strings.ToLower(strings.Trim(l, "[] "))
			if sec == "peer" {
				c.peers = append(c.peers, peer{})
			}
			continue
		}
		k, v, ok := strings.Cut(l, "=")
		if !ok {
			continue
		}
		k, v = strings.ToLower(strings.TrimSpace(k)), strings.TrimSpace(v)
		var err error
		switch sec {
		case "interface":
			switch k {
			case "privatekey":
				c.private, err = key(v)
			case "address":
				for _, a := range strings.Split(v, ",") {
					a = strings.TrimSpace(a)
					if p, e := netip.ParsePrefix(a); e == nil {
						c.Addrs = append(c.Addrs, p.Addr())
					} else if p, e := netip.ParseAddr(a); e == nil {
						c.Addrs = append(c.Addrs, p)
					} else if a != "" {
						err = errors.New("adres anlaşılamadı")
					}
				}
			case "dns":
				for _, a := range strings.Split(v, ",") { // DNS satirinda arama alanlari da olabilir: IP olmayanlari gec
					if p, e := netip.ParseAddr(strings.TrimSpace(a)); e == nil {
						c.DNS = append(c.DNS, p)
					}
				}
			case "mtu":
				if n, e := strconv.Atoi(v); e == nil && n >= 576 && n <= 9000 {
					c.MTU = n
				}
			case "listenport":
				c.listen, _ = strconv.Atoi(v)
			case "jc", "jmin", "jmax", "s1", "s2", "h1", "h2", "h3", "h4":
				return nil, errors.New("Bu bir AmneziaWG dosyası; standart WireGuard dosyası gerekiyor.")
			}
		case "peer":
			p := &c.peers[len(c.peers)-1]
			switch k {
			case "publickey":
				p.public, err = key(v)
			case "presharedkey":
				p.psk, err = key(v)
			case "endpoint":
				p.endpoint = v
			case "persistentkeepalive":
				p.keep, _ = strconv.Atoi(v)
			case "allowedips":
				for _, a := range strings.Split(v, ",") {
					a = strings.TrimSpace(a)
					if x, e := netip.ParseAddr(a); e == nil {
						a = netip.PrefixFrom(x, x.BitLen()).String()
					} else if _, e := netip.ParsePrefix(a); e != nil {
						continue
					}
					p.allowed = append(p.allowed, a)
				}
			}
		}
		if err != nil {
			return nil, fmt.Errorf("%s satırı hatalı: %v.", k, err)
		}
	}
	switch {
	case c.private == "":
		return nil, errors.New("Dosyada PrivateKey yok. Bu bir WireGuard .conf dosyası olmayabilir.")
	case len(c.Addrs) == 0:
		return nil, errors.New("Dosyada Address satırı yok.")
	case len(c.peers) == 0:
		return nil, errors.New("Dosyada [Peer] bölümü yok.")
	}
	ep := false
	for _, p := range c.peers {
		if p.public == "" {
			return nil, errors.New("[Peer] bölümünde PublicKey yok.")
		}
		ep = ep || p.endpoint != ""
	}
	if !ep {
		return nil, errors.New("[Peer] bölümünde Endpoint (sunucu adresi) yok.")
	}
	if len(c.DNS) == 0 {
		c.DNS = []netip.Addr{netip.MustParseAddr("1.1.1.1"), netip.MustParseAddr("9.9.9.9")} // tunelin icinden sorulur
	}
	return c, nil
}

// uapi, wireguard-go'nun bekledigi ayar metni. Sunucu adi burada (tunel kurulmadan once) cozulur.
func (c *Config) uapi() (string, error) {
	var b strings.Builder
	fmt.Fprintf(&b, "private_key=%s\n", c.private)
	if c.listen > 0 {
		fmt.Fprintf(&b, "listen_port=%d\n", c.listen)
	}
	b.WriteString("replace_peers=true\n")
	for _, p := range c.peers {
		fmt.Fprintf(&b, "public_key=%s\n", p.public)
		if p.psk != "" {
			fmt.Fprintf(&b, "preshared_key=%s\n", p.psk)
		}
		if p.endpoint != "" {
			a, err := net.ResolveUDPAddr("udp", p.endpoint)
			if err != nil {
				return "", errors.New("VPN sunucusunun adresi çözülemedi. İnternet bağlantını kontrol et.")
			}
			ip, _ := netip.AddrFromSlice(a.IP)
			fmt.Fprintf(&b, "endpoint=%s\n", netip.AddrPortFrom(ip.Unmap(), uint16(a.Port)))
		}
		if p.keep <= 0 {
			p.keep = 25 // NAT arkasindaki telefonda tuneli acik tutar
		}
		fmt.Fprintf(&b, "persistent_keepalive_interval=%d\nreplace_allowed_ips=true\n", p.keep)
		if len(p.allowed) == 0 {
			p.allowed = []string{"0.0.0.0/0", "::/0"}
		}
		for _, a := range p.allowed {
			fmt.Fprintf(&b, "allowed_ip=%s\n", a)
		}
	}
	return b.String(), nil
}
