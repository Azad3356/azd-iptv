#import "GeneratedPluginRegistrant.h"

// vpn/build.sh ios -> ios/AzdVpn/libazdvpn.a (Go, wireguard-go)
char *AzdVpnStart(char *conf);
char *AzdVpnStatus(void);
void AzdVpnStop(void);
void AzdVpnBump(void);
void AzdVpnFree(char *p);
