#!/usr/bin/env python3
"""App icon sources. Writes native/Icon/<option>/{light,dark,tinted}.svg and
renders 1024 PNGs with rsvg-convert (brew install librsvg). The SVGs are the
source of truth; never hand-edit the PNGs.

    python3 native/Icon/make_icons.py            # all options
    python3 native/Icon/make_icons.py --mockups  # also home-screen mockups
    python3 native/Icon/make_icons.py --install=c-stride  # the chosen icon -> AppIcon
"""
import os, subprocess, sys, base64

HERE = os.path.dirname(os.path.abspath(__file__))
# Brand tokens (pwa/src/styles.css): aubergine, ochre (dark accent), cream, dark paper.
AUB, AUB_DEEP, AUB_LIFT = "#57417f", "#3a2a58", "#7b63a8"
OCHRE, OCHRE_DEEP = "#e6b04a", "#c99530"
CREAM, INK_DARK = "#fcfbfd", "#16131c"

def svg(body, bg=None):
    back = ""
    if bg == "light":
        back = f'''<defs><linearGradient id="g" x1="0" y1="0" x2="0" y2="1">
<stop offset="0" stop-color="#644b90"/><stop offset="1" stop-color="{AUB_DEEP}"/></linearGradient></defs>
<rect width="1024" height="1024" fill="url(#g)"/>'''
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">{back}{body}</svg>\n'

# ---- A. Summit: the climb. Mountain running and progressive overload in one
# shape: an ochre peak in front of a lighter one, snow on the summit.
def summit(fg, back, cap):
    return f'''
<path d="M560 800 L724 470 Q744 432 764 470 L908 800 Z" fill="{back}" stroke="{back}" stroke-width="36" stroke-linejoin="round"/>
<path d="M150 800 L466 236 Q490 196 514 236 L830 800 Z" fill="{fg}" stroke="{fg}" stroke-width="36" stroke-linejoin="round"/>
<path d="M466 236 Q490 196 514 236 L580 354 L536 330 L490 372 L444 330 L400 354 Z" fill="{cap}" stroke="{cap}" stroke-width="20" stroke-linejoin="round"/>
'''

# ---- B. Lap plate: a weight plate face-on (disc and hub) inside an open lap
# ring: the lift and the run, the ring closing as the week is done.
def plate(ring, disc, hub):
    return f'''
<path d="M512 160 A352 352 0 1 1 263 263" fill="none" stroke="{ring}" stroke-width="92" stroke-linecap="round"/>
<circle cx="512" cy="512" r="196" fill="{disc}"/>
<circle cx="512" cy="512" r="62" fill="{hub}"/>
'''

# ---- C. Stride: two forward chevrons, momentum. Running pace and the next
# set, the one mark that says "keep going".
def build(a, b, c):
    return f'''
<path d="M248 272 L488 512 L248 752" fill="none" stroke="{a}" stroke-width="128" stroke-linecap="round" stroke-linejoin="round"/>
<path d="M536 272 L776 512 L536 752" fill="none" stroke="{c}" stroke-width="128" stroke-linecap="round" stroke-linejoin="round"/>
'''

OPTIONS = {
    "a-summit": {
        "title": "A · Summit",
        "light": svg(summit(OCHRE, AUB_LIFT, CREAM), "light"),
        "dark": svg(summit(OCHRE, "#5b4a7a", CREAM)),
        "tinted": svg(summit("#ffffff", "#7a7a7a", "#d0d0d0")),
    },
    "b-lap-plate": {
        "title": "B · Lap plate",
        "light": svg(plate(OCHRE, CREAM, "#4a3670"), "light"),
        "dark": svg(plate(OCHRE, "#f3f1f6", "#1f1d24")),
        "tinted": svg(plate("#ffffff", "#a0a0a0", "#000000")),
    },
    "c-stride": {
        "title": "C · Stride",
        "light": svg(build(CREAM, None, OCHRE), "light"),
        "dark": svg(build("#f3f1f6", None, OCHRE)),
        "tinted": svg(build("#a0a0a0", None, "#ffffff")),
    },
}

def render(src, dst, size=1024):
    subprocess.run(["rsvg-convert", "-w", str(size), "-h", str(size), "-o", dst, src], check=True)

def b64(path):
    return base64.b64encode(open(path, "rb").read()).decode()

def mockup(key, title):
    """A home-screen page, light and dark side by side, plus the icon at 60 px."""
    d = os.path.join(HERE, key)
    W, H = 1500, 1180
    others = ["#e8e3d9", "#cfe0e8", "#e7d3d3", "#d6e4d1", "#e3dcef", "#f1e2c9", "#d8d8de", "#cbd9e9",
              "#e9d7c7", "#d3e6e3", "#e4d5e6"]
    others_dark = ["#3a3a40", "#2f3a44", "#43333a", "#33403a", "#3b3548", "#4a3e2c", "#38383e", "#2e3848",
                   "#47392e", "#2f4442", "#41354a"]
    names = ["Calendar", "Photos", "Maps", "Weather", "Notes", "Music", "Settings", "Mail", "Clock", "Health", "Fitness"]
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="{W}" height="{H}" viewBox="0 0 {W} {H}">',
           f'<rect width="{W}" height="{H}" fill="#f4f2f7"/>',
           f'<text x="40" y="64" font-family="Helvetica Neue, Helvetica, Arial" font-size="38" font-weight="700" fill="#302b3a">{title}</text>']
    for col, mode in enumerate(["light", "dark"]):
        ox, oy, pw, ph = 40 + col * 560, 100, 520, 1040
        wall = ("#c9bfe0", "#efe7f6") if mode == "light" else ("#141019", "#2b2238")
        out.append(f'<defs><linearGradient id="w{mode}" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{wall[0]}"/><stop offset="1" stop-color="{wall[1]}"/></linearGradient>'
                   f'<clipPath id="sq{mode}"><rect width="168" height="168" rx="38"/></clipPath></defs>')
        out.append(f'<rect x="{ox}" y="{oy}" width="{pw}" height="{ph}" rx="64" fill="url(#w{mode})" stroke="#111" stroke-width="10"/>')
        label = "#1c1c1e" if mode == "light" else "#f2f2f7"
        cells = [None] * 16
        cells[5] = "ours"
        k = 0
        for i in range(16):
            r, c = divmod(i, 4)
            x, y = ox + 34 + c * 122, oy + 110 + r * 150
            s = 92 / 168
            out.append(f'<g transform="translate({x} {y}) scale({s})">')
            if cells[i] == "ours":
                if mode == "dark":
                    out.append(f'<rect width="168" height="168" rx="38" fill="#1f1d24"/>')
                img = b64(os.path.join(d, f"{mode}.png"))
                out.append(f'<image width="168" height="168" clip-path="url(#sq{mode})" xlink:href="data:image/png;base64,{img}"/>')
                name = "Strength"
            else:
                fill = (others if mode == "light" else others_dark)[k % len(others)]
                out.append(f'<rect width="168" height="168" rx="38" fill="{fill}"/>')
                name = names[k % len(names)]
                k += 1
            out.append('</g>')
            out.append(f'<text x="{x + 46}" y="{y + 116}" text-anchor="middle" font-family="Helvetica Neue, Helvetica, Arial" font-size="15" fill="{label}">{name}</text>')
        # dock
        out.append(f'<rect x="{ox + 24}" y="{oy + ph - 150}" width="{pw - 48}" height="120" rx="40" fill="{"#ffffff" if mode == "light" else "#000000"}" fill-opacity="0.35"/>')
    # actual size and tinted
    tx = 1170
    out.append(f'<text x="{tx}" y="160" font-family="Helvetica Neue, Helvetica, Arial" font-size="24" fill="#302b3a">At 60 px</text>')
    for j, mode in enumerate(["light", "dark", "tinted"]):
        y = 190 + j * 110
        if mode != "light":
            out.append(f'<rect x="{tx}" y="{y}" width="60" height="60" rx="13.5" fill="#1f1d24"/>')
        img = b64(os.path.join(d, f"{mode}.png"))
        out.append(f'<defs><clipPath id="s60{mode}"><rect x="{tx}" y="{y}" width="60" height="60" rx="13.5"/></clipPath></defs>')
        if mode == "tinted":
            out.append(f'<image x="{tx}" y="{y}" width="60" height="60" opacity="0.9" clip-path="url(#s60{mode})" xlink:href="data:image/png;base64,{img}"/>')
        else:
            out.append(f'<image x="{tx}" y="{y}" width="60" height="60" clip-path="url(#s60{mode})" xlink:href="data:image/png;base64,{img}"/>')
        out.append(f'<text x="{tx + 80}" y="{y + 38}" font-family="Helvetica Neue, Helvetica, Arial" font-size="22" fill="#302b3a">{mode}</text>')
    big = b64(os.path.join(d, "light.png"))
    out.append(f'<defs><clipPath id="big"><rect x="{tx}" y="560" width="280" height="280" rx="63"/></clipPath></defs>')
    out.append(f'<image x="{tx}" y="560" width="280" height="280" clip-path="url(#big)" xlink:href="data:image/png;base64,{big}"/>')
    out.append('</svg>')
    path = os.path.join(d, "mockup.svg")
    open(path, "w").write("\n".join(out))
    subprocess.run(["rsvg-convert", "-o", os.path.join(d, "mockup.png"), path], check=True)

def install(key):
    """Render one option into the app's AppIcon set (light opaque; dark and
    tinted with transparent backgrounds, as iOS 18 expects)."""
    import json
    d = os.path.join(HERE, "..", "App", "Resources", "Assets.xcassets", "AppIcon.appiconset")
    for f in os.listdir(d):
        if f.endswith(".png"):
            os.remove(os.path.join(d, f))
    for mode in ("light", "dark", "tinted"):
        render(os.path.join(HERE, key, f"{mode}.svg"), os.path.join(d, f"icon-{mode}.png"))
    images = [{"filename": "icon-light.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}]
    for mode in ("dark", "tinted"):
        images.append({"appearances": [{"appearance": "luminosity", "value": mode}],
                       "filename": f"icon-{mode}.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"})
    json.dump({"images": images, "info": {"author": "xcode", "version": 1}}, open(os.path.join(d, "Contents.json"), "w"), indent=2)
    print("installed", key)

def main():
    for key, o in OPTIONS.items():
        d = os.path.join(HERE, key)
        os.makedirs(d, exist_ok=True)
        for mode in ("light", "dark", "tinted"):
            p = os.path.join(d, f"{mode}.svg")
            open(p, "w").write(o[mode])
            render(p, os.path.join(d, f"{mode}.png"))
        if "--mockups" in sys.argv:
            mockup(key, o["title"])
        print("wrote", key)
    for arg in sys.argv:
        if arg.startswith("--install="):
            install(arg.split("=", 1)[1])

if __name__ == "__main__":
    main()
