#!/usr/bin/env bash
# Dex Gen 1 (version dex-1.build): lightweight ARM64 disk image (.img) for phone emulators
# (Limbo PC Emulator, UTM-style QEMU apps). Built on Alpine Linux: tiny, fast, ARM64 = quickest to emulate on a phone.
# Run on Ubuntu/Debian/Codespaces with sudo. Needs ~6 GB free disk. Output: dex-gen1.img
# NOTE: untested. If loop/nbd devices are blocked in your environment, run on a real Linux PC or VM instead.
set -euo pipefail

SIZE="${SIZE:-8G}"  # raw .img: size of the virtual disk
sudo apt update
sudo apt install -y xz-utils qemu-utils qemu-user-static binfmt-support e2fsprogs dosfstools \
  parted kpartx git curl util-linux

[ -d avm ] || git clone --depth 1 https://github.com/alpinelinux/alpine-make-vm-image.git avm

# --- script that runs INSIDE the new image (the branding, theme and apps live here) ---
cat > dex-setup.sh <<'CHROOT'
#!/bin/sh
set -e
NAME="Dex Gen 1"; VER="dex-1.build"

# Branding (overwrites Alpine's identity)
echo dex > /etc/hostname
cat > /etc/os-release <<EOF
NAME="$NAME"
PRETTY_NAME="$NAME ($VER)"
ID=dex
VERSION_ID=$VER
HOME_URL=""
EOF
printf '\n  %s  (%s)\n  Type "startx" if the desktop does not open.\n\n' "$NAME" "$VER" > /etc/motd
printf '%s\n' "$NAME $VER" > /etc/dex-release

# User; you sign in manually on tty1, then the desktop starts
adduser -D -s /bin/sh dex
echo "dex:dex" | chpasswd
# Non-root: lock the root account (no password login); dex uses doas (wheel) for admin tasks
sed -i 's#^root:[^:]*:#root:*:#' /etc/shadow
addgroup dex wheel 2>/dev/null || true
addgroup dex video 2>/dev/null || true
addgroup dex input 2>/dev/null || true
apk add doas && echo "permit nopass :wheel" > /etc/doas.d/dex.conf
sed -i "s#^tty1::.*#tty1::respawn:/sbin/getty 38400 tty1#" /etc/inittab

# Lightweight desktop + system apps (kept small so it stays smooth in an emulator)
apk add xorg-server xf86-input-libinput mesa-dri-gallium eudev \
  openbox tint2 pcmanfm featherpad lxterminal feh ristretto \
  netsurf chromium networkmanager font-dejavu \
  galculator zathura zathura-pdf-mupdf mpv xarchiver scrot lxappearance \
  network-manager-applet alsa-utils alsa-plugins-pulse pulseaudio pavucontrol \
  e2fsprogs parted testdisk util-linux htop python3
rc-update add udev sysinit 2>/dev/null || true
rc-update add networkmanager default 2>/dev/null || true
rc-update add alsa default 2>/dev/null || true

# Graphical login screen (LightDM) with the Dex wallpaper; the desktop starts after you sign in
apk add lightdm lightdm-gtk-greeter dbus elogind polkit-elogind
rc-update add dbus default 2>/dev/null || true
rc-update add elogind default 2>/dev/null || true
rc-update add lightdm default 2>/dev/null || true
mkdir -p /etc/lightdm
cat > /etc/lightdm/lightdm.conf <<'EOF'
[Seat:*]
greeter-session=lightdm-gtk-greeter
user-session=openbox
allow-guest=false
EOF
cat > /etc/lightdm/lightdm-gtk-greeter.conf <<'EOF'
[greeter]
background=/usr/share/dex/wallpaper.png
indicators=~host;~spacer;~clock;~spacer;~power
EOF

# Generated wallpaper (pure python, no extra libs)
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
open("/usr/share/dex/wallpaper.png", "wb").write(b"\x89PNG\r\n\x1a\n"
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

# Optional heavier browser, installed on demand (Chromium = open-source base of Chrome)
cat > /usr/local/bin/dex-install-chromium <<'EOF'
#!/bin/sh
doas apk add chromium && echo "Installed. Run: chromium --no-sandbox"
EOF
chmod +x /usr/local/bin/dex-install-chromium

# Recovery environment: full-screen graphical app (Python + Tk), Dex Gen 1 style
apk add python3-tkinter tk 2>/dev/null || apk add py3-tkinter tk
cat > /usr/local/bin/dex-recovery <<'EOF'
#!/usr/bin/env python3
import tkinter as tk, subprocess
BG, ROW, HOV, FG, SUB = "#1a2550", "#243166", "#34468f", "#f2f4ff", "#aab4e6"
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
            ("#2ed3a0", "R", "Repair disk", "Check and fix file system errors", lambda: term("doas fsck -f -y /dev/vda2 || doas fsck -f -y /dev/vda1")),
            ("#4f8cff", "F", "Recover files", "Find deleted files with TestDisk", lambda: term("doas testdisk")),
            ("#5ad1e6", "D", "View disks", "Show drives and partitions", lambda: term("lsblk")),
            ("#9b7bff", ">_", "Terminal", "Advanced fixes", lambda: subprocess.Popen(["lxterminal"])),
            ("#f2f4ff", "~", "Restart", "Reboot this device", lambda: subprocess.Popen(["doas", "reboot"])),
        ], back=True)

App().mainloop()
EOF
chmod +x /usr/local/bin/dex-recovery

# Desktop session: dark panel, wallpaper, menu with Dex icons
H=/home/dex; mkdir -p $H/.config/openbox $H/.config/tint2
cat > $H/.xinitrc <<'EOF'
exec openbox-session
EOF
cat > $H/.config/openbox/autostart <<'EOF'
feh --bg-fill /usr/share/dex/wallpaper.png &
tint2 &
nm-applet &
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
CHROOT
chmod +x dex-setup.sh

sudo ./avm/alpine-make-vm-image \
  --image-format raw \
  --image-size "$SIZE" \
  --arch aarch64 \
  --branch v3.25 \
  --boot-mode UEFI \
  --serial-console \
  --script-chroot \
  dex-gen1.img -- ./dex-setup.sh

echo
echo "Done: dex-gen1.img (Dex Gen 1, dex-1.build)"
echo "Login screen: user dex, password dex (desktop starts after you sign in). Change it inside with: passwd"
sudo chown "$USER" dex-gen1.img 2>/dev/null || true
xz -k -T0 -6 dex-gen1.img && echo "Small download: dex-gen1.img.xz (unpack it on the phone with ZArchiver)"
