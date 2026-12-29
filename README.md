<div align="center">

<img src="assets/banner.svg" alt="debian-minimal-oneshot-setup: plug in, boot, walk away. One USB stick turns an old laptop into an always-on homelab box." width="100%">

![Debian 13](https://img.shields.io/badge/Debian-13_trixie-A81D33?logo=debian&logoColor=white)
![Tailscale](https://img.shields.io/badge/Tailscale-subnet_router-242424?logo=tailscale&logoColor=white)
![Immich](https://img.shields.io/badge/Immich-photo_cloud-4250AF?logo=immich&logoColor=white)
![AdGuard Home](https://img.shields.io/badge/AdGuard_Home-DNS-68BC71?logo=adguard&logoColor=white)
![Docker](https://img.shields.io/badge/Docker-compose-2496ED?logo=docker&logoColor=white)
![UEFI + BIOS](https://img.shields.io/badge/boot-UEFI_%2B_BIOS-555)

</div>

---

## What you get

| | Feature | |
|---|---|---|
| 🐧 | **Debian 13, minimal** | No desktop, ~200 MB RAM idle, automatic security updates |
| 🔐 | **Tailscale** + subnet router | Your whole home LAN reachable from anywhere, even behind CGNAT. No port forwarding |
| ⚡ | **Wake-on-LAN relay** | Wake your sleeping desktop from anywhere. Moonlight's *Wake* button just works |
| 📸 | **Immich** | Your own iCloud Photos: automatic iPhone/Android backup, timeline, albums, map |
| 🛡️ | **AdGuard Home** | Ad/tracker-blocking DNS for the whole LAN and every Tailscale device |
| 📟 | **Portrait status dashboard** | The laptop screen shows machines, services, battery and temps |
| 🔋 | **Laptop-as-server tweaks** | Lid closed = keeps running, battery charge limit, zram swap, rotated console |

Built from the **official Debian netinst ISO**, signature-checked against the pinned Debian CD key, plus a preseed file and a first-boot script. Nothing comes from unofficial mirrors.

> [!WARNING]
> **Booting this stick erases the internal disk of that machine** after a 10-second boot menu.
> Label the stick. Unplug it once the install is done.

---

## Quick start

```bash
git clone https://github.com/Danial-Dirar/debian-minimal-oneshot-setup.git
cd debian-minimal-oneshot-setup
cp config.env.example config.env      # user, timezone, network, desktop IP/MAC, …
./build-usb.sh                        # -> build/homebox.iso   (curl, gpg, gpgv, xorriso, openssl, python3)
sudo ./write-usb.sh /dev/sdX          # refuses non-USB disks, asks you to type the device name
```

Plug the stick into the target machine, open the one-time boot menu (F12 / F9 / Esc), and pick the USB. Then walk away.

> [!IMPORTANT]
> The installer can't ask questions, so pick the network in `config.env`:
> - **`NETWORK=ethernet`**: plug the cable in **before** booting. USB-Ethernet adapters work.
> - **`NETWORK=wifi`**: set `WIFI_SSID` and `WIFI_PASSWORD` (8–63 chars). The build refuses otherwise.

---

## How it works

```text
 USB boot ──► Debian installer (preseeded, zero questions)
               ├─ pick-disk.sh  → largest internal, non-USB disk
               └─ late.sh       → copies homebox/ to /opt/homebox, portrait console,
                                  lid/logind settings, forced password change
      ▼
 First boot ──► firstboot.sh  (on the laptop screen, retries until done)
               ├─ zram, Docker, firewall guard
               ├─ Tailscale ──► shows a login QR code: scan it with your phone
               ├─ Immich (loopback only, exposed to the tailnet via `tailscale serve`)
               ├─ AdGuard Home (DNS :53 for LAN + tailnet, admin UI tailnet-only)
               └─ Wake-on-LAN relay, battery limit
      ▼
 Every boot ──► portrait dashboard on tty1 · login on tty2 (Ctrl+Alt+F2) or SSH
```

## After the install

1. **Scan the QR code** on the laptop screen. The box joins your tailnet.
2. In the Tailscale admin console: **Machines › homebox › Edit route settings**, and approve the subnet route.
3. Open **`http://<homebox-tailscale-ip>:2283`**, create the Immich admin account, and install the Immich app on your phone.
4. **Machine learning** (faces, smart search) is off by default on 4 GB RAM. Either:
   - enable it locally with `sudo docker compose --profile ml up -d` in `/opt/immich`, or
   - point Immich at an `immich-machine-learning` container on a PC with a GPU.
5. Give your desktop a **DHCP reservation** on the router, so its IP never changes.
6. **AdGuard Home**: the admin password is in `/root/adguard-admin.txt` (UI: `http://<homebox-tailscale-ip>:3000`). Point clients at it:
   - **Tailscale devices, anywhere:** admin console › DNS › add the box's Tailscale IP as a nameserver, and enable *Override local DNS*.
   - **Whole LAN:** set the box's LAN IP as DNS in the router's DHCP settings. If the box is down, LAN DNS is down too, so keep a fallback in mind.

### Add Wi-Fi later (backup for Ethernet)
```bash
sudo nmcli --ask device wifi connect "<SSID>"
```
NetworkManager prefers Ethernet automatically (lower route metric) and falls back to Wi-Fi when the cable is gone.

---

## Wake-on-LAN from anywhere

Magic packets don't cross the internet, and behind CGNAT you can't port-forward. So:

```text
 phone (anywhere) ──Tailscale──► homebox ──LAN──► desktop NIC (powered off, listening)
                                  │
                                  └─ advertises the LAN subnet and keeps a PERMANENT ARP
                                     entry for the desktop, so packets for its LAN IP still
                                     go out to its MAC while it's off
```

Moonlight sends its wake packets to the host's LAN IP, so its **Wake** button works from anywhere. On the box itself, run `wake-desktop`.

The desktop still needs Wake-on-LAN enabled in the **BIOS** and the **OS** (`ethtool -s <nic> wol g`, made persistent with NetworkManager).

---

## Security

- **AdGuard Home**: the setup wizard binds to `127.0.0.1` and the script finishes it with a random admin password, so nobody on the LAN can claim it. Only DNS (`:53`) is open to the LAN.
- **Immich** is published on `127.0.0.1` only. It starts only after Tailscale is logged in, so nobody on the LAN can claim the admin account first.
- **`docker-guard.sh`**: Debian 13 ships Docker Engine older than v28. On those versions, LAN neighbours can reach "127.0.0.1-only" ports and route straight to container IPs (this box forwards packets). The guard drops both paths, and first boot stops Immich if the guard isn't active.
  - Check from another LAN machine: `curl -m 5 http://<homebox-lan-ip>:2283` must **fail**.
- **Dashboard** runs as the unprivileged `homebox-dash` user in a tmux with every key unbound, so there's no shell on the console. The login user is **not** in the `docker` group.
- **No default password.** A random temporary password is generated if none is set, and changing it is forced at first login. `SSH_PUBKEY` gives key-only SSH.
- `config.env` is **git-ignored** and ends up only on the stick. The temporary password and Wi-Fi password are removed from the installed copy.

## Troubleshooting

| Symptom | Fix |
|---|---|
| "Invalid passphrase" loop in the installer | No cable and no Wi-Fi in `config.env`. Plug in Ethernet, *Go Back* › *Configure the network*. Or rebuild with `NETWORK=wifi` |
| Console rotated the wrong way | `echo 3 \| sudo tee /sys/class/graphics/fbcon/rotate_all`, then set `fbcon=rotate:3` in `/etc/default/grub` and run `sudo update-grub` |
| `TLS handshake timeout` pulling images | Broken ISP IPv6. First boot now detects this and switches to IPv4 only (`/etc/sysctl.d/90-homebox-no-ipv6.conf`) |
| First boot stopped with an error | It retries on every boot. Watch it on tty1, or run `journalctl -u homebox-firstboot -b` |

## Files

| File | Role |
|---|---|
| `build-usb.sh` | Download + verify the Debian ISO, add preseed and homebox, set the boot default, repack (BIOS + UEFI) |
| `write-usb.sh` | Safe `dd` to a USB stick |
| `preseed.cfg.in` | Debian installer answers (template) |
| `homebox/pick-disk.sh` | Picks the install disk inside the installer |
| `homebox/late.sh` | End-of-install tweaks in the new system |
| `homebox/firstboot.sh` | zram, Docker, Tailscale, Immich, helpers (runs once, retries until done) |
| `homebox/status.sh`, `dash.tmux.conf` | Portrait dashboard |
| `homebox/wol-arp.sh`, `wake-desktop.sh` | Wake-on-LAN relay |
| `homebox/docker-guard.sh` | Firewall rules so LAN hosts can't reach containers |
| `homebox/adguard.sh` | AdGuard Home: host-network DNS, loopback-only wizard finished by script, UI via `tailscale serve` |
| `homebox/battery.sh` | Charge limit via `charge_control_end_threshold` |
| `homebox/units/*.service` | systemd units |

## Tested on

- **ASUS VivoBook X515EA**: Intel Core i3 11th gen, 4 GB RAM, 256 GB SSD, USB-Ethernet adapter. Battery charge limit supported.
- Built on CachyOS (Arch). Debian 13.8 netinst.

---

<sub>Banner icons from [Simple Icons](https://simpleicons.org) (CC0). Debian, Tailscale, Immich and Docker names and logos are trademarks of their respective owners; this project is not affiliated with them.</sub>
