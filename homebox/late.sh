#!/bin/sh
# Runs inside the Debian installer at the end, with the new system mounted at /target.
# Copies the homebox setup in, enables the first-boot service, and applies settings
# that need no network.
set -e
. /cdrom/homebox/config.env

mkdir -p /target/opt/homebox
cp -r /cdrom/homebox/. /target/opt/homebox/
chmod 600 /target/opt/homebox/config.env
# Secrets only the installer needed: don't keep them on the installed system.
sed -i -e '/^TEMP_PASSWORD=/d' -e '/^WIFI_PASSWORD=/d' /target/opt/homebox/config.env
chmod +x /target/opt/homebox/*.sh
cp /target/opt/homebox/units/*.service /target/etc/systemd/system/
# The dashboard runs as its own unprivileged user (no sudo, no docker, no login shell).
in-target useradd --system --create-home --home-dir /var/lib/homebox-dash --shell /usr/sbin/nologin homebox-dash
cp /target/opt/homebox/dash.tmux.conf /target/var/lib/homebox-dash/.tmux.conf
in-target chown homebox-dash:homebox-dash /var/lib/homebox-dash/.tmux.conf
# The dashboard reads its settings from here; no secrets are left in the file at this point.
in-target chown root:homebox-dash /opt/homebox/config.env
chmod 640 /target/opt/homebox/config.env
in-target systemctl enable homebox-firstboot.service

# tty1 belongs to the setup log, then to the dashboard. Log in on tty2 (Ctrl+Alt+F2) or via SSH.
in-target systemctl disable getty@tty1.service || true

# Portrait console, never blank the screen, short boot menu.
sed -i "s/^GRUB_CMDLINE_LINUX_DEFAULT=.*/GRUB_CMDLINE_LINUX_DEFAULT=\"quiet fbcon=rotate:${ROTATE:-1} consoleblank=0\"/" /target/etc/default/grub
sed -i 's/^GRUB_TIMEOUT=.*/GRUB_TIMEOUT=1/' /target/etc/default/grub
in-target update-grub

# Keep running with the lid closed.
mkdir -p /target/etc/systemd/logind.conf.d
printf '[Login]\nHandleLidSwitch=ignore\nHandleLidSwitchExternalPower=ignore\nHandleLidSwitchDocked=ignore\n' \
  > /target/etc/systemd/logind.conf.d/homebox.conf

# Bigger console font for a small portrait screen.
sed -i 's/^FONTFACE=.*/FONTFACE="Terminus"/; s/^FONTSIZE=.*/FONTSIZE="8x16"/' /target/etc/default/console-setup || true

# SSH: key-only if a public key was given.
if [ -n "${SSH_PUBKEY:-}" ]; then
  mkdir -p "/target/home/$USERNAME/.ssh"
  printf '%s\n' "$SSH_PUBKEY" > "/target/home/$USERNAME/.ssh/authorized_keys"
  in-target chown -R "$USERNAME:$USERNAME" "/home/$USERNAME/.ssh"
  chmod 700 "/target/home/$USERNAME/.ssh"; chmod 600 "/target/home/$USERNAME/.ssh/authorized_keys"
  printf 'PasswordAuthentication no\nKbdInteractiveAuthentication no\n' > /target/etc/ssh/sshd_config.d/10-homebox.conf
fi

# The temporary password must be changed at first login.
in-target chage -d 0 "$USERNAME"
