#!/usr/bin/env bash
# Uygulama ici VPN kitapligini derler:  vpn/build.sh linux | android [abi...] | ios | iossim
set -euo pipefail
cd "$(dirname "$0")"; root=$PWD/..
export CGO_ENABLED=1
flags=(-trimpath -ldflags "-s -w")
case "${1:-}" in
  linux) mkdir -p out/linux; go build "${flags[@]}" -buildmode=c-shared -o out/linux/libazdvpn.so . ;;
  android)
    shift; sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:?ANDROID_HOME tanimli degil}}
    ndk=${ANDROID_NDK_HOME:-$(ls -d "$sdk"/ndk/* | sort -V | tail -1)}; bin=$(ls -d "$ndk"/toolchains/llvm/prebuilt/*/bin)
    for abi in "${@:-armeabi-v7a arm64-v8a}"; do for a in $abi; do
      case $a in
        armeabi-v7a) e=(GOARCH=arm GOARM=7); cc=armv7a-linux-androideabi24-clang ;;
        arm64-v8a) e=(GOARCH=arm64); cc=aarch64-linux-android24-clang ;;
        x86_64) e=(GOARCH=amd64); cc=x86_64-linux-android24-clang ;;
      esac
      d=$root/android/app/src/main/jniLibs/$a; mkdir -p "$d"
      env GOOS=android "${e[@]}" CC="$bin/$cc" go build -trimpath -ldflags "-s -w -extldflags '-Wl,-z,max-page-size=16384 -Wl,-soname,libazdvpn.so'" -buildmode=c-shared -o "$d/libazdvpn.so" .
      rm -f "$d/libazdvpn.h"; ls -l "$d/libazdvpn.so"
    done; done ;;
  ios|iossim)
    if [ "$1" = ios ]; then s=iphoneos; arch=arm64; go=arm64; min=-miphoneos-version-min=15.0
    else s=iphonesimulator; arch=$(uname -m); go=$([ "$arch" = arm64 ] && echo arm64 || echo amd64); min=-mios-simulator-version-min=15.0; fi
    sdk=$(xcrun --sdk $s --show-sdk-path); f="-isysroot $sdk $min -arch $arch"; mkdir -p "$root/ios/AzdVpn"
    env GOOS=ios GOARCH=$go CC="$(xcrun --sdk $s --find clang)" CGO_CFLAGS="$f" CGO_LDFLAGS="$f" go build "${flags[@]}" -buildmode=c-archive -o "$root/ios/AzdVpn/libazdvpn.a" .
    ls -l "$root/ios/AzdVpn" ;;
  *) echo "kullanim: $0 linux | android [abi...] | ios | iossim" >&2; exit 1 ;;
esac
