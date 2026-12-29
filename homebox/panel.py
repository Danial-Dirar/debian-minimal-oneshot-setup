#!/usr/bin/python3
"""Dashboard panels for the laptop screen: `panel.py status` and `panel.py storage`.

Draws /run/homebox/state.json with plain ANSI colours. Pixel art uses half blocks: one character
cell is two square pixels, stacked.
"""
import json, os, sys, time

ESC = "\033["
COL = {"k": 30, "r": 31, "g": 32, "y": 33, "b": 34, "m": 35, "c": 36, "w": 37,
       "K": 90, "R": 91, "G": 92, "Y": 93, "B": 94, "M": 95, "C": 96, "W": 97}


# The bundled font has slim bar cells in the private use area; other fonts get plain blocks.
SLIM = "DASH_FONT=" not in open("/opt/homebox/config.env").read()
CELL = "\ue008" if SLIM else "█"


def ink(color, text):
    return f"{ESC}0;{COL[color]}m{text}{ESC}0m"


def pixels(rows):
    """Rows of colour letters ('.' = empty) to half-block lines. Backgrounds have 8 colours only,
    so of two different pixels the bright one becomes the foreground."""
    if len(rows) % 2:
        rows = rows + ["." * len(rows[0])]
    out = []
    for top, low in zip(rows[::2], rows[1::2]):
        line = ""
        for a, b in zip(top, low):
            if a == b:
                line += " " if a == "." else ink(a, "█")
            elif b == "." or a == ".":
                line += ink(a, "▀") if b == "." else ink(b, "▄")
            else:
                fg, bg, ch = (b, a, "▄") if b.isupper() else (a, b, "▀")
                line += f"{ESC}0;{COL[fg]};{COL[bg.lower()] + 10}m{ch}{ESC}0m"
        out.append(line)
    return out


FONT = {"H": ["x..x", "x..x", "xxxx", "x..x", "x..x"], "O": ["xxxx", "x..x", "x..x", "x..x", "xxxx"],
        "M": ["x...x", "xx.xx", "x.x.x", "x...x", "x...x"], "E": ["xxxx", "x...", "xxx.", "x...", "xxxx"],
        "B": ["xxx.", "x..x", "xxx.", "x..x", "xxx."], "X": ["x..x", "x..x", ".xx.", "x..x", "x..x"]}


def logo():
    rows = []
    for y in range(5):
        rows.append(".".join("".join(("C" if y < 2 else "c") if p == "x" else "." for p in FONT[ch][y]) for ch in "HOMEBOX"))
    return pixels(rows + ["." * len(rows[0])])


def size(n):
    g = n / 2 ** 30
    return f"{g / 1024:.2f} TB" if g >= 1000 else f"{g:.0f} GB" if g >= 10 else f"{g:.1f} GB"


def bar(frac, width, color):
    eighths = max(1 if frac > 0 else 0, round(min(frac, 1) * width * 8))
    full, part = divmod(eighths, 8)
    text = CELL * full + (chr(0xE000 + part) if part and SLIM else "▌" if part else "")
    return ink(color, text) + ink("K", "·" * (width - full - bool(part)))


def status(s, cols, rows, tick):
    out = ["", *(" " + line for line in logo()), ""]
    up = int(s["uptime"])
    out.append(" " + ink("W", time.strftime("%a %d %b  %H:%M")) + ink("K", f"   up {up // 86400}d {up % 86400 // 3600}h"))
    out.append("")

    def light(name, ok, text, color=None):
        led = ink("G" if ok else "R", "●") if ok else ink("R", "●" if tick % 2 else "○")
        out.append(f" {led} {ink('w', f'{name:<13}')}{ink(color or ('g' if ok else 'R'), text)}")
    if s["pc"]:
        on = s["pc"]["on"]
        out.append(f" {ink('G' if on else 'K', '●' if on else '○')} {ink('w', s['pc']['name'][:12].ljust(13))}{ink('g' if on else 'K', 'on' if on else 'asleep')}")
    for v in s["services"]:
        text = s["ip"] if v["id"] == "tailscale" and v["up"] else "up" if v["up"] else "down"
        light(v["id"][:12], v["up"], text)
    out.append("")
    w = min(16, cols - 26)

    def meter(name, frac, text, warn=.8):
        out.append(f"   {ink('w', f'{name:<7}')}{bar(frac, w, 'R' if frac > .92 else 'Y' if frac > warn else 'c')} {ink('w', text)}")
    meter("load", s["load"] / s["cores"], f"{s['load']:.2f}", 1)
    meter("memory", s["mem"][0] / s["mem"][1], f"{s['mem'][0] / 2**30:.1f}/{s['mem'][1] / 2**30:.1f}G")
    if s["temp"] is not None:
        meter("temp", s["temp"] / 100, f"{s['temp']}°C")
    if s["battery"]:
        b = s["battery"]
        out.append(f"   {ink('w', 'power  ')}{bar(b['pct'] / 100, w, 'g' if b['status'] != 'Discharging' else 'Y')} {ink('w', str(b['pct']) + '%')}")
    return out


NAMES = [("immich", "M", "photos"), ("files", "C", "files"), ("icloud", "B", "icloud"), ("apps", "Y", "apps")]


def scene(s, tick):
    """A tiny server shelf: one lamp per service, the cat asleep on top, a box for every USB drive."""
    art = [["."] * 34 for _ in range(18)]

    def put(x, y, sprite):
        for j, line in enumerate(sprite):
            for i, p in enumerate(line):
                if p != " " and 0 <= y + j < 18 and 0 <= x + i < 34:
                    art[y + j][x + i] = p
    breathe = tick % 4 < 2
    put(2, 2 if breathe else 3, ["  Y   Y      ", "  YYYYY      ", "  YyYyY YYYY ", "  YYYYYYYYYYY", "  YYYYYYYYYYY"] if breathe else
        ["  Y   Y      ", "  YYYYY      ", "  YyYyYYYYYY ", "  YYYYYYYYYYY"])
    put(14, 6 if tick % 6 < 3 else 5, ["Y", "Y"] if tick % 6 < 3 else ["Y", "Y", "Y"])
    if tick % 6 < 4:
        put(17 + tick % 3, 2 - tick % 3, ["WWW", "..W", ".W.", "WWW"] if tick % 3 == 0 else ["WW", ".W", "WW"])
    put(1, 7, ["wwwwwwwwwwwwwwwwww"] + ["wbbbbbbbbbbbbbbbbw", "wbbbbbbbbbbbbbbbbw", "wwwwwwwwwwwwwwwwww"] * 3)
    lamps = [v["up"] for v in s["services"]][:6]
    for i, ok in enumerate(lamps):
        on = ok and (tick + i * 2) % 7 != 0
        put(3 + 3 * (i % 2), 8 + 3 * (i // 2), ["G" if on else "g" if ok else "R" if tick % 2 else "r"])
    for u in range(3):
        put(10, 8 + 3 * u, ["".join("C" if (tick * 3 + u * 5 + i) % 5 == 0 else "c" for i in range(7))])
    for i, d in enumerate(s["drives"][:2]):
        y = 12 - 5 * i
        lamp = ("G" if tick % 3 else "g") if d["mounted"] else "K"
        put(21, y, ["wwwwwwwwwww", "wKKKKKKKKKw", "wKKKKKKK" + lamp + "Kw", "wKKKKKKKKKw", "wwwwwwwwwww"])
    put(0, 17, ["y" * 34])
    return pixels(["".join(r) for r in art])


def storage(s, cols, rows, tick):
    art = scene(s, tick) if cols >= 96 else []
    left = cols - (36 if art else 1)
    ssd, drives = s["ssd"], s["drives"]
    total = ssd["size"] + sum(d["size"] for d in drives)
    used = ssd["used"] + sum(d.get("used", 0) for d in drives)
    out = [" " + ink("C", "STORAGE ") + ink("W", size(total)) + ink("w", " connected") + ink("K", "   ") +
           ink("w", f"{size(used)} used   {size(ssd['free'] + sum(d.get('free', 0) for d in drives))} free")]
    # One strip for everything connected, in the colours of the rows below.
    system = max(0, ssd["used"] - sum(ssd["by"].values()))
    parts = [(c, ssd["by"].get(k, 0)) for k, c, _ in NAMES] + [("w", system), (None, ssd["free"])]
    for d in drives:
        parts += [("G", d.get("used", 0)), (None, d["size"] - d.get("used", 0))]
    strip, w = "", left - 2
    room = w - sum(1 for c, v in parts if v)
    for c, v in parts:
        if v:
            strip += ink(c or "K", (CELL if c else "·") * (1 + int(room * v / total)))
    out += [" " + strip, ""]
    bw = max(10, left - 46)

    def line(name, color, u, t, note=""):
        frac = u / t if t else 0
        pct = "<1%" if 0 < frac < .01 else f"{frac * 100:.0f}%"
        out.append(f" {ink(color, '■')} {ink('W', name[:10].ljust(11))}{bar(frac, bw, color)} {ink('w', f'{size(u):>7} / {size(t):<7}')} {ink('w', f'{pct:>4}')} {ink('K', note)}")
    for key, color, name in NAMES:
        if key in ssd["by"]:
            line("immich" if key == "immich" else name, color, ssd["by"][key], ssd["size"])
    if ssd["measured"]:
        line("system", "w", system, ssd["size"])
    else:
        out.append(ink("K", "   measuring the internal disk..."))
    for d in drives:
        if d["mounted"] and "used" in d:
            line(d["label"], "G", d["used"], d["size"], "" if d.get("mode") == "rw" else "read-only")
        else:
            out.append(f" {ink('K', '■')} {ink('w', d['label'][:10].ljust(11))}{ink('K', f'asleep, {size(d["size"])}. Mount it from the control room.')}")
    if not drives:
        out.append(f" {ink('K', '□ no USB drive connected')}")
    if art:
        out = [f"{(out[i] if i < len(out) else '')}{ESC}{left + 2}G{art[i]}" if i < len(art) else out[i] for i in range(max(len(out), len(art)))]
    return out


def main():
    view, tick = {"status": status, "storage": storage}[sys.argv[1]], 0
    sys.stdout.write(f"{ESC}?25l{ESC}2J")
    while True:
        cols, rows = os.get_terminal_size()
        try:
            s = json.load(open("/run/homebox/state.json"))
            lines = view(s, cols, rows, tick)
            if time.time() - s["time"] > 60:
                lines[0] = " " + ink("R", "No fresh data: homeboxd has stopped.")
        except (OSError, ValueError):
            lines = ["", ink("K", " starting...")]
        # Clear each row first, then draw it: art is placed with a cursor jump.
        body = "".join(f"{ESC}{i + 1};1H{ESC}0m{ESC}K{lines[i] if i < len(lines) else ''}" for i in range(rows))
        sys.stdout.write(body)
        sys.stdout.flush()
        tick += 1
        time.sleep(1)


main()
