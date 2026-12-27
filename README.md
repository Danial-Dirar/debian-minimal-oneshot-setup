# debian-oneshot-installer

Plug in, boot, walk away. A USB stick that turns an old laptop into an always-on **home box**:

- **Debian 13**, minimal, no desktop, with automatic security updates.
- **Tailscale** with a **subnet router**, so your home LAN is reachable from anywhere, even behind CGNAT.
- **Wake-on-LAN relay**: wake your sleeping desktop from anywhere (Moonlight's *Wake* button works).
- **Immich**: your own iCloud Photos, with automatic iPhone/Android backup over Tailscale.
- **Portrait status dashboard** on the laptop screen.
- Laptop-as-server settings: keeps running with the lid closed, battery charge limit, zram swap, rotated console.

It is the official Debian netinst ISO (signature-checked) plus a preseed file and a small first-boot script. Nothing is downloaded from unofficial mirrors.

> ⚠️ **Booting this stick erases the internal disk of the machine after a 10-second menu.** Label the stick. Don't leave it plugged into a PC you care about.

## How it works
| Stage | What happens |
|---|---|
| Boot menu | "Homebox AUTO install" is the default after 10 s (UEFI and BIOS) |
| Installer | Preseeded: no questions. `pick-disk.sh` picks the largest internal non-USB disk; if none is found, the installer asks |
| End of install | `late.sh` copies `homebox/` to `/opt/homebox`, sets portrait console + lid/logind settings, and forces a password change |
| First boot | `firstboot.sh` on tty1 installs Docker, Tailscale and Immich, starts the helpers, and shows a **Tailscale login QR code** |
| After that | tty1 shows the dashboard; log in on tty2 (Ctrl+Alt+F2) or over SSH |

## Use
```bash
cp config.env.example config.env     # fill in user, timezone, desktop IP/MAC, LAN subnet, …
./build-usb.sh                       # -> build/homebox.iso  (needs curl, gpg, xorriso, openssl)
sudo ./write-usb.sh /dev/sdX         # refuses non-USB disks, asks you to type the device name
```
Then boot the laptop from the stick: one-time boot menu, usually F12 / F9 / Esc.

`config.env` is git-ignored. It holds your network details, and it ends up only on the stick. The temporary password and Wi-Fi password are removed from the installed copy.

## After the first boot
1. Scan the QR code on the laptop screen to add it to your tailnet.
2. Tailscale admin console > Machines > *homebox* > **Edit route settings**: approve the subnet route.
3. Open `http://<homebox-tailscale-ip>:2283`, create the Immich admin account, and install the Immich app on the phone.
4. In Immich > Administration > Settings > Machine Learning, either turn it off, or point it at an `immich-machine-learning` container on a PC with a GPU. On 4 GB RAM it is disabled by default (`docker compose --profile ml up -d` enables it locally).
5. Give the desktop a DHCP reservation on the router so its IP never changes.

## Wake-on-LAN from anywhere: why this works
Magic packets don't cross the internet, and behind CGNAT you can't port-forward. The home box advertises the LAN subnet over Tailscale and keeps a **permanent ARP entry** for the desktop (`wol-arp.sh`). A packet sent to the desktop's LAN IP from anywhere on the tailnet reaches the box, and the box puts it on the wire to the desktop's MAC address, even while the desktop is off. Moonlight sends its wake packets to the host's LAN IP, so its Wake button just works. On the box itself: `wake-desktop`.

The desktop still needs Wake-on-LAN enabled in the BIOS and in the OS (`ethtool -s <nic> wol g`, persistent via NetworkManager).

## Files
| File | Role |
|---|---|
| `build-usb.sh` | Download + verify the Debian ISO, add preseed/homebox, set the boot menu default, repack |
| `write-usb.sh` | Safe `dd` to a USB stick |
| `preseed.cfg.in` | Debian installer answers (template) |
| `homebox/pick-disk.sh` | Chooses the install disk inside the installer |
| `homebox/late.sh` | End-of-install tweaks in the new system |
| `homebox/firstboot.sh` | Docker, Tailscale, Immich, helpers (runs once, retries until done) |
| `homebox/status.sh` | Dashboard panel (machines, services, battery, temps) |
| `homebox/wol-arp.sh`, `wake-desktop.sh` | Wake-on-LAN relay |
| `homebox/battery.sh` | Charge limit via `charge_control_end_threshold` |
| `homebox/docker-guard.sh` | Firewall rules so LAN hosts cannot reach containers |
| `homebox/dash.tmux.conf` | Locked tmux config for the console dashboard |
| `homebox/units/*.service` | systemd units |

## Tested
- The build was tested on Arch-based CachyOS: the ISO keeps both the BIOS and UEFI El Torito images, and the hybrid MBR is intact.
- The full unattended install has not been VM-tested yet; it was first run on real hardware (11th-gen i3 laptop, 4 GB RAM, 256 GB SSD).

## Security notes
- **Immich** is published on `127.0.0.1` only and reached over the tailnet with `tailscale serve`. It starts only after Tailscale is logged in, so nobody on the LAN can claim the admin account first.
- **`docker-guard.sh`** (runs before `docker.service`): Debian 13 ships Docker Engine older than v28. On those versions, LAN neighbours can reach "127.0.0.1-only" ports, and can route straight to container IPs (this box forwards packets as a subnet router). The guard drops non-loopback packets to `127.0.0.0/8` and blocks forwarded traffic into Docker bridges. First boot stops Immich if the guard isn't active.
- **Check from another LAN machine after install:** `curl -m 5 http://<homebox-lan-ip>:2283` must fail.
- The **dashboard** runs as the unprivileged `homebox-dash` user in a tmux with every key unbound, so there's no shell on the console. The login user is not in the `docker` group.
- **No default password.** A random temporary password is generated if none is set, and changing it is forced at first login. `SSH_PUBKEY` gives key-only SSH.
- The **Debian ISO** is verified with `gpgv` against a one-key keyring pinned to the Debian CD signing key fingerprint.
