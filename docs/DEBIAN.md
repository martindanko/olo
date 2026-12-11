# Olo on Debian, Ubuntu and Linux Mint

Olo is developed and released for Fedora. Its Installer, `tools/setup.sh`
and Deskbar's Upgrade all use `dnf`, so on a Debian-based system you build
Olo from source and install it as a `.deb` package. This guide is how we
got it running on Linux Mint 22.3 (based on Ubuntu 24.04), x86_64, on a
14-core laptop with 16 GB of memory, in December 2026. Other Ubuntu 24.04
derivatives should work the same way. Debian 13 should be close, but nobody
has tried it yet.

HACKING's section "Building on Debian and Mint" explains why each step is
needed. This file lists the steps. To install the packages a fork
builds each night instead of building Olo yourself, see "Installing with
apt, without building".

## What you need

- About 100 GB of free disk space. The build tree (`target/`) reaches
  about 53 GB and Jato's cache (`~/.cache/jato`) about 44 GB. The two
  packages come to 2.3 GB, and installed Olo takes 4.6 GB.
- 30 to 60 minutes for the first release build on a fast laptop. The fans
  will run the whole time. Later builds reuse most of the work.
- A graphics card that draws in 3D. Olo has no software fallback on real
  hardware.
- Your own user account with `sudo`. You run every `sudo` command yourself.

## 1. Install the packages Olo builds with and needs

```sh
sudo apt update
sudo apt install -y \
  build-essential clang libclang-dev nasm mold pkg-config make perl python3 m4 git git-lfs \
  libwayland-dev libxkbcommon-dev libinput-dev libudev-dev libgbm-dev libegl-dev libdrm-dev \
  libseat-dev libpixman-1-dev libdisplay-info-dev libfreetype-dev libharfbuzz-dev \
  libfontconfig-dev zlib1g-dev liblzma-dev libbz2-dev libpipewire-0.3-dev libspa-0.2-dev \
  libelf-dev libgl1-mesa-dri libvulkan1 mesa-vulkan-drivers fprintd pipewire wireplumber \
  xdg-desktop-portal policykit-1 network-manager bluez \
  fonts-urw-base35 fonts-noto-core fonts-noto-mono fonts-noto-cjk fonts-dejavu-core \
  fonts-liberation fonts-jetbrains-mono python3-pil bubblewrap passt dpkg-dev \
  meson ninja-build libmtdev-dev libevdev-dev libwacom-dev
git lfs install
```

The last line of packages (`meson` to `libwacom-dev`) is for building
libinput in step 4. These are the Debian names for what `tools/needs.txt`
lists. Debian has no `zig` package. Without it, the build leaves out four
programs that Olo copies to remote Rex hosts (Token Pool's and DiskBackup's
host programs, Armada's daemon and the helper's UDP link). The desktop
does not need them.

If you have scripts written for an X11 desktop that read the selection
with `xclip`, also install `wl-clipboard`. Olo is Wayland only, so those
scripts need `wl-paste` instead.

## 2. Install Rust and Jato

Olo pins a nightly Rust in `rust-toolchain.toml`, and rustup fetches it on
the first build:

```sh
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal
```

Make sure `~/.cargo/bin` is on your `PATH`. On Mint the rustup installer
did not add it for us, so add this to `~/.bashrc` and open a new terminal:

```sh
export PATH="$HOME/.cargo/bin:$PATH"
```

Every Olo build goes through Jato, its build tool:

```sh
git clone https://github.com/benmyles/jato ~/src/jato
cargo install --locked --path ~/src/jato
```

## 3. Get Olo

Packaging needs `tools/package-deb.sh`, which is not in Olo's `main`
yet. It is on the `debian-packaging` branch of `github.com/martindanko/olo`,
which is Olo's `main` with the packaging script and this guide added:

```sh
git clone https://github.com/benmyles/olo ~/src/olo
cd ~/src/olo
git remote add martindanko https://github.com/martindanko/olo
git fetch martindanko debian-packaging
git checkout -b debian-packaging martindanko/debian-packaging
git lfs pull
```

## 4. Build libinput 1.30 for Olo's window server

Olo's window server, `olo-app-server`, uses libinput 1.30 (for its touch
filter plugin, three-finger drag and the clickfinger button map). Ubuntu
24.04 has 1.25. You build 1.30 into its own folder, `/usr/lib/olo`, so the
system's libinput stays as it is for everything else:

```sh
mkdir -p /var/tmp/olo-libinput && cd /var/tmp/olo-libinput
git clone --depth 1 --branch 1.30.0 https://gitlab.freedesktop.org/libinput/libinput.git src
meson setup build src --prefix=/usr/lib/olo --libdir=lib --buildtype=release \
  -Ddocumentation=false -Dtests=false -Ddebug-gui=false
ninja -C build
DESTDIR=/var/tmp/olo-libinput/stage meson install -C build
```

This takes a minute. The result goes into
`/var/tmp/olo-libinput/stage/usr/lib/olo/lib`, and the package in step 6
installs it to `/usr/lib/olo/lib`. You only need to do this once.

## 5. Build Olo

Build the window server on its own first, linked against that libinput,
then everything else:

```sh
cd ~/src/olo
S=/var/tmp/olo-libinput/stage/usr/lib/olo/lib
jato cargo rustc --release -p app_server --bin olo-app-server -- \
  -L native=$S -C link-arg=-Wl,-rpath,/usr/lib/olo/lib
jato build --release --workspace --exclude app_server
```

Keep the two steps separate. A plain `jato build --release --workspace`
links the window server again against the system's libinput 1.25, and the
link fails with `undefined symbol: libinput_plugin_system_...`. Setting
`LIBRARY_PATH` does not help either, because other crates put
`-L /usr/lib/x86_64-linux-gnu` first.

Warnings about `zig` during the build are expected (step 1).

## 6. Make the packages

```sh
tools/package-deb.sh /var/tmp/olo-libinput/stage
```

The script makes two packages in `dist/deb/` and prints their paths:
`olo`, with the programs, and `olo-wallpapers`, with the wallpapers. It
makes `olo-wallpapers` again only when the wallpapers change. It strips
debug information from the programs and works out the package's
dependencies with `dpkg-shlibdeps`. It names the version after the
commit's date and time, so apt always sees a later build as newer.

## 7. Install them and log in

apt reads a local package as its own `_apt` user, which cannot open your
home folder. If you install straight from `dist/deb/`, apt prints a
"Download is performed unsandboxed as root" notice and installs anyway.
Copy the packages to `/var/tmp` first to avoid the notice:

```sh
cp dist/deb/olo_0.1.0+git….deb dist/deb/olo-wallpapers_1.0+git….deb /var/tmp/
sudo apt install /var/tmp/olo_0.1.0+git….deb /var/tmp/olo-wallpapers_1.0+git….deb
```

Use the full file names. With more than one build in the folder, a
wildcard matches them all.

The packages install the programs in `/usr/bin`, their data in
`/usr/share/olo`, libinput 1.30 in `/usr/lib/olo/lib`, Olo's udev rules
in `/usr/lib/udev/rules.d`, and "Olo Desktop" in
`/usr/share/wayland-sessions`. Log out, choose **Olo Desktop** from
LightDM's session menu, and log in. Cinnamon stays on the menu if you
want to go back.

## Installing with apt, without building

The fork at `martindanko/olo` builds the packages each night on GitHub
Actions (`.github/workflows/debian-packages.yml`). The workflow puts the
fork's default branch on top of upstream's `main` and builds it on Ubuntu
24.04. It then publishes the packages as an apt repository in the fork's
release named `apt`. It builds nothing when neither branch has changed.
When the branch no longer rebases cleanly, the run fails and GitHub
emails the fork's owner, who rebases the branch by hand. That fork's
default branch is `mint-local`: this branch plus a few changes of its
owner's that upstream hasn't merged yet.

To install from it once, on Ubuntu 24.04 or Mint 22:

```sh
sudo install -d -m 755 /etc/apt/keyrings
curl -fsSL https://github.com/martindanko/olo/releases/download/apt/olo.gpg \
  | sudo tee /etc/apt/keyrings/olo.gpg > /dev/null
echo "deb [signed-by=/etc/apt/keyrings/olo.gpg] https://github.com/martindanko/olo/releases/download/apt ./" \
  | sudo tee /etc/apt/sources.list.d/olo.list
sudo apt update
sudo apt install olo
```

After that, `sudo apt update && sudo apt upgrade` brings the latest build.

Olo comes as two packages. `olo` holds the programs and is about 800 MB.
`olo-wallpapers` holds the 1.6 GB of wallpapers, which rarely change, so
apt downloads them again only when they do. Together they would be over
the 2 GiB that GitHub allows for one file in a release.

To run the same workflow on a fork of your own:

1. Make the fork's default branch the one the workflow builds
   (`debian-packaging`, or a branch of your own with your changes on
   top of it). GitHub runs a scheduled workflow only from the default
   branch.
2. Enable Actions on the fork, in its Actions tab.
3. Make a signing key and give its private half to the workflow as the
   secret `APT_SIGNING_KEY`:

   ```sh
   export GNUPGHOME=$(mktemp -d -p /var/tmp)
   gpg --batch --passphrase '' --quick-gen-key "Olo apt repository" ed25519 sign never
   gpg --armor --export-secret-keys | gh secret set APT_SIGNING_KEY -R OWNER/olo
   rm -rf "$GNUPGHOME"
   ```

4. Start the first run from the Actions tab (Debian packages, Run
   workflow), or wait for the night's. A build takes a few hours on
   GitHub's free runners.

## Updating

Olo's own updater cannot update a `.deb` install, because Deskbar's
Upgrade has no permission to write to `/usr`. To update, pull, then repeat
steps 5 to 7:

```sh
cd ~/src/olo
git pull
# step 5, step 6, step 7
```

Your settings live in `~/.config/olo` and carry over. After installing,
log out and back in to start the new version.

To remove Olo, run `sudo apt remove olo`.

## Problems we hit

- **Olo Doctor's post-quantum SSH fix breaks SSH on Ubuntu 24.04.** It
  writes `/etc/ssh/ssh_config.d/05-olo-pqc.conf`, which asks for
  `mlkem768x25519-sha256`. OpenSSH 9.6 does not know that algorithm and
  refuses to read any of its configuration, so `ssh`, `git push` over SSH
  and Rex all stop working. Don't apply that fix. If you already did, run
  `sudo rm /etc/ssh/ssh_config.d/05-olo-pqc.conf`. OpenSSH 9.6 already
  prefers the post-quantum `sntrup761x25519-sha512` exchange by default.
- **Olo Doctor, Updates and System expect Fedora.** They look for `dnf`
  and Fedora package names, so they may report missing packages that
  Mint has under other names.
- **Brave and other Chrome-based browsers look large next to Olo's apps.**
  They are Chrome's normal size at your display scale. Olo's apps are more
  compact. Starting the browser with `--force-device-scale-factor=1` makes
  it 20% smaller.
- **A test desktop from the build tree needs the staged libinput.**
  `tools/dev/tsession` runs `target/release` or `target/debug` programs,
  which look for libinput in `/usr/lib/olo/lib`. Before Olo is installed,
  run it with
  `LD_LIBRARY_PATH=/var/tmp/olo-libinput/stage/usr/lib/olo/lib`.
