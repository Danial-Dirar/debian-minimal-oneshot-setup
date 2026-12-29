#!/usr/bin/python3
"""Homebox daemon (root).

Samples the machine into /run/homebox/state.json, which the dashboard and the control room read,
and carries out the few actions the control room may ask for over /run/homebox/ctl.sock:
mount or unmount a USB drive, and wake the desktop. It takes no other input.
"""
import glob, grp, json, os, re, shlex, socket, subprocess, threading, time, urllib.request

RUN = "/run/homebox"
CONF = {}
for line in open("/opt/homebox/config.env"):
    m = re.match(r"([A-Z_]+)=(.*)", line)
    if m:
        CONF[m[1]] = " ".join(shlex.split(m[2], comments=True))

lock = threading.Lock()        # one drive action at a time
sizes = {}                     # bytes per consumer on the internal disk, refreshed by du
wake_sampler = threading.Event()


def run(*cmd, timeout=6):
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout, p.stderr
    except (subprocess.TimeoutExpired, OSError) as e:
        return 124, "", str(e)


def http_ok(url):
    try:
        with urllib.request.urlopen(url, timeout=3) as r:
            return r.status < 400
    except Exception:
        return False


def usage(path):
    """(total, used, free) in bytes. df runs separately, so a hung drive cannot hang the daemon."""
    rc, out, _ = run("df", "-B1", "--output=size,used,avail", path, timeout=4)
    if rc:
        return None
    return [int(x) for x in out.split("\n")[1].split()]


def drives():
    rc, out, _ = run("lsblk", "-J", "-b", "-o", "NAME,TYPE,TRAN,FSTYPE,LABEL,UUID,SIZE,MODEL,MOUNTPOINT")
    found = []
    if rc:
        return found
    for disk in json.loads(out)["blockdevices"]:
        if disk.get("tran") != "usb":
            continue
        for part in disk.get("children") or [disk]:
            if not part.get("fstype"):
                continue
            d = {"part": part["name"], "disk": disk["name"], "fs": part["fstype"], "size": int(part["size"]),
                 "label": part.get("label") or "USB-" + (part.get("uuid") or part["name"])[:8],
                 "model": (disk.get("model") or "").strip(), "mounted": bool(part.get("mountpoint"))}
            try:
                target, d["mode"], d["health"] = open(f"/run/homebox-usb/{part['name']}").read().split("\n")[:3]
                d["label"] = os.path.basename(target)
            except (OSError, ValueError):
                pass
            if d["mounted"]:
                u = usage(part["mountpoint"])
                if u:
                    d["size"], d["used"], d["free"] = u
            found.append(d)
    return found


def measure():
    paths = {"immich": ["/srv/immich"], "files": ["/srv/files/Homebox"], "icloud": ["/srv/icloudpd"],
             "apps": ["/var/lib/docker", "/var/lib/containerd"]}
    while True:
        for name, dirs in paths.items():
            total = 0
            for d in filter(os.path.isdir, dirs):
                _, out, _ = run("nice", "-n19", "ionice", "-c3", "du", "-xsB1", d, timeout=600)
                total += int(out.split()[0]) if out else 0
            sizes[name] = total
        wake_sampler.set()
        time.sleep(600)


def read(path, default=""):
    try:
        return open(path).read().strip()
    except OSError:
        return default


def cpu_temp():
    for h in glob.glob("/sys/class/hwmon/hwmon*"):
        if read(h + "/name") in ("coretemp", "k10temp"):
            return round(int(read(h + "/temp1_input", "0")) / 1000)
    return None


def sample():
    mem = dict(re.findall(r"(\w+):\s+(\d+) kB", read("/proc/meminfo")))
    total, avail = int(mem["MemTotal"]) * 1024, int(mem["MemAvailable"]) * 1024
    bat = next(iter(glob.glob("/sys/class/power_supply/BAT*")), None)
    rc, ip, _ = run("tailscale", "ip", "-4")
    services = [{"id": "tailscale", "up": rc == 0},
                {"id": "immich", "up": http_ok("http://127.0.0.1:2283/api/server/ping"), "port": 2283}]
    if CONF.get("ENABLE_FILES", "yes") == "yes":
        services.append({"id": "files", "up": http_ok("http://127.0.0.1:8080/health"), "port": 8080})
    if CONF.get("ENABLE_ADGUARD", "yes") == "yes":
        services.append({"id": "adguard", "up": bool(run("ss", "-Hlun", "sport = :53")[1]), "port": 3000})
    for url in CONF.get("WATCH_URLS", "").split():
        services.append({"id": re.sub(r"^\w+://|/.*", "", url)[:14], "up": http_ok(url), "url": url})
    root = usage("/") or [0, 0, 0]
    used_by = {k: v for k, v in sizes.items() if k != "icloud" or v > 1e8}
    pc = None
    if CONF.get("DESKTOP_IP"):
        pc = {"name": CONF.get("DESKTOP_NAME", "desktop"), "wakeable": bool(CONF.get("DESKTOP_MAC")),
              "on": run("ping", "-c1", "-W1", CONF["DESKTOP_IP"])[0] == 0}
    return {"time": time.time(), "host": socket.gethostname(), "ip": ip.strip().split("\n")[0], "services": services,
            "pc": pc, "load": os.getloadavg()[0], "cores": os.cpu_count(), "mem": [total - avail, total],
            "temp": cpu_temp(), "uptime": float(read("/proc/uptime", "0").split()[0]),
            "battery": bat and {"pct": int(read(bat + "/capacity", "0")), "status": read(bat + "/status")},
            "ssd": {"size": root[0], "used": root[1], "free": root[2], "measured": len(sizes) == 4, "by": used_by},
            "drives": drives()}


def write(name, text, mode, group="root"):
    tmp = f"{RUN}/.{name}"
    with open(tmp, "w") as f:
        f.write(text)
    os.chown(tmp, 0, grp.getgrnam(group).gr_gid)
    os.chmod(tmp, mode)
    os.replace(tmp, f"{RUN}/{name}")


def sampler():
    while True:
        wake_sampler.clear()
        try:
            write("state.json", json.dumps(sample()), 0o644)
        except Exception as e:
            print("sample failed:", repr(e), flush=True)
        wake_sampler.wait(5)


def owners():
    """Tailscale logins that may use the control room: CONTROL_USERS, or the owner of this box."""
    while True:
        names = CONF.get("CONTROL_USERS", "").split()
        rc, out, _ = run("tailscale", "status", "--json")
        if not names and rc == 0:
            st = json.loads(out)
            user = st.get("User", {}).get(str(st["Self"].get("UserID")), {})
            names = [user["LoginName"]] if "@" in user.get("LoginName", "") else []
        write("owners", "\n".join(names), 0o640, "homebox-ctl")
        time.sleep(300 if names else 10)


def release_smb(target):
    """Let go of a drive that Samba clients still have open. False if one of them is writing to it."""
    held = False
    for proc in glob.glob("/proc/[0-9]*"):
        if not read(proc + "/comm").startswith("smbd"):      # sessions are named smbd[address]
            continue
        for link in [proc + "/cwd", *glob.glob(proc + "/fd/*")]:
            try:
                path = os.readlink(link)
                if path != target and not path.startswith(target + "/"):
                    continue
                held = True
                flags = re.search(r"flags:\s*(\d+)", read(link.replace("/fd/", "/fdinfo/"))) if "/fd/" in link else None
                if flags and int(flags[1], 8) & 3:       # O_WRONLY or O_RDWR
                    return False
            except OSError:
                pass
    if held:
        for share in (os.path.basename(target), "files"):
            run("smbcontrol", "smbd", "close-share", share)
        time.sleep(1)
    return True


def act(req):
    action, part = req.get("action"), req.get("part")
    if action == "wake":
        if not CONF.get("DESKTOP_MAC"):
            return False, "No desktop is configured."
        ok = run("/opt/homebox/wake-desktop.sh")[0] == 0
        return ok, "Wake signal sent." if ok else "The wake signal could not be sent."
    if action not in ("mount", "unmount"):
        return False, "Unknown action."
    drive = next((d for d in drives() if d["part"] == part), None)   # only USB partitions are listed
    if not drive:
        return False, "That drive is no longer connected."
    unit, name = f"homebox-usb@{part}.service", drive["label"]
    if action == "mount":
        if drive["mounted"]:
            return True, f"{name} is already mounted."
        run("systemctl", "restart", unit, timeout=125)
        ok = any(d["part"] == part and d["mounted"] for d in drives())
        return ok, f"{name} is mounted." if ok else f"{name} could not be mounted. See: journalctl -u {unit}"
    if drive["mounted"]:
        target = open(f"/run/homebox-usb/{part}").readline().strip()
        run("sync", "-f", target, timeout=120)
        # Never lazy: a drive that is being written to stays mounted.
        if not release_smb(target) or run("umount", target, timeout=60)[0]:
            return False, f"{name} is still in use. Wait for copies to finish, then try again."
    run("systemctl", "stop", unit, timeout=60)
    if not any(d["disk"] == drive["disk"] and d["mounted"] for d in drives()):
        run("smartctl", "-s", "standby,now", "/dev/" + drive["disk"], timeout=20)
        return True, f"{name} is unmounted and stopped. Safe to unplug."
    return True, f"{name} is unmounted. Another partition on the same drive is still in use."


def serve():
    path = RUN + "/ctl.sock"
    if os.path.exists(path):
        os.unlink(path)
    s = socket.socket(socket.AF_UNIX)
    s.bind(path)
    os.chown(path, 0, grp.getgrnam("homebox-ctl").gr_gid)
    os.chmod(path, 0o660)
    s.listen(8)

    def one(c):
        with c:
            c.settimeout(5)
            try:
                req = json.loads(c.recv(1024))
                with lock:
                    ok, msg = act(req)
                print(f"action {req.get('action')} {req.get('part') or ''}: {msg}", flush=True)
            except Exception as e:
                print("action failed:", repr(e), flush=True)
                ok, msg = False, "Something went wrong on the box."
            wake_sampler.set()
            c.settimeout(5)
            try:
                c.sendall(json.dumps({"ok": ok, "message": msg}).encode())
            except OSError:
                pass
    while True:
        threading.Thread(target=one, args=(s.accept()[0],), daemon=True).start()


for job in (sampler, measure, owners):
    threading.Thread(target=job, daemon=True).start()
serve()
