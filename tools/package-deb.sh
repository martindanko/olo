#!/bin/bash
# Package an Olo build as a .deb for Debian, Ubuntu and Linux Mint.
#
#   tools/package-deb.sh LIBINPUT_STAGE [OUT_DIR]
#
# OUT_DIR is dist/deb in this tree unless given (dist/ is ignored by git).
#
# Takes the release build in target/release as it is (build it first:
# see "Building on Debian and Mint" in docs/HACKING.md) and lays it out
# as tools/install-session.sh does, with /usr as the prefix: programs in
# /usr/bin, their data in /usr/share/olo (each program finds it beside
# its own bin), the login screen's entry in
# /usr/share/wayland-sessions and the udev rules in /usr/lib/udev/rules.d.
#
# LIBINPUT_STAGE is a DESTDIR holding libinput 1.30 built with the
# prefix /usr/lib/olo (Debian 13 and Ubuntu 24.04 have older ones);
# olo-app-server is linked with RUNPATH /usr/lib/olo/lib to find it, and
# the package ships it there, beside the system's own libinput.
#
# The plain `op`, `pbcopy` and `pbpaste` links install-session.sh makes
# are left out: a package must not take names another may own. Upgrades
# come from a new package (Deskbar's in-place upgrade can't write /usr).
set -euo pipefail
cd "$(dirname "$0")/.."
STAGE=${1:?usage: tools/package-deb.sh LIBINPUT_STAGE [OUT_DIR]}
OUT=${2:-$PWD/dist/deb}
LIBINPUT=$STAGE/usr/lib/olo/lib
[ -e "$LIBINPUT/libinput.so.10" ] || { echo "no libinput.so.10 in $LIBINPUT" >&2; exit 1; }
[ -x target/release/olo-app-server ] || { echo "no release build in target/release" >&2; exit 1; }
readelf -d target/release/olo-app-server | grep -q 'RUNPATH.*\[/usr/lib/olo/lib\]' \
    || { echo "olo-app-server isn't linked with RUNPATH /usr/lib/olo/lib (docs/HACKING.md, \"Building on Debian and Mint\")" >&2; exit 1; }

VERSION=$(sed -n '/^\[workspace.package\]/,/^\[/s/^version = "\(.*\)"/\1/p' Cargo.toml | head -1)
# (The commit's date and time before its hash, so a later commit is a
# newer version to dpkg: hashes compared as text are in no order.)
VERSION=${VERSION:-0.0.0}+git$(TZ=UTC git log -1 --format=%cd --date=format-local:%Y%m%d%H%M).$(git rev-parse --short HEAD)
# Built from changes not committed yet: a later build is a newer version.
git diff --quiet HEAD || VERSION=$VERSION.local$(date +%Y%m%d%H%M)
ARCH=$(dpkg --print-architecture)
ROOT=$OUT/root
rm -rf "$ROOT" && mkdir -p "$ROOT/DEBIAN" "$ROOT/usr/bin" "$ROOT/usr/share/olo" "$ROOT/usr/lib/olo"

# The programs, as install-session.sh picks them.
RETIRED="olo-suggestions olo-smart-tile"
for b in target/release/olo-*; do
    [ -x "$b" ] && [ -f "$b" ] || continue
    name=$(basename "$b")
    case "$name" in *.*) continue ;; esac
    case " $RETIRED " in *" $name "*) continue ;; esac
    install -m 755 "$b" "$ROOT/usr/bin/$name"
done
# Without their debug info (the release profile keeps it: ~140 MB a
# program), in parallel; the build in target/release keeps it.
find "$ROOT/usr/bin" -type f -print0 | xargs -0 -P "$(nproc)" -n 4 strip --strip-debug

# Their data.
cp -r data/brand data/face data/fonts data/ocr data/words "$ROOT/usr/share/olo/"
mkdir -p "$ROOT/usr/share/olo/icons" && cp -r data/icons/svg "$ROOT/usr/share/olo/icons/"
for theme in data/themes/*/; do
    theme=${theme%/}
    mkdir -p "$ROOT/usr/share/olo/themes/${theme##*/}"
    cp -r "$theme/icons" "$ROOT/usr/share/olo/themes/${theme##*/}/"
done
# The wallpapers (1.6 GB) go in a package of their own, olo-wallpapers,
# below: they rarely change, and with them the one package was over the
# 2 GiB a GitHub release can hold in a file.

# Face unlock's PAM module, which Preferences ▸ Security installs into
# this system's PAM folder (olo-faced install): kept in lib/olo, out of
# /usr/bin, where Preferences looks for it.
install -m 644 target/release/libpam_olo_face.so "$ROOT/usr/lib/olo/libpam_olo_face.so"
strip --strip-debug "$ROOT/usr/lib/olo/libpam_olo_face.so"

# The bundled libinput: the library, its quirks and its plugin folder.
cp -a "$LIBINPUT" "$ROOT/usr/lib/olo/"
rm -rf "$ROOT/usr/lib/olo/lib/pkgconfig" "$ROOT/usr/lib/olo/lib/libinput.so"
[ -d "$STAGE/usr/lib/olo/share/libinput" ] && mkdir -p "$ROOT/usr/lib/olo/share" && cp -a "$STAGE/usr/lib/olo/share/libinput" "$ROOT/usr/lib/olo/share/"

# The login screen's entry and the udev rules.
install -D -m 644 /dev/stdin "$ROOT/usr/share/wayland-sessions/olo.desktop" \
    < <(sed -e 's|^Exec=.*|Exec=/usr/bin/olo-session|' -e 's|^TryExec=.*|TryExec=/usr/bin/olo-session|' data/session/olo.desktop)
for rules in 70-olo-displays 95-olo-input 73-olo-presence; do
    install -D -m 644 "data/udev/$rules.rules" "$ROOT/usr/lib/udev/rules.d/$rules.rules"
done

# The libraries the programs need, as Debian's own tools work them out.
WORK=$OUT/shlibs && rm -rf "$WORK" && mkdir -p "$WORK/debian"
printf 'Source: olo\n\nPackage: olo\nArchitecture: any\n' > "$WORK/debian/control"
SHLIBS=$(cd "$WORK" && dpkg-shlibdeps -O -l"$ROOT/usr/lib/olo/lib" "$ROOT"/usr/bin/* 2>/dev/null | sed -n 's/^shlibs:Depends=//p')
# What the session runs or reads beyond linked libraries (tools/needs.txt).
RUNTIME="pipewire, wireplumber, xdg-desktop-portal, network-manager, bluez, bubblewrap, passt, libgl1-mesa-dri, mesa-vulkan-drivers, libvulkan1, fonts-noto-core, fonts-dejavu-core, fonts-liberation"
SIZE=$(du -sk --exclude=DEBIAN "$ROOT" | cut -f1)
cat > "$ROOT/DEBIAN/control" <<EOF
Package: olo
Version: $VERSION
Architecture: $ARCH
Maintainer: Olo builders <noreply@olo-desktop.com>
Installed-Size: $SIZE
Depends: $SHLIBS, $RUNTIME, olo-wallpapers
Recommends: fprintd, fonts-noto-cjk, fonts-urw-base35, fonts-jetbrains-mono
Section: x11
Priority: optional
Homepage: https://olo-desktop.com
Description: Olo Desktop, a Wayland desktop in the spirit of BeOS
 Olo's window server, session and native apps, built from source, with
 libinput 1.30 in /usr/lib/olo for the window server alone.
EOF
cat > "$ROOT/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = configure ] && command -v udevadm >/dev/null; then
    udevadm control --reload-rules || true
    udevadm trigger --subsystem-match=drm --subsystem-match=input || true
fi
EOF
chmod 755 "$ROOT/DEBIAN/postinst"

DEB=$OUT/olo_${VERSION}_${ARCH}.deb
dpkg-deb --root-owner-group -Zzstd --build "$ROOT" "$DEB" > /dev/null
echo "$DEB"

# olo-wallpapers, versioned by the last commit that changed them, so it
# is built again only when they change. It takes over the files of an
# olo package from before the split (Replaces and Breaks).
WP_VERSION=1.0+git$(TZ=UTC git log -1 --format=%cd --date=format-local:%Y%m%d%H%M -- data/wallpapers)
WP=$OUT/olo-wallpapers_${WP_VERSION}_all.deb
if [ ! -e "$WP" ]; then
    WROOT=$OUT/root-wallpapers
    rm -rf "$WROOT" && mkdir -p "$WROOT/DEBIAN" "$WROOT/usr/share/olo"
    cp -r data/wallpapers "$WROOT/usr/share/olo/"
    cat > "$WROOT/DEBIAN/control" <<EOF
Package: olo-wallpapers
Version: $WP_VERSION
Architecture: all
Maintainer: Olo builders <noreply@olo-desktop.com>
Installed-Size: $(du -sk --exclude=DEBIAN "$WROOT" | cut -f1)
Replaces: olo (<< 0.1.0+git202612111435)
Breaks: olo (<< 0.1.0+git202612111435)
Section: x11
Priority: optional
Homepage: https://olo-desktop.com
Description: Olo Desktop's wallpapers
 The pictures Olo Desktop offers for the desktop's background.
EOF
    # The pictures are compressed already: zstd at its fastest level.
    dpkg-deb --root-owner-group -Zzstd -z1 --build "$WROOT" "$WP" > /dev/null
    rm -rf "$WROOT"
fi
echo "$WP"
