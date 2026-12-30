"""ตัดช็อต + ข้อความเคลื่อนไหว + ผสมเสียง -> MP4 1080x1920"""
import math, shutil
import numpy as np
from PIL import Image, ImageDraw, ImageOps
from . import media, sounds, textth
from .db import ROOT
from .media import SR

W, H, FPS = 1080, 1920, 30
END = 2.0
# ลุค: head/box = พาดหัว, sub = ซับ, acc = ป้าย
LOOKS = {
    "tag":   dict(name="ป้ายเหลือง", font="Kanit SemiBold", head="14213A", box="FFE100", sub="FFFFFF", acc="E4002B", acct="FFFFFF", r=10, music="bright"),
    "soft":  dict(name="การ์ดขาวนุ่ม", font="Mitr SemiBold", head="4A3340", box="FFFFFF", sub="FFFFFF", acc="F7D9DF", acct="4A3340", r=36, music="soft"),
    "tech":  dict(name="ไอทีเข้ม", font="Kanit Medium", head="FFFFFF", box="101B2D", sub="FFFFFF", acc="39D0FF", acct="08121F", r=4, music="cool"),
    "fresh": dict(name="สดใส", font="Mitr SemiBold", head="FFFFFF", box="0A8F5B", sub="FFFFFF", acc="FFC93C", acct="173A2A", r=28, music="drive"),
    "night": dict(name="ม่วงกลางคืน", font="Mitr SemiBold", head="FFFFFF", box="4B2BD6", sub="FFFFFF", acc="FF7AC6", acct="2A0F3D", r=40, music="cool"),
    "plain": dict(name="เรียบ ไม่มีกล่อง", font="Kanit SemiBold", head="FFFFFF", box="", sub="FFFFFF", acc="FFFFFF", acct="14213A", r=8, music="soft"),
}
GRADE = {"none": "", "bright": "eq=brightness=0.04:contrast=1.04:saturation=1.08,", "warm": "colorbalance=rs=.05:gs=.01:bs=-.06:rm=.03:bm=-.03,eq=saturation=1.05,",
         "vivid": "eq=contrast=1.1:saturation=1.25,", "clean": "colorbalance=rs=-.02:bs=.03,eq=brightness=0.03:contrast=1.06,"}

CUT = {"cut": "", "flash": "fade=t=in:d=0.16:color=white,", "dip": "fade=t=in:d=0.2,"}
LINE = r"\bord5\blur0.6\3c&H1A1A1A&\shad2\4c&H000000&\4a&H70&"


# ---------- เส้นเวลา ----------
def timeline(lines, cfg, voices):
    """กำหนดเวลาแต่ละบรรทัด (หน่วยเฟรม). voices: list ของ array หรือ None"""
    end = END if cfg.get("endcard") else 0
    t, out = 0, []
    if voices is None:
        est = [l.get("dur") or max(1.3, textth.visible_len(l["text"]) / 11 + 0.35) for l in lines]
        if not any(l.get("dur") for l in lines):
            k = (cfg["length"] - end) / sum(est)
            est = [e * k for e in est]
    else:
        gap = 0.06 if cfg["mode"] == "fast" else 0.16
        est = [len(v) / SR + gap for v in voices]
        spare = cfg["length"] - end - sum(est)
        if spare > 0 and cfg["mode"] != "fast":
            est = [e + min(0.3, spare / len(est)) for e in est]
    for l, d in zip(lines, est):
        n = max(8, round(d * FPS))
        out.append({**l, "f0": t, "f1": t + n})
        t += n
    return out, t + round(end * FPS)


def pick_shots(tl, total, sources, cfg):
    """เลือกช็อตให้ทุกช่วง: ใช้ช็อตที่ AI เลือกก่อน แล้วหาช่วงที่คมชัดและยังไม่ถูกใช้"""
    maxlen = {"fast": 1.3, "hq": 5.0}.get(cfg["mode"], 2.8)
    used, shots, last = [], [], -1
    vids = [i for i, s in enumerate(sources)]
    prefer = {i for i in vids if sources[i]["role"] == "main"}

    def overlap(i, a, b):
        return sum(max(0, min(b, y) - max(a, x)) for j, x, y in used if j == i)

    def best(need, only=None):
        nonlocal last
        top = None
        for i in ([only] if only is not None else vids):
            s = sources[i]
            if s["kind"] == "image":
                c = (0.55 - 0.7 * sum(j == i for j, _, _ in used) - (0.5 if i == last else 0) + (0.2 if i in prefer else 0), i, 0.0)
                top = max(top, c) if top else c
                continue
            sc, room = s["scores"], max(0.0, s["duration"] - need)
            for k in range(int(room * 2) + 1):
                a = min(k / 2, room)
                seg = sc[k: k + max(1, round(need * 2))] or [0.3]
                v = sum(seg) / len(seg) - 1.5 * overlap(i, a, a + need) / need - (0.25 if i == last and len(vids) > 1 else 0) + (0.2 if i in prefer else 0)
                if s["duration"] < need:
                    v -= 0.4
                if top is None or v > top[0]:
                    top = (v, i, a)
        return top[1], top[2]

    spans = [(l["f0"], l["f1"], l) for l in tl]
    if total > tl[-1]["f1"]:
        spans.append((tl[-1]["f1"], total, None))
    for f0, f1, l in spans:
        fixed = l and l.get("dur") and l.get("clip") is not None
        k = 1 if fixed else max(1, math.ceil((f1 - f0) / FPS / maxlen - 0.15))
        cuts = [f0 + round((f1 - f0) * j / k) for j in range(k + 1)]
        for j in range(k):
            n = cuts[j + 1] - cuts[j]
            need = n / FPS
            if fixed:
                i, a = l["clip"], l["start"]
            elif j == 0 and l and l.get("clip") is not None and l["clip"] < len(sources):
                i = l["clip"]
                a = min(l["start"], max(0, sources[i]["duration"] - need)) if sources[i]["kind"] == "video" else 0.0
                if not l.get("pinned") and overlap(i, a, a + need) > need * 0.6:  # ช็อตที่ผู้ใช้เลือกเองไม่ถูกเปลี่ยน
                    i, a = best(need, i)
            else:
                i, a = best(need)
            used.append((i, a, a + need))
            shots.append({"src": i, "start": a, "frames": n, "punch": bool(shots) and shots[-1]["src"] == i and not shots[-1]["punch"], "head": j == 0 and f0 > 0})
            last = i
    return shots


def render_shot(shot, src, dst, cfg, stop):
    n, need = shot["frames"], shot["frames"] / FPS
    grade = GRADE.get(cfg.get("grade", "none"), "") + (CUT.get(cfg.get("transition"), "") if shot["head"] else "")
    portrait = src["w"] and src["w"] / max(1, src["h"]) < 0.8
    blur = cfg.get("fit") == "blur" or (cfg.get("fit", "auto") == "auto" and not portrait)
    z = 1.12 if shot["punch"] and cfg["mode"] != "hq" else 1.0
    fw, fh = round(W * z / 2) * 2, round(H * z / 2) * 2
    if blur:
        frame = (f"split[a][b];[a]scale=270:480:force_original_aspect_ratio=increase,crop=270:480,gblur=sigma=14,eq=brightness=-0.12,scale={W}:{H}[bg];"
                 f"[b]scale={W}:{H}:force_original_aspect_ratio=decrease:force_divisible_by=2[fg];[bg][fg]overlay=(W-w)/2:(H-h)/2")
    else:
        frame = f"scale={fw}:{fh}:force_original_aspect_ratio=increase:flags=lanczos,crop={W}:{H}"
    enc = ["-an", "-frames:v", n, "-c:v", "libx264", "-preset", "veryfast", "-crf", 15, "-pix_fmt", "yuv420p",
           "-video_track_timescale", 15360, "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709", dst]
    if src["kind"] == "image":
        zoom = f"zoompan=z='1+0.10*on/{n}':x='iw/2-(iw/zoom/2)':y='ih/2-(ih/zoom/2)':d={n}:s={W}x{H}:fps={FPS}"
        media.run(["-loop", 1, "-t", 1 / FPS, "-i", src["path"], "-vf", f"{frame},scale={W * 2}:{H * 2},{zoom},{grade}setsar=1,format=yuv420p", *enc], stop)
        return
    avail = max(0.05, src["duration"] - shot["start"])
    slow = min(1.6, max(1.0, need / avail))
    pre = [] if avail * slow >= need - 0.05 else ["-stream_loop", -1]
    media.run([*pre, "-ss", f"{shot['start']:.3f}", "-t", f"{need / slow + 0.3:.3f}", "-i", src["path"], "-vf",
               f"{media.tonemap(src)}setpts=(PTS-STARTPTS)*{slow:.4f},fps={FPS},{frame},{grade}setsar=1,tpad=stop_mode=clone:stop_duration={need:.2f},format=yuv420p", *enc], stop)


# ---------- ข้อความ (ASS) ----------
def ts(t):
    c = max(0, round(t * 100))
    return f"{c // 360000}:{c // 6000 % 60:02d}:{c // 100 % 60:02d}.{c % 100:02d}"


def col(h, a=0):
    return f"&H{a:02X}{h[4:6]}{h[2:4]}{h[0:2]}&"


def rrect(w, h, r):
    r, k = min(r, w / 2, h / 2), 0.45
    p = lambda *v: " ".join(str(round(x)) for x in v)
    return (f"m {p(r, 0)} l {p(w - r, 0)} b {p(w - r * k, 0, w, r * k, w, r)} l {p(w, h - r)} b {p(w, h - r * k, w - r * k, h, w - r, h)} "
            f"l {p(r, h)} b {p(r * k, h, 0, h - r * k, 0, h - r)} l {p(0, r)} b {p(0, r * k, r * k, 0, r, 0)}")


def esc(t):
    return t.replace("\\", "").replace("{", "(").replace("}", ")").replace("\n", " ")


class Ass:
    def __init__(self):
        self.ev = []

    def add(self, layer, a, b, tags, body):
        if b - a > 0.02:
            self.ev.append(f"Dialogue: {layer},{ts(a)},{ts(b)},D,,0,0,0,,{{{tags}}}{body}")

    def text(self, layer, a, b, x, y, t, font, size, color, extra="", an=5):
        self.add(layer, a, b, rf"\an{an}\pos({x:.0f},{y:.0f})\fn{font}\fs{size}\1c{col(color)}\bord0\shad0{extra}", esc(t))

    def box(self, layer, a, b, x, y, w, h, r, color, extra="", alpha=0):
        self.add(layer, a, b, rf"\an7\pos({x:.0f},{y:.0f})\bord0\shad0\1c{col(color)}\1a&H{alpha:02X}&{extra}\p1", rrect(w, h, r))

    def save(self, path):
        path.write_text("[Script Info]\nScriptType: v4.00+\nPlayResX: %d\nPlayResY: %d\nWrapStyle: 2\nScaledBorderAndShadow: yes\nYCbCr Matrix: TV.709\n\n"
                        "[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\n"
                        "Style: D,Kanit SemiBold,60,&H00FFFFFF,&H00FFFFFF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,0,0,5,0,0,0,1\n\n"
                        "[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n" % (W, H) + "\n".join(self.ev) + "\n", "utf-8")


def draw_text(plan, tl, total, cfg, product, path):
    """คืนเวลาเอฟเฟกต์เสียง [(t, ชื่อ)]"""
    L, a, cues = LOOKS[plan["theme"]], Ass(), []
    font, talk = L["font"], tl[-1]["f1"] / FPS
    soft = plan["theme"] in ("soft", "plain")
    chip, chipt = (L["box"], L["head"]) if L["box"] else (L["acc"], L["acct"])
    # พาดหัว: พื้นที่ปลอดภัยบน (หลบปุ่มแอปและแคปชั่นล่าง)
    if cfg.get("head", True) and plan["headline"]:
        ls, size = textth.fit(plan["headline"], font, 104 if L["box"] else 120, 800, 2, 60)
        lh = size * 0.98
        w = max(textth.width(x, font, size) for x in ls) + 88
        h = lh * len(ls) + 40
        x, y, b = (W - w) / 2, 250, min(talk, max(3.2, talk * 0.45))
        if soft:
            anim = r"\fad(350,350)" + ("" if L["box"] else LINE)
            if L["box"]:
                a.box(4, 0, b, x, y, w, h, L["r"], L["box"], anim, 0x14)
        else:
            anim = r"\fad(0,180)"
            for i, (dx, al) in enumerate(((-70, 0x90), (18, 0x30))):  # เด้งเข้า 2 เฟรมก่อนนิ่ง
                a.box(4, i * 0.06, (i + 1) * 0.06, x + dx, y, w, h, L["r"], L["box"], "", al)
            a.box(4, 0.12, b, x, y, w, h, L["r"], L["box"], anim)
        for i, t in enumerate(ls):
            a.text(5, 0 if soft else 0.12, b, W / 2, y + 20 + lh * (i + 0.5), t, font, size, L["head"], anim)
        cues.append((0.05, "sparkle" if soft else "whoosh"))
    for l in tl:
        s, e = l["f0"] / FPS, l["f1"] / FPS
        # ซับ
        if cfg.get("subs", True) and l["text"]:
            size = 78
            cs = textth.chunks(l["text"], font, size, 820)
            tot, t = sum(textth.visible_len(c) + 1 for c in cs), s
            for c in cs:
                d = (e - s) * (textth.visible_len(c) + 1) / tot
                pop = r"\fscx92\fscy92\t(0,90,\fscx100\fscy100)" if not soft else r"\fad(70,0)"
                if cfg.get("backdrop"):
                    w = textth.width(c, font, size) + 56
                    a.box(1, t, t + d, (W - w) / 2, 1338 - 50, w, 100, 18, "000000", "", 0x66)
                a.text(3, t, t + d, W / 2, 1338, c, font, size, L["sub"], pop + LINE)
                t += d
        # ลำดับ + ป้ายจุดเด่น (ฝั่งซ้าย ใต้พาดหัว)
        num = l["number"] if cfg.get("numbers", True) else 0
        lab = l["label"] if cfg.get("labels", True) else ""
        if num or lab:
            size, y, x = 62, 640, 72
            e2, st = min(e, s + 4), s + 0.1
            mv = lambda px, py: rf"\move({px - 60:.0f},{py:.0f},{px:.0f},{py:.0f},0,160)\fad(120,150)"
            def B(px, py, w, h, r, c, layer=6):
                a.add(layer, st, e2, rf"\an7{mv(px, py)}\bord0\shad0\1c{col(c)}\p1", rrect(w, h, r))
            def T(px, py, t, c, layer=7):
                a.add(layer, st, e2, rf"\an5{mv(px, py)}\fn{font}\fs{size}\1c{col(c)}\bord0\shad0", esc(t))
            if num:
                B(x, y, 96, 96, 48 if L["r"] > 20 else L["r"], chip)
                T(x + 48, y + 48, str(num), chipt)
                x += 108
            if lab:
                (lab, *_), size = textth.fit(lab, font, size, W - x - 230, 1, 40)
                w = textth.width(lab, font, size) + 56
                B(x, y, w, 96, L["r"], L["acc"])
                T(x + w / 2, y + 48, lab, L["acct"])
            cues.append((st, "pop"))
        # ป้ายราคานับขึ้น
        if l["price"] and cfg.get("price_tag", True) and product and product.get("price_min"):
            p = product["price_min"]
            size, st, e2 = 128, s + 0.15, e
            more = bool(product.get("price_max") and product["price_max"] > p)
            full = f"฿{p:,.0f}"
            w, y = textth.width(full, font, size) + 110, 820
            x = (W - w) / 2
            a.box(6, st, e2, x, y, w, 170, L["r"], L["acc"], r"\fad(120,150)")
            if more:
                a.text(7, st, e2, W / 2, y - 44, "เริ่มต้น", font, 60, "FFFFFF", r"\fad(120,150)\bord4\3c&H1A1A1A&")
            steps = 10
            for i in range(steps):
                v = p * (1 - (1 - (i + 1) / steps) ** 3)
                t0 = st + i * 0.06
                a.text(7, t0, e2 if i == steps - 1 else min(e2, t0 + 0.06), W / 2, y + 85, f"฿{v:,.0f}", font, size, L["acct"], r"\fad(0,150)" if i == steps - 1 else "")
            cues.append((st + 0.6, "ding"))
    if total / FPS > talk:
        cues.append((talk, "whoosh"))
        cues.append((talk + 0.35, "ding"))
    a.save(path)
    return cues


def end_card(plan, product, image, dst, ass, t0):
    """ฉากปิดท้าย: พื้นการ์ดและรูปเป็น PNG ส่วนตัวหนังสือวาดด้วย libass เพื่อให้สระและวรรณยุกต์ไทยถูกตำแหน่งทุกเครื่อง"""
    L, p, a = LOOKS[plan["theme"]], product or {}, Ass()
    font = L["font"]
    rgb = lambda h: tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))
    im = Image.new("RGBA", (W, H), (0, 0, 0, 120))
    d = ImageDraw.Draw(im)
    pic = None
    if image:
        try:
            pic = ImageOps.fit(ImageOps.exif_transpose(Image.open(image)).convert("RGB"), (680, 680))
        except OSError:
            pass
    lines = textth.wrap(p.get("name") or plan["headline"], font, 76, 680)[:2]
    ch = (740 if pic else 40) + len(lines) * 78 + (120 if p.get("price_min") else 24)
    y = max(260, 1360 - ch - 186) if pic else 640
    d.rounded_rectangle((160, y, 920, y + ch), max(8, L["r"]), (255, 255, 255, 255))
    yy = y + 40
    if pic:
        m = Image.new("L", pic.size, 0)
        ImageDraw.Draw(m).rounded_rectangle((0, 0, 679, 679), max(4, L["r"] - 8), 255)
        im.paste(pic, (200, yy), m)
        yy += 700
    t1 = t0 + END + 1
    for l in lines:
        a.text(1, t0, t1, 200, yy + 36, l, font, 76, "1A202C", r"\fad(250,0)", 4)
        yy += 78
    if p.get("price_min"):
        lo, hi = p["price_min"], p.get("price_max")
        a.text(1, t0, t1, 200, yy + 48, f"฿{lo:,.0f}" + (f" - {hi:,.0f}" if hi and hi > lo else ""), font, 104, "D60028", r"\fad(250,0)", 4)
    by = y + ch + 36
    ls, size = textth.fit(plan["cta"], font, 100, 660, 1, 60)
    d.rounded_rectangle((160, by, 920, by + 150), max(8, L["r"]), rgb(L["box"] or L["acc"]) + (255,))
    a.text(1, t0, t1, W / 2, by + 75, ls[0], font, size, L["head"] if L["box"] else L["acct"], r"\fad(250,0)")
    im.save(dst)
    a.save(ass)


# ---------- เสียง ----------
def mix(total, tl, shots, sources, voices, cfg, plan, cues, music_path, dub):
    n = round(total / FPS * SR)
    out, voice = np.zeros((n, 2), np.float32), np.zeros((n, 2), np.float32)
    def put(buf, x, at, g=1.0):
        i = round(at * SR)
        x = x[: max(0, n - i)]
        buf[i:i + len(x)] += x * g
    def level(x, target=0.11):
        hop = SR // 50
        v = media._voiced(x, hop)
        if not v.any():
            return x
        r = np.sqrt((x[: len(v) * hop].mean(1).reshape(-1, hop)[v] ** 2).mean())
        return x * min(8, target / max(r, 1e-4))
    if voices:
        for l, v in zip(tl, voices):
            if v is not None:
                put(voice, level(v), l["f0"] / FPS + 0.04)
    if dub is not None:
        put(voice, level(dub), 0)
    keep = cfg["voice"] in ("mix", "original")
    if keep:
        t = 0
        for s in shots:
            src, d = sources[s["src"]], s["frames"] / FPS
            if src["audio"] and s["start"] < src["duration"] - 0.05:
                x = media.load_audio(src["path"], s["start"], d)
                k = min(len(x) // 2, int(0.015 * SR))
                if k:
                    r = np.linspace(0, 1, k, dtype=np.float32)[:, None]
                    x[:k] *= r
                    x[-k:] *= r[::-1]
                put(voice if cfg["voice"] == "original" else out, x, t, 1.0 if cfg["voice"] == "original" else 0.22)
            t += d
        if cfg["voice"] == "original":
            voice = level(voice)
    out += voice
    if music_path != "none":
        m = sounds.music(music_path if music_path in sounds.TRACKS else LOOKS[plan["theme"]]["music"]) if not hasattr(music_path, "exists") else media.load_audio(music_path)
        if len(m):
            pk = np.sqrt((m ** 2).mean()) or 1
            m = np.tile(m, (n // len(m) + 1, 1))[:n] * (0.12 / pk)
            hop = SR // 50
            k = math.ceil(n / hop)
            env = np.array([np.abs(voice[i * hop:(i + 1) * hop]).max(initial=0) for i in range(k)]) > 0.02
            duck = np.convolve(np.convolve(env, np.ones(18), "same") > 0, np.hanning(25) / np.hanning(25).sum(), "same")
            g = np.interp(np.arange(n), np.arange(k) * hop, 1 - duck * 0.72) * cfg.get("music_vol", 0.7)
            fade = np.minimum(1, (n - np.arange(n)) / (0.8 * SR))
            out += (m * (g * fade)[:, None]).astype(np.float32)
    lvl = {"none": 0, "light": 0.14, "full": 0.26}[cfg.get("sfx", "light")]
    if lvl:
        for t, name in cues:
            if cfg["sfx"] == "light" and name == "pop":
                continue
            put(out, sounds.sfx(name), t, lvl)
    pk = np.abs(out).max(initial=0)
    return out / pk * 0.95 if pk > 0.95 else out


def make(plan, cfg, sources, product, product_image, voices, dub, music_path, work, dst, stop, progress):
    shutil.rmtree(work, ignore_errors=True)
    work.mkdir(parents=True)
    tl, total = timeline(plan["lines"], cfg, voices)
    shots = pick_shots(tl, total, sources, cfg)
    names = []
    for i, s in enumerate(shots):
        f = work / f"s{i:03d}.mp4"
        render_shot(s, sources[s["src"]], f, cfg, stop)
        names.append(f"file '{f.name}'")
        progress((i + 1) / len(shots) * 0.55)
    (work / "list.txt").write_text("\n".join(names))
    cues = draw_text(plan, tl, total, cfg, product, work / "text.ass")
    x = mix(total, tl, shots, sources, voices, cfg, plan, cues, music_path, dub)
    (work / "mix.wav").write_bytes(media.wav_bytes(x))
    q = lambda p: str(p).replace("\\", "/").replace(":", r"\:").replace("'", r"\'").replace(",", r"\,").replace("[", r"\[").replace("]", r"\]").replace(" ", r"\ ")
    vf = f"[0:v]ass={q(work / 'text.ass')}:fontsdir={q(ROOT / 'fonts')}"
    args = ["-f", "concat", "-safe", 0, "-i", work / "list.txt", "-i", work / "mix.wav"]
    dur = total / FPS
    if cfg.get("endcard"):
        args += ["-loop", 1, "-framerate", FPS, "-t", END, "-i", work / "end.png"]
        st = dur - END
        end_card(plan, product, product_image, work / "end.png", work / "end.ass", st)
        vf += f"[v0];[2:v]format=rgba,fade=t=in:d=0.25:alpha=1,setpts=PTS+{st:.3f}/TB[e];[v0][e]overlay=0:0:eof_action=pass:enable='gte(t,{st:.3f})',ass={q(work / 'end.ass')}:fontsdir={q(ROOT / 'fonts')}"
    if plan["theme"] == "soft":
        vf += f",fade=t=in:d=0.3,fade=t=out:st={dur - 0.35:.2f}:d=0.35"
    vf += ",format=yuv420p[v]"
    af = "loudnorm=I=-14:TP=-1.5:LRA=11," if np.abs(x).max(initial=0) > 1e-3 else ""
    tmp = work / "out.mp4"
    media.run([*args, "-filter_complex", f"{vf};[1:a]{af}aresample={SR}[a]", "-map", "[v]", "-map", "[a]", "-t", f"{dur:.3f}",
               "-c:v", "libx264", "-preset", "medium" if cfg["mode"] == "hq" else "fast", "-crf", 17 if cfg["mode"] == "hq" else 20,
               "-profile:v", "high", "-pix_fmt", "yuv420p", "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709",
               "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", tmp], stop, lambda p: progress(0.55 + p * 0.45), dur)
    shutil.move(tmp, dst)
    shutil.rmtree(work, ignore_errors=True)
    return dur
