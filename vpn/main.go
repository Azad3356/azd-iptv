// AZD IPTV'nin uygulama ici VPN'i. Android ve Linux'ta .so, iOS'ta .a olarak derlenir (bkz. build.sh).
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"encoding/json"
	"sync"
	"unsafe"
)

var (
	mu  sync.Mutex
	cur *Tunnel
)

func out(v any) *C.char { b, _ := json.Marshal(v); return C.CString(string(b)) }

//export AzdVpnStart
func AzdVpnStart(conf *C.char) *C.char {
	mu.Lock()
	defer mu.Unlock()
	if cur != nil {
		cur.Close()
		cur = nil
	}
	t, err := Open(C.GoString(conf))
	if err != nil {
		return out(map[string]any{"error": err.Error()})
	}
	cur = t
	return out(map[string]any{"port": t.Port})
}

//export AzdVpnStop
func AzdVpnStop() {
	mu.Lock()
	defer mu.Unlock()
	if cur != nil {
		cur.Close()
		cur = nil
	}
}

//export AzdVpnStatus
func AzdVpnStatus() *C.char {
	mu.Lock()
	defer mu.Unlock()
	if cur == nil {
		return out(map[string]any{"up": false})
	}
	hs, rx, tx := cur.Status()
	return out(map[string]any{"up": true, "port": cur.Port, "handshake": hs, "rx": rx, "tx": tx})
}

// AzdVpnBump: ag degisince ya da uygulama askidan donunce soketleri tazeler.
//
//export AzdVpnBump
func AzdVpnBump() {
	mu.Lock()
	defer mu.Unlock()
	if cur != nil {
		cur.dev.BindUpdate()
		cur.dev.SendKeepalivesToPeersWithCurrentKeypair()
	}
}

//export AzdVpnFree
func AzdVpnFree(p *C.char) { C.free(unsafe.Pointer(p)) }

func main() {}
