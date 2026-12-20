#!/bin/sh
# Builds a .deb without fakeroot (useful in sandboxes / CI where libfakeroot cannot run).
# Normal route: `make package`.
#
#   tools/package.sh [variant]
#
#   universal (default)  armv6 + armv7 + arm64 in one fat binary; installs on every supported device
#                        (iPod touch 2G - 7G, iPhone 3GS ... and newer). The postinst enables the background
#                        service only on devices that cannot multitask.
#   armv6                iPod touch 2G only (iOS 4.2.1): smallest armv6 build, includes the tempod service.
#   armv7                iPod touch 3G / 4G / 5G (iOS 5 - 9): armv7 only, no tempod service (not needed there).
#   arm64                64-bit devices only (iPod touch 6G / 7G, iPhone 5s ... SE, iOS 7 - 15): no tempod service.
#   ipa                  the same arm64 build as an .ipa for TrollStore (packages/Cadenza_<version>_arm64.ipa).
#   armv6-marco          standalone unofficial iPod touch 2G preview with its own playback service.
#   armv6-test           standalone remote-only TEST app (iPod touch 2G): TempoTest.app, its own bundle id /
#                        data dir, no tempod, no launchd plist. Co-exists with the original Cadenza 1.7.1.
#   rootless             the same arm64 build for rootless jailbreaks (Dopamine, palera1n rootless): files under
#                        /var/jb, Architecture iphoneos-arm64, rootless postinst/prerm (tools/rootless).
#
# Output: packages/com.ios4music.tempo_<version>_iphoneos-arm[_armv6|_armv7].deb
set -e
cd "$(dirname "$0")/.."
export THEOS="${THEOS:-$HOME/theos}"

VARIANT="${1:-universal}"
ROOTLESS=0
IPA=0
TESTMODE=0
PREVIEW=0
case "$VARIANT" in
    universal|all)              ARCHS_="armv6 armv7 arm64"; SUFFIX=""; WANT="armv6,armv7,arm64"; SERVICE=1 ;;
    armv6|ipod2g|ipod2)         ARCHS_="armv6";       SUFFIX="_armv6";  WANT="armv6";       SERVICE=1 ;;
    armv7|ipod3|ipod4|ipod5)    ARCHS_="armv7";       SUFFIX="_armv7";  WANT="armv7";       SERVICE=0 ;;
    arm64|ipod6|ipod7|iphone)   ARCHS_="arm64";       SUFFIX="_arm64";  WANT="arm64";       SERVICE=0 ;;
    armv6-marco)             ARCHS_="armv6";       SUFFIX="_armv6";  WANT="armv6";        SERVICE=1; PREVIEW=1 ;;
    armv6-test|test|ipod2g-test)ARCHS_="armv6";       SUFFIX="";        WANT="armv6";       SERVICE=0; TESTMODE=1 ;;
    rootless|dopamine)          ARCHS_="arm64";       SUFFIX="";        WANT="arm64";       SERVICE=0; ROOTLESS=1 ;;
    ipa|trollstore)             ARCHS_="arm64";       SUFFIX="";        WANT="arm64";       SERVICE=0; IPA=1 ;;
    *) echo "usage: $0 [universal|armv6|armv7|arm64|armv6-test|armv6-marco|rootless|ipa]" >&2; exit 2 ;;
esac
TEST_MAKE=""
if [ "$TESTMODE" = 1 ]; then TEST_MAKE="TEST_BUILD=1"; fi
if [ "$PREVIEW" = 1 ]; then TEST_MAKE="STANDALONE_PREVIEW=1"; fi

rm -rf .theos                                  # never reuse binaries built for another variant
# Stages .theos/_ (the final fakeroot step may fail; that's fine). Theos' own .deb goes to a scratch dir
# so a failed fakeroot step can never leave a stub in packages/.
make ARCHS="$ARCHS_" $TEST_MAKE THEOS_PACKAGE_DIR="$PWD/.theos/pkg-scratch" package >/dev/null 2>&1 || true
[ -f .theos/_/DEBIAN/control ] || { echo "staging failed - run 'make ARCHS=\"$ARCHS_\" $TEST_MAKE' to see why" >&2; exit 1; }

if [ "$SERVICE" = 0 ]; then
    rm -f .theos/_/usr/libexec/tempod .theos/_/Library/LaunchDaemons/com.ios4music.tempod.plist
    rmdir .theos/_/usr/libexec .theos/_/usr .theos/_/Library/LaunchDaemons .theos/_/Library 2>/dev/null || true
fi

APPDIR=.theos/_/Applications/Tempo.app
if [ "$TESTMODE" = 1 ]; then
    # TEST build: the app must be completely independent from the original.
    # APPLICATION_NAME=TempoTest normally makes Theos stage TempoTest.app;
    # handle both spellings so the result is deterministic.
    if [ -d .theos/_/Applications/TempoTest.app ]; then
        APPDIR=.theos/_/Applications/TempoTest.app
    elif [ -d .theos/_/Applications/Tempo.app ]; then
        mv .theos/_/Applications/Tempo.app .theos/_/Applications/TempoTest.app
        APPDIR=.theos/_/Applications/TempoTest.app
    fi
    # executable name
    if [ -f "$APPDIR/Tempo" ]; then mv "$APPDIR/Tempo" "$APPDIR/TempoTest"; fi
    # Bundle identity / display name / version inside the staged Info.plist
    PLIST="$APPDIR/Info.plist"
    sed -i -e 's#<string>com.ios4music.tempo</string>#<string>com.ios4music.tempo.test</string>#' \
           -e 's#<string>Cadenza</string>#<string>Cadenza Preview</string>#' \
           -e 's#<string>Tempo</string>#<string>TempoTest</string>#' \
           -e 's#<string>1\.7\.2</string>#<string>1.7.2-test.28+marco.preview.1</string>#g' "$PLIST"
    # CFBundleExecutable must match the renamed binary or iOS refuses to launch.
    grep -A1 CFBundleExecutable "$PLIST" | head -2
    # Debian package identity and version
    sed -i -e 's/^Package: .*/Package: com.ios4music.tempo.test/' \
           -e 's/^Version: .*/Version: 1.7.2-test.28+marco.preview.1/' \
           -e 's/^Name: .*/Name: Cadenza Preview/' \
           -e 's#^Maintainer: .*#Maintainer: marcopeng-sys#' \
           -e 's#^Homepage: .*#Homepage: https://github.com/marcopeng-sys/cadenza#' \
           -e 's#^Depends: .*#Depends: firmware (>= 4.2.1), com.ios4music.tempo (>= 1.7.1)#' \
           -e 's#^Icon: .*#Icon: file:///Applications/TempoTest.app/Icon@2x.png#' \
           -e 's/^Description: .*/Description: Unofficial ARMv6 preview. Requires an installed ARMv6 Cadenza with a working tempod./' \
           .theos/_/DEBIAN/control
    # Include third-party notices in the redistributed package.
    cp LICENSE "$APPDIR/LICENSE-Cadenza.txt"
    cp third_party/opus/COPYING "$APPDIR/LICENSE-Opus.txt"
    awk '/This software is available as a choice of the following licenses/ { notice=1 } notice { print }' third_party/dr_flac/dr_flac.h > "$APPDIR/LICENSE-dr_flac.txt"
    test -s "$APPDIR/LICENSE-dr_flac.txt"
    # Test-only maintainer scripts: uicache only, never touch the shared service.
    cp tools/test-postinst .theos/_/DEBIAN/postinst
    cp tools/test-prerm .theos/_/DEBIAN/prerm
    chmod 755 .theos/_/DEBIAN/postinst .theos/_/DEBIAN/prerm
fi

if [ "$PREVIEW" = 1 ]; then
    APPDIR=.theos/_/Applications/TempoMarco.app
    test -x "$APPDIR/TempoMarco"
    sed -i -e 's#<string>com.ios4music.tempo</string>#<string>com.marcopeng.cadenza-preview</string>#' \
           -e 's#<string>Cadenza</string>#<string>Cadenza Preview</string>#' \
           -e 's#<string>Tempo</string>#<string>TempoMarco</string>#' "$APPDIR/Info.plist"
    sed -i -e 's/^Package: .*/Package: com.marcopeng.cadenza-preview/' \
           -e 's/^Version: .*/Version: 1.7.2~marco.preview.1.3/' \
           -e 's/^Name: .*/Name: Cadenza Preview/' \
           -e 's#^Maintainer: .*#Maintainer: marcopeng-sys#' \
           -e 's#^Homepage: .*#Homepage: https://github.com/marcopeng-sys/cadenza#' \
           -e 's#^Depends: .*#Depends: firmware (>= 4.2.1)#' \
           -e 's#^Icon: .*#Icon: file:///Applications/TempoMarco.app/Icon@2x.png#' \
           -e 's/^Description: .*/Description: Unofficial standalone Cadenza preview for iPod touch 2G./' \
           .theos/_/DEBIAN/control
    mv .theos/_/usr/libexec/tempod .theos/_/usr/libexec/cadenza-marcod
    rm -f .theos/_/Library/LaunchDaemons/com.ios4music.tempod.plist
    install -m 644 tools/marco-preview/player.plist .theos/_/Library/LaunchDaemons/com.marcopeng.cadenza-preview.player.plist
    install -m 755 tools/marco-preview/postinst .theos/_/DEBIAN/postinst
    install -m 755 tools/marco-preview/prerm .theos/_/DEBIAN/prerm
    cp LICENSE "$APPDIR/LICENSE-Cadenza.txt"
    cp third_party/opus/COPYING "$APPDIR/LICENSE-Opus.txt"
    awk '/This software is available as a choice of the following licenses/ { notice=1 } notice { print }' third_party/dr_flac/dr_flac.h > "$APPDIR/LICENSE-dr_flac.txt"
    test -s "$APPDIR/LICENSE-dr_flac.txt"
fi

VERIFY_BIN="$APPDIR/Tempo"
if [ "$TESTMODE" = 1 ]; then VERIFY_BIN="$APPDIR/TempoTest"; fi
if [ "$PREVIEW" = 1 ]; then VERIFY_BIN="$APPDIR/TempoMarco"; fi
python3 tools/verify_binary.py "$VERIFY_BIN" "$WANT" >/dev/null \
    || { python3 tools/verify_binary.py "$VERIFY_BIN" "$WANT"; exit 1; }
if [ "$SERVICE" = 1 ]; then
    DAEMON=.theos/_/usr/libexec/tempod
    if [ "$PREVIEW" = 1 ]; then DAEMON=.theos/_/usr/libexec/cadenza-marcod; fi
    python3 tools/verify_binary.py "$DAEMON" "$WANT" >/dev/null \
        || { python3 tools/verify_binary.py "$DAEMON" "$WANT"; exit 1; }
fi

if [ "$IPA" = 1 ]; then
    # TrollStore: Payload/<app>, zipped. It installs the app itself and keeps the entitlements embedded in the signature.
    command -v zip >/dev/null || { echo "needs zip" >&2; exit 1; }
    VER=$(sed -n 's/^Version: //p' .theos/_/DEBIAN/control)
    rm -rf .theos/ipa && mkdir -p .theos/ipa/Payload packages
    cp -R .theos/_/Applications/Tempo.app .theos/ipa/Payload/Tempo.app
    OUT="$PWD/packages/Cadenza_${VER}_arm64.ipa"
    rm -f "$OUT"
    (cd .theos/ipa && zip -q -r -9 -X "$OUT" Payload)
    echo "built packages/$(basename "$OUT") ($(du -k "$OUT" | cut -f1) KB, slices: arm64, for TrollStore)"
    exit 0
fi

ARCH_FIELD=iphoneos-arm
if [ "$ROOTLESS" = 1 ]; then
    # rootless layout: dpkg on these jailbreaks installs everything below /var/jb
    mkdir -p .theos/_/var/jb
    mv .theos/_/Applications .theos/_/var/jb/Applications
    sed -i -e 's/^Architecture: .*/Architecture: iphoneos-arm64/' -e 's#file:///Applications/#file:///var/jb/Applications/#' .theos/_/DEBIAN/control
    cp tools/rootless/postinst tools/rootless/prerm .theos/_/DEBIAN/
    chmod 755 .theos/_/DEBIAN/postinst .theos/_/DEBIAN/prerm
    ARCH_FIELD=iphoneos-arm64
fi

mkdir -p packages
VER=$(sed -n 's/^Version: //p' .theos/_/DEBIAN/control)
PKG=$(sed -n 's/^Package: //p' .theos/_/DEBIAN/control)
OUT="packages/${PKG}_${VER}_${ARCH_FIELD}${SUFFIX}.deb"
rm -f "$OUT"
dpkg-deb --root-owner-group -Zgzip -b .theos/_ "$OUT" >/dev/null
echo "built $OUT ($(du -k "$OUT" | cut -f1) KB, slices: $WANT, service: $([ "$SERVICE" = 1 ] && echo included || echo none))"
