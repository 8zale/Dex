# Dex

**Dex Gen 1** (`dex-1.build`) is a small desktop Linux built on [Alpine Linux](https://alpinelinux.org). It ships as a ready-to-boot disk image with **DexUI 1**, a dark grey theme, and the **Grey Hour** wallpaper. It is designed to be built and run entirely from a phone.

> **Status: experimental.** The ARM64 `virt` image is the main build and the one this guide covers. The x64 and x86 builds are experimental. Expect rough edges, and expect it to be slow on phones, because they have to emulate the whole machine in software.

## Editions: VIRT and LTS

DexOS comes in two kinds of image, depending on the Linux kernel inside.

| Edition | Kernel | Made for | Status |
| --- | --- | --- | --- |
| **VIRT** | Alpine `linux-virt` | Virtual machines and emulators (QEMU, Termux, UTM, VirtualBox, VMware) | **Available** for ARM64, x64 and x86 |
| **LTS** | Alpine `linux-lts` | Real computers, flashed to a USB drive | **Available** for ARM64, x64 and x86 |

**Every image you can download today is a VIRT image.** The `virt` kernel only has drivers for emulated hardware, so it is **not meant to be flashed to a real PC or board**. It will likely lack Wi-Fi, graphics and input drivers there.

The LTS edition is meant to add what real hardware needs: the `linux-lts` kernel, `linux-firmware`, a UEFI bootloader and Wi-Fi support. See [LTS edition](#lts-edition-planned) below.

## What's inside

| Part | What you get |
| --- | --- |
| Base | Alpine Linux v3.25, UEFI boot, 8 GB raw disk |
| Kernel | `linux-virt` (VIRT edition) |
| Login | LightDM graphical login with the Grey Hour background |
| Desktop | Openbox window manager, tint2 panel, DexUI 1 theme |
| Apps | Files (PCManFM), Web (NetSurf), Terminal, Text (Mousepad), Calculator, PDF viewer (Zathura), Media player (mpv), Archives, Screenshot, Task monitor (htop), Volume control |
| Dex Settings | Switches for animations, panel transparency, wallpaper, the panel and a minimal session, plus **Lite mode** |
| Dex Recovery | Full-screen tool for disk checks, file recovery (TestDisk), disk info and a terminal |
| Networking | Plain Alpine networking (DHCP on `eth0`), no NetworkManager |

There is **no Chromium**, to keep the image small and fast. NetSurf is the browser.

**Login:** user `dex`, password `dex`. The root account is locked, and admin tasks use `doas`. Change the password after first boot with `passwd`.

## Downloads

The `download` folder has one text file per architecture, plus a note to read first. All of them are VIRT images.

| File | For |
| --- | --- |
| `Read before downloading` | Start here |
| `ARM64.txt` | ARM64 VIRT (phones, Apple Silicon, ARM servers) |
| `x86_64 (x64).txt` | 64-bit PC VIRT, for virtual machines |
| `x86 (x32).txt` | 32-bit PC VIRT, for virtual machines |

## Build it with GitHub Actions (no computer needed)

Three workflows live in `.github/workflows/`:

| Workflow file | Builds |
| --- | --- |
| `build.dex.yml` | ARM64 VIRT (the main image) |
| `build.dex.x64.yml` | x64 VIRT (experimental) |
| `build.dex.x86.yml` | x86 VIRT (experimental) |

1. Open the **Actions** tab, choose the workflow for your architecture, and tap **Run workflow**. On a phone, switch your browser to **Desktop site** so the button appears.
2. Wait for the run to finish. The ARM64 build takes roughly 20 to 40 minutes.
3. Open the finished run, scroll to **Artifacts**, and download the image. For ARM64 it's called `dex-gen1`.
4. **Unzip it first.** The download is a zip, and inside it is `dex-gen1.img.xz`.
5. **Then unpack the `.xz`** to get `dex-gen1.img` (about 8 GB).

### Unpacking the download

There are two layers, a zip and then an `.xz`, and each tool handles only its own layer. An `.xz` tool needs the `.xz` file, so it can't open the zip you downloaded.

| Tool | Zip | .xz |
| --- | --- | --- |
| Termux | `unzip dex-gen1.zip` | `xz -dk dex-gen1.img.xz` |
| Linux and macOS | `unzip dex-gen1.zip` | `xz -dk dex-gen1.img.xz` |
| Windows | [7-Zip](https://www.7-zip.org) | [7-Zip](https://www.7-zip.org) |
| Browser (optional) | [ZIP Extract](https://emn178.github.io/online-tools/zip/extract/) | [XZ Extract](https://emn178.github.io/online-tools/xz/extract/) |

The browser tools by emn178 work locally and don't upload your file. Use the XZ extractor only **after** you have the `.xz` out of the zip. An 8 GB result is large for a browser tab, so it may fail on a phone or a low-memory computer, and a desktop tool is safer.

If your archive app says a file is corrupt, extract it in Termux or 7-Zip before giving up. The file is usually fine.

```sh
pkg install -y unzip xz-utils
unzip dex-gen1.zip
xz -dk dex-gen1.img.xz
```

Keep the `.xz` as your clean copy. Resetting Dex means unpacking a fresh `.img` from it.

### Build the ARM64 image on your own Linux machine

Run this on Ubuntu or Debian with `sudo`, about 12 GB free, and loop or `nbd` support:

```sh
sudo modprobe nbd max_part=16
bash build-dex-img.sh
```

The output is `dex-gen1.img` and `dex-gen1.img.xz`. Set `SIZE=16G` before the command for a bigger disk. The script builds an `aarch64` VIRT image.

## Run the ARM64 VIRT image

### On Android with Termux and a VNC viewer

```sh
pkg install -y qemu-system-aarch64-headless
cd /path/to/folder/with/the/image
termux-wake-lock
qemu-system-aarch64 -M virt -cpu cortex-a72 -smp 2 -m 1536 \
 -accel tcg,thread=multi \
 -bios $PREFIX/share/qemu/edk2-aarch64-code.fd \
 -drive if=none,file=dex-gen1.img,format=raw,id=hd0 \
 -device virtio-blk-pci,drive=hd0 \
 -device virtio-gpu-pci \
 -device qemu-xhci,id=xhci \
 -device usb-kbd,bus=xhci.0 \
 -device usb-tablet,bus=xhci.0 \
 -netdev user,id=n0 -device virtio-net-pci,netdev=n0 \
 -vnc :0
```

Then connect a VNC viewer app (bVNC or RealVNC) to `127.0.0.1`, port `5900`. The first boot takes several minutes on a phone. Stop QEMU with **Ctrl+C** in Termux.

Add `-serial mon:stdio` and `-display none` to see the boot text in Termux instead of VNC.

### On a PC or Mac

You need `qemu-system-aarch64` and an ARM64 UEFI firmware file (`QEMU_EFI.fd` or `edk2-aarch64-code.fd`):

```sh
qemu-system-aarch64 -M virt -cpu max -smp 2 -m 2G \
 -bios QEMU_EFI.fd \
 -drive if=none,file=dex-gen1.img,format=raw,id=hd0 \
 -device virtio-blk-pci,drive=hd0 \
 -device virtio-gpu-pci -device qemu-xhci -device usb-kbd -device usb-tablet \
 -netdev user,id=n0 -device virtio-net-pci,netdev=n0
```

This works much faster on an ARM computer, such as an Apple Silicon Mac, with a hardware accelerator (`-accel hvf` on macOS or `-accel kvm` on ARM Linux, with `-cpu host`). A normal x86 PC has to emulate everything, which is slow.

To make a qcow2 copy:

```sh
qemu-img convert -p -f raw -O qcow2 -c dex-gen1.img dex-gen1.qcow2
```

### VirtualBox, VMware and other VM apps

The `.img` is a raw disk, so you can convert it to the format your VM app expects with `qemu-img`:

```sh
qemu-img convert -p -f raw -O vdi   dex-gen1.img dex-gen1.vdi      # VirtualBox
qemu-img convert -p -f raw -O vmdk  dex-gen1.img dex-gen1.vmdk     # VMware
qemu-img convert -p -f raw -O vhdx  dex-gen1.img dex-gen1.vhdx     # Hyper-V
qemu-img convert -p -f raw -O qcow2 -c dex-gen1.img dex-gen1.qcow2 # QEMU, UTM
```

VirtualBox can also convert it itself: `VBoxManage convertfromraw dex-gen1.img dex-gen1.vdi --format VDI`.

**Match the image to your computer.** Converting the disk changes its format, not the processor it was built for. The ARM64 image only runs natively on an ARM computer:

| Your computer | What to use |
| --- | --- |
| Apple Silicon Mac | The ARM64 image in VirtualBox (7.1 or newer), VMware Fusion, UTM or Parallels |
| Windows on ARM | The ARM64 image in VirtualBox 7.2 (experimental) |
| Normal x86 PC | VirtualBox and VMware Workstation can't run ARM64 VMs. Use the x64 VIRT image instead, or QEMU emulation (slow) |

Create the VM like this:

1. Make a new Linux VM with a **64-bit Arm** type (or 64-bit x86 for the x64 image), 2 GB of RAM and 2 CPUs.
2. Turn on **EFI (UEFI)**. The image can't boot without it.
3. Attach the converted disk as an **existing disk**. Don't add an ISO.
4. Use NAT networking. If the screen stays black, try a different graphics controller.

### Limbo (Android)

The ARM build of Limbo can start the image only if it can load a UEFI firmware file, and not every Limbo build exposes that option. If it stops at the message "Guest has not initialized the display", use the Termux method above.

## LTS edition (planned)

The LTS edition is for **real computers**. It is not built yet, and this is what it is meant to change from the VIRT images:

- **Kernel:** `linux-lts` instead of `linux-virt`.
- **Firmware:** `linux-firmware`, so Wi-Fi and graphics have the firmware files they need.
- **Boot:** an x86_64 image with a UEFI bootloader.
- **Wi-Fi:** `wpa_supplicant`, since NetworkManager isn't included.

When LTS images exist, flashing one to a USB drive will work like this:

1. On a computer, unpack the `.xz` to the `.img`.
2. Write the `.img` to a USB drive of at least 8 GB with [balenaEtcher](https://etcher.balena.io), or with Rufus in **DD Image mode**. This erases the drive, so pick the right one.
3. Turn **Secure Boot off** in the PC's settings. Alpine's bootloader isn't signed.
4. Boot the PC from the USB drive in UEFI mode, using its boot menu (often F12, F10 or Esc).

Hardware varies a lot, and the first LTS images will be experimental.

## Using Dex

- **Right-click the desktop** for the application menu.
- **Panel buttons** at the bottom left open Files, Terminal, Web, Text and Dex Settings.
- **Dex Settings** has simple switches for animations, panel transparency, the wallpaper picture, the panel, and a minimal session that starts nothing after login. **Lite mode** turns the heavy effects off in one tap, which helps on slow devices.
- **Dex Recovery** is in the menu and handles disk checks and file recovery. It runs inside Dex, so it can't help if Dex won't boot. In that case, unpack a fresh copy of the image.
- **Reset** by replacing `dex-gen1.img` with a fresh copy from the `.xz`. Copy out anything you need first.

## Troubleshooting

| Problem | What to try |
| --- | --- |
| Boot screen says SeaBIOS and hangs | The emulator started an x86 machine. Use an ARM64 machine type `virt` with UEFI. |
| "Guest has not initialized the display" | No UEFI firmware was loaded, so nothing ran. Pass the firmware with `-bios`. |
| Build fails with `mkfs.fat: unable to open /dev/nbdXp1` | Reload the module with partition support: `sudo modprobe -r nbd; sudo modprobe nbd max_part=16`. |
| Build fails with "no such package" | A package isn't in the Alpine release set in the script (`--branch v3.25`). Remove it, or change the branch. |
| Pointer moves but nothing reacts to clicks | The guest has no input devices. Use a build with udev enabled, and attach the keyboard and tablet to the USB controller as in the commands above. |
| Cursor is too big | Add `export XCURSOR_SIZE=16` to `~/.config/openbox/environment`, then log out and in. |
| Archive app says the download is corrupt | Extract it in Termux or 7-Zip (see above). The file is usually fine. |
| VIRT image won't work on a real PC | That's expected. VIRT images are for virtual machines. Wait for the LTS edition. |

## Repository layout

```
build-dex-img.sh            builds the ARM64 VIRT image (Alpine, theme, apps, Dex Settings)
grey-hour.png               the Grey Hour wallpaper
download/                   download notes for each architecture
.github/workflows/
  build.dex.yml             ARM64 VIRT build
  build.dex.x64.yml         x64 VIRT build
  build.dex.x86.yml         x86 VIRT build
```

## Credits and licenses

- [Alpine Linux](https://alpinelinux.org) and every package in the image keep their own licenses.
- The image is assembled with [alpine-make-vm-image](https://github.com/alpinelinux/alpine-make-vm-image).
