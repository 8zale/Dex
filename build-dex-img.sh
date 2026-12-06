#!/usr/bin/env bash
# Dex Gen 1 (dex-1.build) - lightweight Alpine desktop image, DexUI 1 theme.
#
#   ARCH=aarch64 bash build-dex-img.sh   -> dex-gen1-arm64.img(.xz)   phones (Limbo, UTM-style QEMU), UEFI
#   ARCH=x86_64  bash build-dex-img.sh   -> dex-gen1-x86_64.img(.xz)  PCs (VMs or real hardware), BIOS/CSM
#   ARCH=x86     bash build-dex-img.sh   -> dex-gen1-x86.img(.xz)     32-bit PCs, BIOS/CSM (untested)
#
# Run from the repo root on Ubuntu/Debian with sudo (~6 GB free disk).
# Repo files used: grey-hour.png (wallpaper, next to this script or in assets/) and dex-settings.sh (Dex Settings app).
# Optional env: SIZE=4G  BRANCH=v3.25  KERNEL=lts|virt (x86 / x86_64)  MIRROR=https://cdn.alpinelinux.org
set -euo pipefail

ARCH="${ARCH:-$(uname -m)}"
SIZE="${SIZE:-8G}"
BRANCH_SET_BY_USER="${BRANCH:+yes}"   # remember whether BRANCH came from the caller
BRANCH="${BRANCH:-v3.25}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

case "$ARCH" in
  aarch64|arm64)
    ARCH=aarch64; LABEL=arm64
    OPTS=(--boot-mode UEFI --kernel-flavor virt --serial-console) ;;
  x86_64|amd64|x86|i386|i686)
    case "$ARCH" in x86_64|amd64) ARCH=x86_64 ;; *) ARCH=x86 ;; esac   # x86 = 32-bit PCs
    LABEL=$ARCH
    # GPT + BIOS (extlinux) boots on every VM and on real PCs; lts kernel + disk/USB/NVMe drivers for real hardware
    OPTS=(--boot-mode BIOS --partition --kernel-flavor "${KERNEL:-lts}"
          --initfs-features "kms scsi virtio ata nvme usb") ;;
  *) echo "Unsupported ARCH '$ARCH' (use aarch64, x86_64 or x86)" >&2; exit 1 ;;
esac
OUT="dex-gen1-$LABEL.img"

# wallpaper: any name/case works. Prefers *grey*hour*.png, else the first .png next to this script or in assets/
WALL="$(find "$HERE" -maxdepth 2 -type f \( -iname '*grey*hour*.png' -o -iname '*gray*hour*.png' \) 2>/dev/null | sort | head -n1)"
[ -n "$WALL" ] || WALL="$(find "$HERE" -maxdepth 2 -type f -iname '*.png' -not -path '*/.git/*' 2>/dev/null | sort | head -n1)"
if [ -z "$WALL" ]; then
  echo "No .png wallpaper found. Files in $HERE:" >&2; ls -la "$HERE" >&2
  exit 1
fi
echo "Wallpaper: $WALL"
[ -f "$HERE/dex-settings.sh" ] || { echo "Missing dex-settings.sh next to build-dex-img.sh" >&2; exit 1; }

# Both targets build natively (arm runner for ARM64, x86 runner for x86_64/x86): no qemu-user/binfmt needed.
sudo apt-get update
sudo apt-get install -y xz-utils qemu-utils e2fsprogs dosfstools parted kpartx git curl util-linux

# 32-bit x86 image on a 64-bit runner: the chroot step runs 32-bit programs. Some kernels ship with 32-bit execution
# switched off; the symptom is a misleading "dex-setup.sh: No such file or directory". Only then, register qemu-i386.
need32=0
if [ "$ARCH" = x86 ] && [ "$(uname -m)" = x86_64 ]; then
  cfg="/boot/config-$(uname -r)"
  if grep -Eq 'ia32_emulation=(0|n|no|off|false)' /proc/cmdline; then need32=1
  elif [ -r "$cfg" ]; then
    if ! grep -q '^CONFIG_IA32_EMULATION=y' "$cfg"; then need32=1
    elif grep -q '^CONFIG_IA32_EMULATION_DEFAULT_DISABLED=y' "$cfg" && ! grep -Eq 'ia32_emulation=(1|y|yes|on|true)' /proc/cmdline; then need32=1
    fi
  fi
fi
if [ "$need32" = 1 ] && [ ! -e /proc/sys/fs/binfmt_misc/qemu-i386 ]; then
  echo "This kernel cannot run 32-bit programs natively; registering i386 emulation..."
  sudo mount -t binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc 2>/dev/null || true
  if command -v docker >/dev/null 2>&1; then
    sudo docker run --privileged --rm tonistiigi/binfmt --install 386 \
      || echo "WARN: could not register i386 emulation; the x86 chroot step may fail" >&2
  else
    sudo apt-get install -y qemu-user-static binfmt-support \
      || echo "WARN: could not install qemu-user-static; the x86 chroot step may fail" >&2
  fi
fi

[ -d avm ] || git clone --depth 1 https://github.com/alpinelinux/alpine-make-vm-image.git avm
rm -f "$OUT" "$OUT.xz"

# --- Alpine mirror + branch ---
# Alpine 3.25 moved the default mirror: https://cdn.alpinelinux.org/<branch>/...   (no /alpine in the path)
# Older layout:                          https://dl-cdn.alpinelinux.org/alpine/<branch>/...
# Pick whichever mirror really serves this branch + arch.
# 32-bit x86 is the odd one out: if the requested branch has no x86 repo yet (brand-new release), and you did not
# set BRANCH yourself, fall back to the previous branches that do (the x86 build is otherwise identical).
IDX_TMP="$(mktemp)"
pick_mirror() {  # $1 = branch. Succeeds only if that mirror's index for this arch really lists alpine-base
  local m
  for m in "${MIRROR:-}" https://cdn.alpinelinux.org https://dl-cdn.alpinelinux.org/alpine; do
    [ -n "$m" ] || continue
    if curl -fsL --max-time 120 "$m/$1/main/$ARCH/APKINDEX.tar.gz" -o "$IDX_TMP" 2>/dev/null \
       && tar -xzOf "$IDX_TMP" APKINDEX 2>/dev/null | grep -qx 'P:alpine-base'; then
      echo "  index OK: $m/$1/main/$ARCH (signed by: $(tar -tzf "$IDX_TMP" 2>/dev/null | grep '^\.SIGN' | head -n1))" >&2
      echo "$m"; return 0
    fi
    echo "  no usable index (missing or no alpine-base): $m/$1/main/$ARCH" >&2
  done
  return 1
}
CANDIDATES=("$BRANCH")
if [ "$ARCH" = x86 ] && [ -z "$BRANCH_SET_BY_USER" ]; then CANDIDATES+=(v3.24 v3.23); fi
MIRROR_URI=""
for b in "${CANDIDATES[@]}"; do
  if MIRROR_URI="$(pick_mirror "$b")"; then
    [ "$b" = "$BRANCH" ] || echo "NOTE: $BRANCH/main/$ARCH not found on any mirror; using $b instead" >&2
    BRANCH="$b"
    echo "Alpine mirror: $MIRROR_URI  ($BRANCH/main/$ARCH)"
    break
  fi
  MIRROR_URI=""
done
if [ -z "$MIRROR_URI" ]; then
  MIRROR_URI="${MIRROR:-https://cdn.alpinelinux.org}"
  echo "WARN: could not confirm $BRANCH/main/$ARCH on any mirror; trying $MIRROR_URI anyway" >&2
fi
MIRROR_ARGS=()
if grep -q -- '--mirror-uri' avm/alpine-make-vm-image; then
  MIRROR_ARGS=(--mirror-uri "$MIRROR_URI")
else
  echo "WARN: this alpine-make-vm-image has no --mirror-uri option; using its built-in default mirror" >&2
fi

# --- Package signing keys ---
# The builder only trusts the signing keys for x86_64 and aarch64 that are built into it. The 32-bit x86 package lists
# are signed with a different key (61666e3f at the time of writing), so apk says "UNTRUSTED signature" and then
# "alpine-base (no such package)". Fix: find out which key(s) signed the x86 lists and give exactly those to the builder.
KEYS_ARGS=()
if [ "$ARCH" = x86 ]; then
  KEYS_DIR="$PWD/dex-keys"
  rm -rf "$KEYS_DIR" "$KEYS_DIR.tmp"; mkdir -p "$KEYS_DIR" "$KEYS_DIR.tmp"

  # 1) which key signed the main + community lists of the branch we are about to use?
  KEYNAMES=""
  for r in main community; do
    if curl -fsL --max-time 120 "$MIRROR_URI/$BRANCH/$r/$ARCH/APKINDEX.tar.gz" -o "$KEYS_DIR.tmp/idx.tgz" 2>/dev/null; then
      n="$(tar -tzf "$KEYS_DIR.tmp/idx.tgz" 2>/dev/null | grep '^\.SIGN\.RSA\.' | head -n1 || true)"
      n="${n#.SIGN.RSA.}"
      if [ -n "$n" ]; then
        case " $KEYNAMES " in *" $n "*) ;; *) KEYNAMES="$KEYNAMES $n" ;; esac
      fi
    fi
  done
  echo "x86 package lists are signed by:${KEYNAMES:- (could not read)}"

  # 2) download exactly those keys (Alpine publishes them on its website and in aports)
  for n in $KEYNAMES; do
    for u in "https://alpinelinux.org/keys/$n" \
             "https://gitlab.alpinelinux.org/alpine/aports/-/raw/master/main/alpine-keys/$n"; do
      if curl -fsL --max-time 60 "$u" -o "$KEYS_DIR/$n" 2>/dev/null && grep -q 'BEGIN PUBLIC KEY' "$KEYS_DIR/$n"; then
        echo "  got key $n  <-  $u"; break
      fi
      rm -f "$KEYS_DIR/$n"
    done
  done

  # 3) fallback: pull every key out of Alpine's alpine-keys package
  missing=0; for n in $KEYNAMES; do [ -s "$KEYS_DIR/$n" ] || missing=1; done
  if [ "$missing" = 1 ] || [ -z "$KEYNAMES" ]; then
    echo "  trying the alpine-keys package instead..."
    KVER="$(curl -fsL --max-time 120 "$MIRROR_URI/$BRANCH/main/$ARCH/APKINDEX.tar.gz" 2>/dev/null | tar -xzO APKINDEX 2>/dev/null \
      | awk -v RS= -F'\n' '{p="";v="";for(i=1;i<=NF;i++){if($i~/^P:/)p=substr($i,3);if($i~/^V:/)v=substr($i,3)} if(p=="alpine-keys"){print v;exit}}' || true)"
    if [ -n "$KVER" ] && curl -fsL --max-time 120 "$MIRROR_URI/$BRANCH/main/$ARCH/alpine-keys-$KVER.apk" -o "$KEYS_DIR.tmp/keys.apk"; then
      tar -xzf "$KEYS_DIR.tmp/keys.apk" -C "$KEYS_DIR.tmp" 2>/dev/null || true
      find "$KEYS_DIR.tmp" -name '*.rsa.pub' -exec cp -f {} "$KEYS_DIR/" \;
    fi
  fi
  rm -rf "$KEYS_DIR.tmp"

  if ls "$KEYS_DIR"/*.rsa.pub >/dev/null 2>&1; then
    echo "Keys handed to the builder ($(ls "$KEYS_DIR" | wc -l)):"; ls "$KEYS_DIR"
    KEYS_ARGS=(--keys-dir "$KEYS_DIR")
  else
    echo "ERROR: could not download the x86 signing key (tried alpinelinux.org and gitlab). Check the runner's internet access." >&2
    exit 1
  fi
fi

# Files the chroot script can see at /mnt (the builder bind-mounts this folder there)
STAGE="$(mktemp -d "$PWD/dex-stage.XXXXXX")"
trap 'rm -rf "$STAGE" "$IDX_TMP"' EXIT
chmod 755 "$STAGE"
cp "$WALL" "$STAGE/wallpaper.png"
cp "$HERE/dex-settings.sh" "$STAGE/dex-settings"

# --- script that runs INSIDE the new image (branding, DexUI 1 theme, apps) ---
cat > "$STAGE/dex-setup.sh" <<'CHROOT'
#!/bin/sh
set -e
NAME="Dex Gen 1"; VER="dex-1.build"

# ---- Branding (overwrites Alpine's identity) ----
echo dex > /etc/hostname
cat > /etc/os-release <<EOT
NAME="$NAME"
PRETTY_NAME="$NAME ($VER)"
ID=dex
VERSION_ID=$VER
HOME_URL=""
EOT
printf '%s\n' "$NAME $VER" > /etc/dex-release
printf '\n%s (%s)  \\l\n\n' "$NAME" "$VER" > /etc/issue
printf '\n  %s  (%s)\n  Desktop not open? Run: startx\n\n' "$NAME" "$VER" > /etc/motd

# ---- Networking: plain Alpine (ifupdown-ng + DHCP). The builder only writes the config, so enable it here ----
cat > /etc/network/interfaces <<EOT
auto lo
iface lo inet loopback

auto eth0
iface eth0 inet dhcp
EOT
rc-update add networking boot
# keep NIC names as eth0 (eudev would otherwise rename it to enp0s3 etc. and DHCP would never start)
mkdir -p /etc/udev/rules.d
ln -sf /dev/null /etc/udev/rules.d/80-net-setup-link.rules
ln -sf /dev/null /etc/udev/rules.d/80-net-name-slot.rules

# ---- User: you sign in on the LightDM screen as dex / dex ----
adduser -D -s /bin/sh dex
echo "dex:dex" | chpasswd
# Non-root: lock the root account (no password login); dex uses doas (wheel) for admin tasks
sed -i 's#^root:[^:]*:#root:*:#' /etc/shadow
for g in wheel video input audio; do addgroup dex "$g" 2>/dev/null || true; done
apk add --no-cache doas
mkdir -p /etc/doas.d
echo "permit nopass :wheel" > /etc/doas.d/dex.conf

# ---- Device manager: swap the builder's mdev for udev (Xorg/libinput/LightDM need it) ----
apk add --no-cache eudev udev-init-scripts
apk add --no-cache udev-init-scripts-openrc 2>/dev/null || true
for s in udev udev-trigger; do
  [ -e /etc/init.d/$s ] || { echo "ERROR: /etc/init.d/$s missing" >&2; exit 1; }
done
rc-update del mdev sysinit 2>/dev/null || true
rc-update del hwdrivers sysinit 2>/dev/null || true
rc-update add udev sysinit
rc-update add udev-trigger sysinit
[ -e /etc/init.d/udev-settle ] && rc-update add udev-settle sysinit || true
[ -e /etc/init.d/udev-postmount ] && rc-update add udev-postmount default || true

# ---- Desktop + system apps (no Chromium, no NetworkManager) ----
apk add --no-cache \
  xorg-server xf86-input-libinput mesa-dri-gallium \
  xrandr xset xsetroot \
  openbox tint2 feh pcmanfm mousepad lxterminal ristretto netsurf \
  galculator zathura zathura-pdf-mupdf mpv xarchiver scrot \
  alsa-utils alsa-plugins-pulse pulseaudio pavucontrol \
  font-dejavu adwaita-icon-theme yad \
  e2fsprogs parted testdisk util-linux htop python3
# nice-to-have: a missing one only prints a warning (xf86-video-fbdev = fallback when the emulator has no KMS GPU)
for p in xf86-video-fbdev xinit dbus-x11 dconf; do
  apk add --no-cache "$p" || echo "WARN: optional package $p unavailable"
done
[ -e /etc/init.d/alsa ] && rc-update add alsa default || true

# ---- Graphical login (LightDM) ----
apk add --no-cache lightdm lightdm-gtk-greeter dbus elogind polkit-elogind
for s in dbus elogind lightdm; do
  [ -e /etc/init.d/$s ] || { echo "ERROR: /etc/init.d/$s missing" >&2; exit 1; }
  rc-update add $s default
done
mkdir -p /etc/lightdm
cat > /etc/lightdm/lightdm.conf <<EOT
[Seat:*]
greeter-session=lightdm-gtk-greeter
user-session=openbox
allow-guest=false
EOT
cat > /etc/lightdm/lightdm-gtk-greeter.conf <<EOT
[greeter]
background=/usr/share/dex/wallpaper.png
theme-name=DexUI-1
icon-theme-name=Adwaita
font-name=DejaVu Sans 11
user-background=false
clock-format=%a %d %b  %H:%M
indicators=~host;~spacer;~clock;~spacer;~session;~power
EOT

# ---- Wallpaper: Grey Hour ----
mkdir -p /usr/share/dex/icons
install -m 644 /mnt/wallpaper.png /usr/share/dex/wallpaper.png

# ---- Dex Settings ----
install -m 755 /mnt/dex-settings /usr/local/bin/dex-settings

# ---- DexUI 1: app icons + Openbox button bitmaps (pure python, no extra libs) ----
python3 - <<'PY'
import os
ACC = {"files": "#5b8cff", "recovery": "#ff6b6b", "terminal": "#2ed3a0", "web": "#ffb347", "text": "#9b7bff", "disks": "#5ad1e6",
       "calc": "#ffd166", "pdf": "#ef476f", "media": "#06d6a0", "archive": "#a78bfa", "shot": "#4cc9f0", "tasks": "#80ed99",
       "settings": "#7a8699"}
G = {
 "files": '<path d="M14 22h13l4 5h19v21H14z" fill="#fff"/>',
 "recovery": '<path d="M32 14a18 18 0 1 0 18 18h-6a12 12 0 1 1-12-12v7l11-10-11-10z" fill="#fff"/>',
 "terminal": '<path d="M16 22l12 10-12 10" fill="none" stroke="#fff" stroke-width="5" stroke-linecap="round" stroke-linejoin="round"/><path d="M32 44h16" stroke="#fff" stroke-width="5" stroke-linecap="round"/>',
 "web": '<circle cx="32" cy="32" r="17" fill="none" stroke="#fff" stroke-width="4"/><path d="M15 32h34M32 15c-9 10-9 24 0 34M32 15c9 10 9 24 0 34" fill="none" stroke="#fff" stroke-width="3"/>',
 "text": '<path d="M18 20h28M18 30h28M18 40h18" stroke="#fff" stroke-width="5" stroke-linecap="round"/>',
 "disks": '<ellipse cx="32" cy="22" rx="16" ry="6" fill="#fff"/><path d="M16 22v20c0 3 7 6 16 6s16-3 16-6V22" fill="none" stroke="#fff" stroke-width="4"/>',
 "calc": '<rect x="18" y="14" width="28" height="36" rx="4" fill="none" stroke="#fff" stroke-width="4"/><path d="M24 24h16M24 33h4M32 33h4M24 41h4M32 41h4" stroke="#fff" stroke-width="4" stroke-linecap="round"/>',
 "pdf": '<path d="M20 14h16l8 8v28H20z" fill="none" stroke="#fff" stroke-width="4" stroke-linejoin="round"/><path d="M26 34h12M26 42h12" stroke="#fff" stroke-width="4" stroke-linecap="round"/>',
 "media": '<path d="M24 16l24 16-24 16z" fill="#fff"/>',
 "archive": '<rect x="16" y="18" width="32" height="30" rx="3" fill="none" stroke="#fff" stroke-width="4"/><path d="M16 26h32M30 26v10h4V26" stroke="#fff" stroke-width="4"/>',
 "shot": '<path d="M18 26v-8h8M38 18h8v8M46 38v8h-8M26 46h-8v-8" fill="none" stroke="#fff" stroke-width="4" stroke-linecap="round" stroke-linejoin="round"/><circle cx="32" cy="32" r="5" fill="#fff"/>',
 "tasks": '<path d="M14 40l10-12 8 8 10-16 8 10" fill="none" stroke="#fff" stroke-width="4" stroke-linecap="round" stroke-linejoin="round"/>',
 "settings": '<circle cx="32" cy="32" r="8" fill="none" stroke="#fff" stroke-width="5"/><circle cx="32" cy="32" r="17" fill="none" stroke="#fff" stroke-width="6" stroke-dasharray="6 7.35"/>',
}
d = "/usr/share/dex/icons"
for n, c in ACC.items():
    open(f"{d}/dex-{n}.svg", "w").write(
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><rect x="2" y="2" width="60" height="60" rx="16" fill="{c}"/>{G[n]}</svg>')

B = {  # 8x8 window-button bitmaps for the Openbox theme
 "close": ["##....##", ".##..##.", "..####..", "...##...", "...##...", "..####..", ".##..##.", "##....##"],
 "max": ["########", "########", "#......#", "#......#", "#......#", "#......#", "#......#", "########"],
 "max_toggled": ["..######", "..######", "..#....#", "######.#", "######.#", "#....###", "#....#..", "######.."],
 "iconify": ["........", "........", "........", "........", "........", "........", "########", "########"],
}
t = "/usr/share/themes/DexUI-1/openbox-3"
os.makedirs(t, exist_ok=True)
for n, rows in B.items():
    data = ", ".join("0x%02x" % sum(1 << i for i, ch in enumerate(r) if ch == "#") for r in rows)
    open(f"{t}/{n}.xbm", "w").write(f"#define {n}_width 8\n#define {n}_height 8\nstatic unsigned char {n}_bits[] = {{ {data} }};\n")
PY

# ---- DexUI 1: Openbox window theme ----
T=/usr/share/themes/DexUI-1/openbox-3
{
cat <<'EOT'
# DexUI 1 - Openbox theme: flat dark slate, one blue accent
border.width: 1
padding.width: 8
padding.height: 5
window.handle.width: 0
window.client.padding.width: 0
menu.overlap: 0
window.active.border.color: #3a4454
window.inactive.border.color: #232a34
window.active.client.color: #12161d
window.inactive.client.color: #12161d
window.active.title.separator.color: #1c222c
window.inactive.title.separator.color: #161b22
window.active.title.bg: flat solid
window.active.title.bg.color: #1c222c
window.inactive.title.bg: flat solid
window.inactive.title.bg.color: #161b22
window.active.label.bg: parentrelative
window.inactive.label.bg: parentrelative
window.label.text.justify: left
window.active.label.text.color: #eef1f6
window.inactive.label.text.color: #7d8794
window.active.handle.bg: flat solid
window.active.handle.bg.color: #1c222c
window.inactive.handle.bg: flat solid
window.inactive.handle.bg.color: #161b22
window.active.grip.bg: flat solid
window.active.grip.bg.color: #1c222c
window.inactive.grip.bg: flat solid
window.inactive.grip.bg.color: #161b22
menu.border.width: 1
menu.border.color: #3a4454
menu.title.bg: flat solid
menu.title.bg.color: #1c222c
menu.title.text.color: #eef1f6
menu.title.text.justify: left
menu.items.bg: flat solid
menu.items.bg.color: #171c24
menu.items.text.color: #dfe5ee
menu.items.disabled.text.color: #6b7380
menu.items.active.bg: flat solid
menu.items.active.bg.color: #3d6fd6
menu.items.active.text.color: #ffffff
menu.separator.color: #2a3340
osd.border.width: 1
osd.border.color: #3a4454
osd.bg: flat solid
osd.bg.color: #1c222c
osd.label.bg: parentrelative
osd.label.text.color: #eef1f6
osd.hilight.bg: flat solid
osd.hilight.bg.color: #3d6fd6
osd.unhilight.bg: flat solid
osd.unhilight.bg.color: #2a3340
EOT
for w in active inactive; do
  if [ $w = active ]; then base=1c222c; img=cfd6e2; else base=161b22; img=66707d; fi
  for p in "" toggled.; do
    for s in unpressed:$base pressed:3d6fd6 hover:2a3340 disabled:$base; do
      st=${s%%:*}; col=${s##*:}
      echo "window.$w.button.$p$st.bg: flat solid"
      echo "window.$w.button.$p$st.bg.color: #$col"
      echo "window.$w.button.$p$st.image.color: #$img"
    done
  done
done
} > $T/themerc

# ---- DexUI 1: GTK3 theme (Adwaita dark engine, DexUI colours) + system GTK defaults ----
mkdir -p /usr/share/themes/DexUI-1/gtk-3.0 /etc/gtk-3.0
cat > /usr/share/themes/DexUI-1/gtk-3.0/gtk.css <<'EOT'
@import url("resource:///org/gtk/libgtk/theme/Adwaita/gtk-contained-dark.css");
@define-color theme_bg_color #171c24;
@define-color theme_fg_color #e4e9f1;
@define-color theme_base_color #12161d;
@define-color theme_text_color #e4e9f1;
@define-color theme_selected_bg_color #3d6fd6;
@define-color theme_selected_fg_color #ffffff;
@define-color theme_unfocused_bg_color #171c24;
@define-color theme_unfocused_fg_color #e4e9f1;
@define-color theme_unfocused_base_color #12161d;
@define-color theme_unfocused_text_color #e4e9f1;
@define-color theme_unfocused_selected_bg_color #34518f;
@define-color theme_unfocused_selected_fg_color #ffffff;
@define-color borders #2a3340;
@define-color unfocused_borders #2a3340;
@define-color insensitive_bg_color #1a2029;
@define-color insensitive_fg_color #6b7380;
@define-color link_color #7aa7ff;
EOT
cat > /etc/gtk-3.0/settings.ini <<'EOT'
[Settings]
gtk-theme-name=DexUI-1
gtk-icon-theme-name=Adwaita
gtk-cursor-theme-name=Adwaita
gtk-font-name=DejaVu Sans 10
gtk-application-prefer-dark-theme=true
gtk-enable-animations=false
EOT
mkdir -p /usr/share/icons/default
printf '[Icon Theme]\nInherits=Adwaita\n' > /usr/share/icons/default/index.theme

# ---- App launchers (panel + menus) ----
mkapp() {  # id name command icon
  cat > /usr/share/applications/dex-$1.desktop <<EOT
[Desktop Entry]
Type=Application
Name=$2
Exec=$3
Icon=/usr/share/dex/icons/dex-$4.svg
Categories=Utility;
EOT
}
mkapp files    "Files"         "pcmanfm"       files
mkapp terminal "Terminal"      "lxterminal"    terminal
mkapp web      "Web"           'sh -c "netsurf-gtk3 || netsurf-gtk || netsurf"' web
mkapp settings "Dex Settings"  "dex-settings"  settings
mkapp recovery "Dex Recovery"  "dex-recovery"  recovery

# ---- Recovery environment: full-screen graphical app (Python + Tk), DexUI 1 colours ----
apk add --no-cache python3-tkinter tk 2>/dev/null || apk add --no-cache py3-tkinter tk
cat > /usr/local/bin/dex-recovery <<'EOT'
#!/usr/bin/env python3
import tkinter as tk, subprocess
BG, ROW, HOV, FG, SUB = "#12161d", "#1c222c", "#2a3340", "#eef1f6", "#9aa4b2"
VER = "Dex Gen 1  |  dex-1.build"

def term(cmd):
    subprocess.Popen(["lxterminal", "-e", "sh", "-c",
                      cmd + '; printf "\\nPress Enter to close."; read _'])

class App(tk.Tk):
    def __init__(s):
        super().__init__()
        s.title("Dex Recovery"); s.configure(bg=BG)
        s.attributes("-fullscreen", True)
        s.bind("<Escape>", lambda e: s.back())
        s.stack = []; s.go(s.main, push=False)

    def clear(s):
        for w in s.winfo_children(): w.destroy()

    def go(s, screen, push=True):
        if push and getattr(s, "cur", None): s.stack.append(s.cur)
        s.cur = screen; s.clear(); screen()

    def back(s):
        if s.stack: s.go(s.stack.pop(), push=False)

    def page(s, title, sub, items, back=False):
        box = tk.Frame(s, bg=BG); box.place(relx=0.5, rely=0.5, anchor="center")
        tk.Label(box, text=title, bg=BG, fg=FG, font=("DejaVu Sans", 26)).pack(anchor="w")
        tk.Label(box, text=sub, bg=BG, fg=SUB, font=("DejaVu Sans", 12)).pack(anchor="w", pady=(2, 18))
        for color, glyph, name, desc, fn in items:
            r = tk.Frame(box, bg=ROW, cursor="hand2"); r.pack(fill="x", pady=5)
            badge = tk.Label(r, text=glyph, bg=color, fg="#0d1117", width=3, height=2,
                             font=("DejaVu Sans", 16, "bold"))
            badge.pack(side="left", padx=(0, 14))
            t = tk.Frame(r, bg=ROW); t.pack(side="left", fill="x", padx=(0, 60), pady=8)
            a = tk.Label(t, text=name, bg=ROW, fg=FG, font=("DejaVu Sans", 14), anchor="w")
            b = tk.Label(t, text=desc, bg=ROW, fg=SUB, font=("DejaVu Sans", 10), anchor="w")
            a.pack(anchor="w"); b.pack(anchor="w")
            for w in (r, badge, t, a, b):
                w.bind("<Button-1>", lambda e, f=fn: f())
                w.bind("<Enter>", lambda e, rr=r, tt=t, aa=a, bb=b: [x.configure(bg=HOV) for x in (rr, tt, aa, bb)])
                w.bind("<Leave>", lambda e, rr=r, tt=t, aa=a, bb=b: [x.configure(bg=ROW) for x in (rr, tt, aa, bb)])
        if back:
            tk.Button(box, text="< Back", command=s.back, bg=BG, fg=SUB, bd=0, activebackground=BG,
                      activeforeground=FG, font=("DejaVu Sans", 11)).pack(anchor="w", pady=(14, 0))
        tk.Label(s, text=VER, bg=BG, fg=SUB, font=("DejaVu Sans", 10)).place(relx=0.02, rely=0.97, anchor="sw")

    def main(s):
        s.page("Choose an option", "Dex recovery environment", [
            ("#2ed3a0", ">", "Continue", "Exit and start Dex Gen 1", s.destroy),
            ("#ffb347", "+", "Troubleshoot", "Repair disks, recover files, advanced tools", lambda: s.go(s.fix)),
            ("#ff6b6b", "O", "Turn off", "Shut down this device", lambda: subprocess.Popen(["doas", "poweroff"])),
        ])

    def fix(s):
        s.page("Troubleshoot", "Pick a tool", [
            ("#2ed3a0", "R", "Repair disk", "Check and fix file system errors", lambda: term('doas fsck -f -y "$(findmnt -n -o SOURCE /)"')),
            ("#4f8cff", "F", "Recover files", "Find deleted files with TestDisk", lambda: term("doas testdisk")),
            ("#5ad1e6", "D", "View disks", "Show drives and partitions", lambda: term("lsblk")),
            ("#9b7bff", ">_", "Terminal", "Advanced fixes", lambda: subprocess.Popen(["lxterminal"])),
            ("#f2f4ff", "~", "Restart", "Reboot this device", lambda: subprocess.Popen(["doas", "reboot"])),
        ], back=True)

App().mainloop()
EOT
chmod +x /usr/local/bin/dex-recovery

# ---- Desktop session for user dex ----
H=/home/dex
mkdir -p $H/.config/openbox $H/.config/lxterminal $H/.config/zathura

# Openbox: start from the system rc.xml (it holds the key/mouse bindings), then apply DexUI 1
cp /etc/xdg/openbox/rc.xml $H/.config/openbox/rc.xml
sed -i \
  -e 's#<name>Clearlooks</name>#<name>DexUI-1</name>#' \
  -e 's#<titleLayout>[A-Z]*</titleLayout>#<titleLayout>LIMC</titleLayout>#' \
  -e 's#<animateIconify>[a-z]*</animateIconify>#<animateIconify>no</animateIconify>#' \
  -e 's#<number>4</number>#<number>1</number>#' \
  $H/.config/openbox/rc.xml
grep -q '<name>DexUI-1</name>' $H/.config/openbox/rc.xml || echo "WARN: Openbox theme not applied (rc.xml layout changed)"

cat > $H/.xinitrc <<'EOT'
exec openbox-session
EOT
# tty fallback: logging in on tty1 (when LightDM is not running) starts the desktop
cat > $H/.profile <<'EOT'
[ -z "$DISPLAY" ] && [ "$(tty)" = "/dev/tty1" ] && exec startx
EOT
# dex-settings --apply sets wallpaper, panel config, GTK settings, screen blanking, resolution
cat > $H/.config/openbox/autostart <<'EOT'
dex-settings --apply
xsetroot -cursor_name left_ptr
tint2 &
EOT
cat > $H/.config/lxterminal/lxterminal.conf <<'EOT'
[general]
fontname=DejaVu Sans Mono 10
bgcolor=rgb(18,22,29)
fgcolor=rgb(222,228,238)
scrollback=1000
cursorblinks=false
hidemenubar=true
EOT
cat > $H/.config/zathura/zathurarc <<'EOT'
set default-bg "#12161d"
set statusbar-bg "#1c222c"
set statusbar-fg "#dfe5ee"
set inputbar-bg "#1c222c"
set inputbar-fg "#dfe5ee"
EOT
cat > $H/.config/openbox/menu.xml <<'EOT'
<openbox_menu xmlns="http://openbox.org/3.4/menu"><menu id="root-menu" label="Dex Gen 1">
<item label="Files" icon="/usr/share/dex/icons/dex-files.svg"><action name="Execute"><command>pcmanfm</command></action></item>
<item label="Web" icon="/usr/share/dex/icons/dex-web.svg"><action name="Execute"><command>sh -c "netsurf-gtk3 || netsurf-gtk || netsurf"</command></action></item>
<item label="Terminal" icon="/usr/share/dex/icons/dex-terminal.svg"><action name="Execute"><command>lxterminal</command></action></item>
<item label="Text" icon="/usr/share/dex/icons/dex-text.svg"><action name="Execute"><command>mousepad</command></action></item>
<item label="Calculator" icon="/usr/share/dex/icons/dex-calc.svg"><action name="Execute"><command>galculator</command></action></item>
<item label="PDF viewer" icon="/usr/share/dex/icons/dex-pdf.svg"><action name="Execute"><command>zathura</command></action></item>
<item label="Media player" icon="/usr/share/dex/icons/dex-media.svg"><action name="Execute"><command>mpv --player-operation-mode=pseudo-gui</command></action></item>
<item label="Archives" icon="/usr/share/dex/icons/dex-archive.svg"><action name="Execute"><command>xarchiver</command></action></item>
<item label="Screenshot" icon="/usr/share/dex/icons/dex-shot.svg"><action name="Execute"><command>sh -c &quot;sleep 2; scrot ~/screenshot-%H%M%S.png&quot;</command></action></item>
<item label="Task monitor" icon="/usr/share/dex/icons/dex-tasks.svg"><action name="Execute"><command>lxterminal -e htop</command></action></item>
<item label="Volume" icon="/usr/share/dex/icons/dex-media.svg"><action name="Execute"><command>pavucontrol</command></action></item>
<separator/>
<item label="Dex Settings" icon="/usr/share/dex/icons/dex-settings.svg"><action name="Execute"><command>dex-settings</command></action></item>
<item label="Dex Recovery" icon="/usr/share/dex/icons/dex-recovery.svg"><action name="Execute"><command>dex-recovery</command></action></item>
<separator/>
<item label="Log out"><action name="Exit"/></item>
<item label="Restart"><action name="Execute"><command>doas reboot</command></action></item>
<item label="Shut down"><action name="Execute"><command>doas poweroff</command></action></item>
</menu></openbox_menu>
EOT
chown -R dex:dex $H
CHROOT

# Make sure the staged files are plain LF + executable, then show what the builder will see at /mnt
sed -i 's/\r$//' "$STAGE/dex-setup.sh" "$STAGE/dex-settings"
chmod 755 "$STAGE/dex-setup.sh" "$STAGE/dex-settings"
chmod 644 "$STAGE/wallpaper.png"
[ -s "$STAGE/dex-setup.sh" ] || { echo "ERROR: $STAGE/dex-setup.sh was not written" >&2; exit 1; }
echo "Staged files (visible as /mnt inside the image):"
ls -l "$STAGE"

# Prints a short report at the very END of the log (so it is the first thing you see when a build fails)
diagnose() {
  local r code sig id known
  echo >&2
  echo "=================== DIAGNOSTICS: copy everything from this line down ===================" >&2
  echo "target=$ARCH  branch=$BRANCH  mirror=$MIRROR_URI  kernel=${KERNEL:-lts}  runner=$(uname -m) / $(uname -r)" >&2
  echo "--- package lists the builder needs (HTTP 200 = exists) ---" >&2
  for r in main community; do
    code="$(curl -s -o /dev/null -w '%{http_code}' -L --max-time 60 "$MIRROR_URI/$BRANCH/$r/$ARCH/APKINDEX.tar.gz" || true)"
    echo "  $BRANCH/$r/$ARCH: HTTP $code" >&2
  done
  echo "--- signing key of the $ARCH package list vs keys the builder had ---" >&2
  if curl -fsL --max-time 120 "$MIRROR_URI/$BRANCH/main/$ARCH/APKINDEX.tar.gz" -o "$IDX_TMP" 2>/dev/null; then
    sig="$(tar -tzf "$IDX_TMP" 2>/dev/null | grep '^\.SIGN' | head -n1 || true)"
    echo "  list signed by: ${sig:-unknown}" >&2
    echo "  list contains alpine-base: $(tar -xzOf "$IDX_TMP" APKINDEX 2>/dev/null | grep -cx 'P:alpine-base' || true) time(s)" >&2
    id="${sig##*-}"; id="${id%.rsa.pub}"; known=no
    [ -n "$id" ] && [ -n "${KEYS_DIR:-}" ] && ls "$KEYS_DIR" 2>/dev/null | grep -q "$id" && known=yes
    case "$id" in 4a6a0840|5261cecb|6165ee59|58199dcc|616ae350) known=yes;; esac   # builder's built-in keys
    echo "  builder trusts that key: $known" >&2
  else
    echo "  could not download the package list" >&2
  fi
  if [ -n "${KEYS_DIR:-}" ] && [ -d "$KEYS_DIR" ]; then echo "  keys passed to builder: $(ls "$KEYS_DIR" | wc -l) files" >&2
  else echo "  keys passed to builder: none (built-in keys only)" >&2; fi
  echo "--- first problems in the builder output ---" >&2
  grep -nEi 'fetch|warning|untrusted|ignoring|error|no such|failed' "$AVM_LOG" | head -n 25 >&2 || true
  echo "========================================================================================" >&2
}

AVM_LOG="$PWD/avm.log"
if ! sudo ./avm/alpine-make-vm-image \
  --image-format raw \
  --image-size "$SIZE" \
  --arch "$ARCH" \
  --branch "$BRANCH" \
  "${MIRROR_ARGS[@]}" \
  "${KEYS_ARGS[@]}" \
  "${OPTS[@]}" \
  --script-chroot \
  "$OUT" -- "$STAGE/dex-setup.sh" 2>&1 | tee "$AVM_LOG"; then
  echo >&2
  echo "BUILD FAILED (the cause is in the diagnostics below, or in the first ERROR/fetch line of the builder output)." >&2
  diagnose
  exit 1
fi

echo
echo "Done: $OUT (Dex Gen 1, dex-1.build, $ARCH)"
echo "Login screen: user dex, password dex. Change it inside with: passwd"
sudo chown "$(id -u):$(id -g)" "$OUT" 2>/dev/null || true
xz -k -T0 -6 "$OUT" && echo "Small download: $OUT.xz (unpack it with ZArchiver or xz -d)"

# Stop here: anything accidentally pasted after this line is never executed
exit 0
