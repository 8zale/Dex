#!/usr/bin/env bash
# Dex Gen 1 (version dex-1.build): Rootless ARM64 disk image builder (.img)
# Runs completely without sudo, loop devices, kpartx, or chroot!
# Uses QEMU user/system emulation or userspace ext4/FAT32 tools (mtools, e2fsprogs mkfs.ext4 -d, sfdisk).
set -euo pipefail

SIZE="8G"
OUT_IMG="${OUT_IMG:-dex-gen1.img}"
ALPINE_VER="3.21.3"
ALPINE_BRANCH="v3.21"
ALPINE_URL="https://dl-cdn.alpinelinux.org/alpine/${ALPINE_BRANCH}/releases/aarch64/alpine-minirootfs-${ALPINE_VER}-aarch64.tar.gz"
WORK_DIR="$(pwd)/dex-rootless-work"

echo "[1/7] Checking rootless userspace tools..."
MISSING=()
for cmd in curl tar xz truncate sfdisk mkfs.fat mcopy mkfs.ext4 qemu-system-aarch64; do
  command -v "$cmd" >/dev/null 2>&1 || MISSING+=("$cmd")
done

if [ "${#MISSING[@]}" -gt 0 ]; then
  echo "Missing required userspace tools: ${MISSING[*]}"
  echo "Install them once (or in Termux/proot/user env) without needing root during build:"
  echo "  Ubuntu/Debian: apt install -y curl xz-utils fdisk dosfstools mtools e2fsprogs qemu-system-arm qemu-efi-aarch64"
  echo "  Termux:        pkg install -y curl xz-utils util-linux dosfstools mtools e2fsprogs qemu-system-aarch64-headless"
  exit 1
fi

rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR/rootfs" "$WORK_DIR/esp/EFI/BOOT"

echo "[2/7] Downloading Alpine Linux aarch64 minirootfs (no root required)..."
curl -fL "$ALPINE_URL" -o "$WORK_DIR/minirootfs.tar.gz"
tar -xzf "$WORK_DIR/minirootfs.tar.gz" -C "$WORK_DIR/rootfs"

# Configure DNS & repositories in rootfs
cp /etc/resolv.conf "$WORK_DIR/rootfs/etc/resolv.conf" 2>/dev/null || printf "nameserver 1.1.1.1
nameserver 8.8.8.8
" > "$WORK_DIR/rootfs/etc/resolv.conf"
cat > "$WORK_DIR/rootfs/etc/apk/repositories" <<EOF
https://dl-cdn.alpinelinux.org/alpine/${ALPINE_BRANCH}/main
https://dl-cdn.alpinelinux.org/alpine/${ALPINE_BRANCH}/community
EOF

echo "[3/7] Writing Dex Gen 1 branding, desktop config, icons, and recovery app..."
cat > "$WORK_DIR/rootfs/root/dex-setup.sh" <<'CHROOT'
#!/bin/sh
set -e
NAME="Dex Gen 1"; VER="dex-1.build"

echo dex > /etc/hostname
cat > /etc/os-release <<EOF
NAME="$NAME"
PRETTY_NAME="$NAME ($VER)"
ID=dex
VERSION_ID=$VER
HOME_URL=""
EOF
printf '
  %s  (%s)
  Type "startx" if the desktop does not open.

' "$NAME" "$VER" > /etc/motd
printf '%s
' "$NAME $VER" > /etc/dex-release

# Create dex user & configure doas
adduser -D -s /bin/sh dex
echo "dex:dex" | chpasswd
echo "root:dex" | chpasswd
addgroup dex wheel 2>/dev/null || true
addgroup dex video 2>/dev/null || true
addgroup dex input 2>/dev/null || true
apk update
apk add --no-cache doas linux-virt openrc alpine-base
echo "permit nopass :wheel" > /etc/doas.d/dex.conf
sed -i "s#^tty1::.*#tty1::respawn:/sbin/getty 38400 tty1#" /etc/inittab

# Lightweight desktop + system apps
apk add --no-cache xorg-server xf86-input-libinput mesa-dri-gallium eudev   openbox tint2 pcmanfm featherpad lxterminal feh ristretto   netsurf networkmanager font-dejavu   galculator zathura zathura-pdf-mupdf mpv xarchiver scrot lxappearance   network-manager-applet alsa-utils alsa-plugins-pulse pulseaudio pavucontrol   e2fsprogs parted testdisk util-linux htop python3

rc-update add devfs sysinit 2>/dev/null || true
rc-update add dmesg sysinit 2>/dev/null || true
rc-update add mdev sysinit 2>/dev/null || true
rc-update add udev sysinit 2>/dev/null || true
rc-update add hwdrivers sysinit 2>/dev/null || true
rc-update add modules boot 2>/dev/null || true
rc-update add sysctl boot 2>/dev/null || true
rc-update add hostname boot 2>/dev/null || true
rc-update add bootmisc boot 2>/dev/null || true
rc-update add networking boot 2>/dev/null || true
rc-update add networkmanager default 2>/dev/null || true
rc-update add alsa default 2>/dev/null || true
rc-update add killprocs shutdown 2>/dev/null || true
rc-update add mount-ro shutdown 2>/dev/null || true

# Generated wallpaper & SVG icons
mkdir -p /usr/share/dex/icons
python3 - <<'PY'
import zlib, struct
w, h = 1280, 720
rows = []
for y in range(h):
    row = bytearray([0]); t = y / h
    for x in range(w):
        dx, dy = (x - w/2) / w, (y - h/2) / h
        v = max(0.0, 1 - (dx*dx + dy*dy) * 1.6)
        row += bytes((int((22+40*t)*(0.6+0.4*v)), int((28+30*t)*(0.6+0.4*v)), int((52+70*t)*(0.6+0.4*v))))
    rows.append(bytes(row))
def chunk(tag, d):
    c = struct.pack(">I", len(d)) + tag + d
    return c + struct.pack(">I", zlib.crc32(tag + d) & 0xffffffff)
open("/usr/share/dex/wallpaper.png", "wb").write(b"PNG

"
    + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
    + chunk(b"IDAT", zlib.compress(b"".join(rows), 9)) + chunk(b"IEND", b""))
ACC = {"files": "#4f8cff", "recovery": "#ff6b6b", "terminal": "#2ed3a0", "web": "#ffb347", "text": "#9b7bff", "disks": "#5ad1e6",
       "calc": "#ffd166", "pdf": "#ef476f", "media": "#06d6a0", "archive": "#a78bfa", "shot": "#4cc9f0", "tasks": "#80ed99"}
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
}
for n, c in ACC.items():
    open(f"/usr/share/dex/icons/dex-{n}.svg", "w").write(
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><rect x="2" y="2" width="60" height="60" rx="16" fill="{c}"/>{G[n]}</svg>')
PY

cat > /usr/local/bin/dex-install-chromium <<'EOF'
#!/bin/sh
doas apk add chromium && echo "Installed. Run: chromium --no-sandbox"
EOF
chmod +x /usr/local/bin/dex-install-chromium

# Recovery environment
apk add --no-cache python3-tkinter tk 2>/dev/null || apk add --no-cache py3-tkinter tk
cat > /usr/local/bin/dex-recovery <<'EOF'
#!/usr/bin/env python3
import tkinter as tk, subprocess
BG, ROW, HOV, FG, SUB = "#1a2550", "#243166", "#34468f", "#f2f4ff", "#aab4e6"
VER = "Dex Gen 1  |  dex-1.build"

def term(cmd):
    subprocess.Popen(["lxterminal", "-e", "sh", "-c",
                      cmd + '; printf "\nPress Enter to close."; read _'])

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
            ("#2ed3a0", "R", "Repair disk", "Check and fix file system errors", lambda: term("doas fsck -f -y /dev/vda2 || doas fsck -f -y /dev/vda1")),
            ("#4f8cff", "F", "Recover files", "Find deleted files with TestDisk", lambda: term("doas testdisk")),
            ("#5ad1e6", "D", "View disks", "Show drives and partitions", lambda: term("lsblk")),
            ("#9b7bff", ">_", "Terminal", "Advanced fixes", lambda: subprocess.Popen(["lxterminal"])),
            ("#f2f4ff", "~", "Restart", "Reboot this device", lambda: subprocess.Popen(["doas", "reboot"])),
        ], back=True)

App().mainloop()
EOF
chmod +x /usr/local/bin/dex-recovery

H=/home/dex; mkdir -p $H/.config/openbox $H/.config/tint2
cat > $H/.xinitrc <<'EOF'
feh --bg-fill /usr/share/dex/wallpaper.png &
tint2 &
nm-applet &
exec openbox-session
EOF
cat > $H/.profile <<'EOF'
[ -z "$DISPLAY" ] && [ "$(tty)" = "/dev/tty1" ] && exec startx
EOF
cat > $H/.config/tint2/tint2rc <<'EOF'
panel_items = TSC
panel_position = bottom center horizontal
panel_size = 100% 40
background_color = #12182c 90
task_text = 1
font_color = #e8ecff 100
time1_format = %H:%M
launcher_icon_size = 28
EOF
cat > $H/.config/openbox/menu.xml <<'EOF'
<openbox_menu xmlns="http://openbox.org/3.4/menu"><menu id="root-menu" label="Dex Gen 1">
<item label="Files" icon="/usr/share/dex/icons/dex-files.svg"><action name="Execute"><command>pcmanfm</command></action></item>
<item label="Web (light)" icon="/usr/share/dex/icons/dex-web.svg"><action name="Execute"><command>sh -c "netsurf-gtk3 || netsurf-gtk || netsurf"</command></action></item>
<item label="Terminal" icon="/usr/share/dex/icons/dex-terminal.svg"><action name="Execute"><command>lxterminal</command></action></item>
<item label="Chromium" icon="/usr/share/dex/icons/dex-web.svg"><action name="Execute"><command>chromium --no-sandbox --disable-gpu --disable-extensions</command></action></item>
<item label="Text" icon="/usr/share/dex/icons/dex-text.svg"><action name="Execute"><command>featherpad</command></action></item>
<item label="Calculator" icon="/usr/share/dex/icons/dex-calc.svg"><action name="Execute"><command>galculator</command></action></item>
<item label="PDF viewer" icon="/usr/share/dex/icons/dex-pdf.svg"><action name="Execute"><command>zathura</command></action></item>
<item label="Media player" icon="/usr/share/dex/icons/dex-media.svg"><action name="Execute"><command>mpv --player-operation-mode=pseudo-gui</command></action></item>
<item label="Archives" icon="/usr/share/dex/icons/dex-archive.svg"><action name="Execute"><command>xarchiver</command></action></item>
<item label="Screenshot" icon="/usr/share/dex/icons/dex-shot.svg"><action name="Execute"><command>sh -c &quot;sleep 2; scrot ~/screenshot-%H%M%S.png&quot;</command></action></item>
<item label="Task monitor" icon="/usr/share/dex/icons/dex-tasks.svg"><action name="Execute"><command>lxterminal -e htop</command></action></item>
<item label="Volume" icon="/usr/share/dex/icons/dex-media.svg"><action name="Execute"><command>pavucontrol</command></action></item>
<item label="Appearance" icon="/usr/share/dex/icons/dex-text.svg"><action name="Execute"><command>lxappearance</command></action></item>
<item label="Dex Recovery" icon="/usr/share/dex/icons/dex-recovery.svg"><action name="Execute"><command>dex-recovery</command></action></item>
<item label="Log out"><action name="Exit"/></item>
</menu></openbox_menu>
EOF
chown -R dex:dex $H

cat > /etc/fstab <<'EOF'
LABEL=DEX_ROOT / ext4 defaults,noatime 0 1
LABEL=DEX_ESP /boot/efi vfat defaults 0 2
EOF
CHROOT
chmod +x "$WORK_DIR/rootfs/root/dex-setup.sh"

echo "[4/7] Running dex-setup.sh inside rootless userspace (proot/qemu-user)..."
if command -v proot >/dev/null 2>&1; then
  QEMU_ARGS=""
  if [ "$(uname -m)" != "aarch64" ] && command -v qemu-aarch64-static >/dev/null 2>&1; then
    QEMU_ARGS="-q qemu-aarch64-static"
  elif [ "$(uname -m)" != "aarch64" ] && command -v qemu-aarch64 >/dev/null 2>&1; then
    QEMU_ARGS="-q qemu-aarch64"
  fi
  proot $QEMU_ARGS -0 -r "$WORK_DIR/rootfs" -b /dev -b /proc -b /sys /bin/sh /root/dex-setup.sh
else
  echo "ERROR: 'proot' is needed to run apk & dex-setup.sh without root."
  echo "Install proot (Ubuntu/Debian: apt install -y proot | Termux: pkg install -y proot) and re-run."
  exit 1
fi

echo "[5/7] Building UEFI boot files..."
mkdir -p "$WORK_DIR/rootfs/boot/efi"
if [ -f "$WORK_DIR/rootfs/boot/vmlinuz-virt" ]; then
  cp "$WORK_DIR/rootfs/boot/vmlinuz-virt" "$WORK_DIR/esp/vmlinuz-virt"
  cp "$WORK_DIR/rootfs/boot/initramfs-virt" "$WORK_DIR/esp/initramfs-virt"
  cat > "$WORK_DIR/esp/startup.nsh" <<'EOF'
mlinuz-virt initrd=\initramfs-virt root=LABEL=DEX_ROOT rw quiet console=tty0 console=ttyAMA0
EOF
fi

echo "[6/7] Packing rootless GPT disk image ($OUT_IMG, size=$SIZE) without loop devices..."
# Partition layout (1 MiB aligned):
#   Partition 1 (EFI System Partition): sector 2048 .. 264191 (128 MiB)
#   Partition 2 (Root ext4):            sector 264192 .. end
rm -f "$OUT_IMG"
truncate -s 8G "$OUT_IMG"

sfdisk "$OUT_IMG" <<'EOF'
label: gpt
unit: sectors

start=2048, size=262144, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name="EFI System"
start=264192, type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, name="Dex Root"
EOF

# Build standalone FAT32 ESP image (128 MiB) using mkfs.fat + mcopy (zero root!)
ESP_IMG="$WORK_DIR/esp.img"
truncate -s 128M "$ESP_IMG"
mkfs.fat -F 32 -n "DEX_ESP" "$ESP_IMG" >/dev/null
mcopy -s -i "$ESP_IMG" "$WORK_DIR/esp/"* ::/ 2>/dev/null || true

# Fixed 8G image layout (8 GiB = 8589934592 bytes)
ROOT_OFFSET_BYTES=$((264192 * 512))
# Leave 1 MiB at end for backup GPT header
ROOT_BYTES=$((8589934592 - ROOT_OFFSET_BYTES - 1048576))
ROOT_BLOCKS=$((ROOT_BYTES / 1024))

# Build standalone ext4 image populated directly from rootfs using mkfs.ext4 -d (zero root!)
ROOT_IMG="$WORK_DIR/root.img"
truncate -s "$ROOT_BYTES" "$ROOT_IMG"
mkfs.ext4 -F -L "DEX_ROOT" -d "$WORK_DIR/rootfs" "$ROOT_IMG" "${ROOT_BLOCKS}k" >/dev/null

# Splice ESP and Root partitions directly into GPT image via dd (zero loop/kpartx!)
dd if="$ESP_IMG" of="$OUT_IMG" bs=512 seek=2048 conv=notrunc status=none
dd if="$ROOT_IMG" of="$OUT_IMG" bs=512 seek=264192 conv=notrunc status=none

echo "[7/7] Cleaning up temporary files..."
rm -rf "$WORK_DIR"

echo
echo "Done: $OUT_IMG (Dex Gen 1, dex-1.build) built 100% rootless!"
echo "Login screen: user dex, password dex (desktop starts after you sign in)."
xz -k -T0 -6 "$OUT_IMG" && echo "Compressed archive ready: ${OUT_IMG}.xz"
