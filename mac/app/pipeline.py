"""คิวงาน: เขียนบท -> ตรวจบท -> เสียง -> ตัดคลิป"""
import logging, os, shutil, subprocess, sys, threading
from pathlib import Path
from . import ai, db, makok, media, render, sounds, textth, tts

log = logging.getLogger("paiclip")
REC = db.DATA / "rec"
wake = threading.Event()
canceled = set()

DEFAULT = dict(media=[], product_id="", brief="", mode="voice", voice="ai", engine="edge", voice_name="", speed=1.1, count=1, length=20,
               theme="auto", headline="", closing="", head=True, subs=True, labels=True, numbers=True, price_tag=True, endcard=True, backdrop=False,
               music="auto", music_vol=0.7, sfx="light", review=True, fit="auto", grade="none", learn=False, cut_flubs=True, transition="cut")
CHOICES = dict(mode={"voice", "hq", "multi", "fast"}, voice={"ai", "mix", "original", "read", "dub", "none"}, engine={"edge", "gemini", "eleven", "makok"},
               theme={"auto", *ai.THEMES}, sfx={"none", "light", "full"}, fit={"auto", "cover", "blur"}, grade=set(render.GRADE), transition=set(render.CUT))


def clean(cfg):
    out = {**DEFAULT, "media": []}
    for k, v in (cfg or {}).items():
        if k not in DEFAULT or k == "media":
            continue
        d = DEFAULT[k]
        if k in CHOICES:
            out[k] = v if v in CHOICES[k] else d
        elif isinstance(d, bool):
            out[k] = bool(v)
        elif isinstance(d, (int, float)):
            lo, hi = {"speed": (0.7, 1.6), "count": (1, 8), "length": (5, 180), "music_vol": (0, 1.5)}[k]
            try:
                out[k] = type(d)(min(hi, max(lo, float(v))))
            except (TypeError, ValueError):
                pass
        else:
            out[k] = str(v or "")[:1000]
    for m in (cfg or {}).get("media") or []:
        if isinstance(m, dict) and db.get("media", str(m.get("id"))):
            out["media"].append({"id": str(m["id"]), "role": m.get("role") if m.get("role") in ("auto", "main", "broll") else "auto"})
    if out["mode"] == "multi" and out["count"] < 2:
        out["count"] = 3
    if out["voice"] == "original":
        out["count"] = 1
    return out


def sources(cfg):
    out = []
    for m in cfg["media"]:
        d = db.get("media", m["id"])
        if d and (db.MEDIA / d["file"]).exists():
            out.append({**d, "path": db.MEDIA / d["file"], "role": m["role"]})
    if not out:
        raise media.MediaError("ไม่พบวิดีโอต้นฉบับ อาจถูกลบไปแล้ว")
    return out


def frames(src):
    per = max(2, min(6, 24 // len(src)))
    out = []
    for i, s in enumerate(src[:12]):
        n = 1 if s["kind"] == "image" else per
        for k in range(n):
            t = s["duration"] * (k + 0.5) / n if s["kind"] == "video" else 0
            if f := media.frame(s["path"], t, info=s):
                out.append((i, t, f))
    return out


def guess_theme(p):
    t = (p or {}).get("name", "").lower()
    for th, ws in (("soft", ("เดรส", "เสื้อ", "ครีม", "ลิป", "gift", "ของขวัญ", "กระเป๋า", "น้ำหอม", "เซรั่ม")),
                   ("tech", ("หูฟัง", "ชาร์จ", "usb", "คีย์บอร์ด", "รถ", "กล้อง", "ลำโพง", "มือถือ", "สว่าน")),
                   ("fresh", ("ขนม", "ครัว", "อาหาร", "เด็ก", "ต้นไม้", "แมว", "สุนัข", "กาแฟ"))):
        if any(w in t for w in ws):
            return th
    return "tag"


def winners():
    c = [x for x in db.all("clip") if x.get("posted") and (x.get("views") or x.get("commission"))]
    c.sort(key=lambda x: (x.get("commission") or 0) * 100 + (x.get("views") or 0), reverse=True)
    return [{k: x.get(k) for k in ("headline", "angle", "theme", "views", "commission")} for x in c[:3]]


class Job:
    def __init__(self, j):
        self.id, self.cfg, self.j = j["id"], j["cfg"], j
        self.product = db.get("product", self.cfg["product_id"]) if self.cfg["product_id"] else None
        self.notes = list(j.get("notes") or [])
        self._p = 0

    def stop(self):
        return self.id in canceled

    def say(self, step, p=None):
        if self.stop():
            raise media.Canceled()
        if p is None or abs(p - self._p) > 0.01 or p >= 1:
            self._p = p or 0
            db.patch("job", self.id, step=step, progress=round(self._p, 3))

    def note(self, t):
        if t not in self.notes:
            self.notes.append(t)
            db.patch("job", self.id, notes=self.notes)

    def plan_original(self, src):
        """เสียงจริงในคลิป: ตัดเงียบ ถอดเสียง ทิ้งช่วงพูดผิด"""
        segs, wavs = [], []
        for i, s in enumerate(src):
            if s["kind"] != "video" or not s["audio"] or s["role"] == "broll":
                continue
            x = media.load_audio(s["path"])
            for a, b in media.speech_segments(x):
                segs.append((i, a, b))
                wavs.append(media.small_wav(x[int(a * media.SR):int(b * media.SR)]))
        if not segs:
            raise media.MediaError("ไม่พบเสียงพูดในวิดีโอ เลือกแบบเสียงอื่นได้ที่แท็บเสียง")
        text, meta = [{"text": "", "flub": False}] * len(segs), {}
        if ai.ready():
            self.say("กำลังถอดเสียงพูด", 0.3)
            text = []
            for k in range(0, len(wavs), 20):
                text += ai.transcribe(wavs[k:k + 20])
        else:
            self.note("ไม่มี Gemini key จึงตัดช่วงเงียบให้ แต่ยังไม่มีซับจากเสียงพูด")
        lines, total, room = [], 0, self.cfg["length"] - (render.END if self.cfg["endcard"] else 0)
        for (i, a, b), t in zip(segs, text):
            if t["flub"] and self.cfg["cut_flubs"]:
                continue
            if lines and total + b - a > room:
                break
            lines.append({"text": t["text"], "clip": i, "start": a, "dur": b - a})
            total += b - a
        if not lines:
            raise media.MediaError("ทุกช่วงถูกมองว่าพูดผิด ปิดตัวเลือกตัดช่วงพูดผิดแล้วลองใหม่")
        if ai.ready():
            meta = ai.meta_for_transcript([l["text"] for l in lines], self.product, self.cfg)
        clip = {"headline": (self.product or {}).get("name", "")[:30], **(meta if isinstance(meta, dict) else {}), "lines": lines}
        return ai.normalize({"clips": [clip]}, self.cfg, [s["duration"] for s in src], guess_theme(self.product))

    def make_plan(self):
        src = sources(self.cfg)
        durs = [s["duration"] for s in src]
        self.say("กำลังดูวิดีโอ", 0.05)
        if self.cfg["voice"] == "original":
            return self.plan_original(src)
        if ai.ready():
            f = frames(src)
            self.say("AI กำลังเขียนบทและเลือกช็อต", 0.35)
            p = ai.write_plan(self.cfg, self.product, f, durs, winners() if self.cfg["learn"] else None)
        else:
            if not self.product:
                raise ai.AIError("ใส่สินค้าก่อน หรือใส่ Gemini API key ในหน้าตั้งค่าเพื่อให้ AI เขียนบทจากภาพ")
            self.note("บทนี้ประกอบจากข้อมูลสินค้าที่กรอก ใส่ Gemini API key เพื่อให้ AI เขียนบทและเลือกช็อต")
            p = ai.template_plan(self.cfg, self.product, durs)
        return ai.normalize(p, self.cfg, durs, guess_theme(self.product))

    def voices(self, n, plan):
        """คืน (เสียงรายบรรทัด, เสียงพากย์เทคเดียว)"""
        v, rec = self.cfg["voice"], REC / self.id
        if v in ("ai", "mix"):
            texts, eng = [makok.plain(l["text"]) for l in plan["lines"]], self.cfg["engine"]
            try:
                if eng == "makok":
                    files = makok.speak_lines(plan["lines"], self.cfg["voice_name"], self.stop, lambda i, k: self.say(f"กำลังพากย์ในเครื่อง ประโยค {i + 1}/{k}", 0.02))
                    makok.relax()
                else:
                    files = tts.speak_all(texts, eng, self.cfg["voice_name"])
            except ai.AIError as e:
                if eng in ("edge", "makok"):  # MaKokTTS สัญญาว่าบทไม่ออกจากเครื่อง จึงไม่สลับไปเสียงออนไลน์เอง
                    raise
                files = tts.speak_all(texts, "edge", "")
                self.note(f"ใช้เสียงฟรีแทน เพราะ: {e}")
            raw = [media.trim(media.load_audio(f, tempo=self.cfg["speed"])) for f in files]
            room = self.cfg["length"] - (render.END if self.cfg["endcard"] else 0)
            k = sum(len(x) for x in raw) / media.SR / room
            if k > 1.08:
                sp = min(1.25, k)
                raw = [media.trim(media.load_audio(f, tempo=self.cfg["speed"] * sp)) for f in files]
                if k > 1.4:
                    self.note("บทยาวกว่าเวลาที่ตั้งไว้ คลิปจึงยาวกว่าเดิม")
            return raw, None
        if v == "read":
            return [media.trim(media.load_audio(rec / f"{n}_{i}")) for i in range(len(plan["lines"]))], None
        if v == "dub" and (rec / f"{n}_dub").exists():
            return None, media.load_audio(rec / f"{n}_dub")
        return None, None

    def music(self):
        m = self.cfg["music"]
        if m in ("auto", "none") or m in sounds.TRACKS:
            return m
        t = db.get("track", m)
        return db.MUSIC / t["file"] if t and (db.MUSIC / t["file"]).exists() else "auto"

    def render_all(self, preview=False):
        src, plans = sources(self.cfg), self.j["plan"]
        p = self.product
        image = db.MEDIA / p["image"] if p and p.get("image") else None
        done = list(self.j.get("clips") or [])
        for n, plan in enumerate(plans):
            if not preview and n < len(done):
                continue
            tag = f" {n + 1}/{len(plans)}" if len(plans) > 1 else ""
            vs, dub = (None, None)
            if not preview:
                if self.cfg["voice"] in ("ai", "mix"):
                    self.say("กำลังพากย์เสียง" + tag, 0.02)
                vs, dub = self.voices(n, plan)
            plan = makok.plain_plan(plan)
            step = ("กำลังทำภาพให้คุณดูตอนพากย์" if preview else "กำลังตัดคลิป") + tag
            dst = REC / self.id / f"{n}_preview.mp4" if preview else db.CLIPS / f"{self.id}_{n}.mp4"
            dst.parent.mkdir(parents=True, exist_ok=True)
            cfg = {**self.cfg, "sfx": "none"} if preview else self.cfg
            dur = render.make(plan, cfg, src, p, image, vs, dub, "none" if preview else self.music(), db.WORK / f"{self.id}_{n}", dst, self.stop,
                              lambda q: self.say(step, 0.05 + 0.95 * (n + q) / len(plans)))
            if preview:
                continue
            thumb = dst.with_suffix(".jpg")
            thumb.write_bytes(media.frame(dst, min(1.2, dur / 2), 480))
            txt = " ".join([plan["headline"], plan["cta"], plan["caption"], *(l["text"] + " " + l["label"] for l in plan["lines"])])
            c = db.add("clip", dict(job=self.id, n=n, headline=plan["headline"], angle=plan["angle"], theme=plan["theme"], reason=plan["reason"],
                                    caption=plan["caption"], hashtags=plan["hashtags"], duration=round(dur, 1), file=dst.name, thumb=thumb.name,
                                    posted=False, views=None, commission=None, product_name=(p or {}).get("name", ""), link=(p or {}).get("link", ""),
                                    warnings=textth.check(txt, p)))
            done.append(c["id"])
            db.patch("job", self.id, clips=done)

    def run(self):
        stage = self.j["stage"]
        if stage == "plan":
            self.j["plan"] = self.make_plan()
            ask = self.cfg["review"] or self.cfg["voice"] in ("read", "dub")
            db.patch("job", self.id, plan=self.j["plan"], stage="voice")
            if ask:
                return "review"
            stage = "voice"
        if stage == "voice":
            if self.cfg["voice"] == "dub":
                self.render_all(preview=True)
            if self.cfg["voice"] in ("read", "dub"):
                db.patch("job", self.id, stage="render")
                return "record"
            db.patch("job", self.id, stage="render")
        self.render_all()
        return "done"


def loop():
    while True:
        j = next((x for x in reversed(db.all("job")) if x["status"] == "queued"), None)
        if not j:
            wake.wait(2)
            wake.clear()
            continue
        db.patch("job", j["id"], status="running", error="", progress=0, step="เริ่มงาน")
        awake = subprocess.Popen(["caffeinate", "-i", "-w", str(os.getpid())]) if sys.platform == "darwin" else None  # กัน Mac หลับระหว่างตัด
        try:
            job = Job(j)
            st = job.run()
            if job.stop():
                raise media.Canceled()
            db.patch("job", j["id"], status=st, progress=1 if st == "done" else 0, step="")
        except media.Canceled:
            db.patch("job", j["id"], status="canceled", step="")
        except (ai.AIError, media.MediaError) as e:
            db.patch("job", j["id"], status="error", error=str(e), step="")
        except Exception as e:
            log.exception("job failed")
            db.patch("job", j["id"], status="error", error=f"เกิดข้อผิดพลาดที่ไม่คาดคิด ({type(e).__name__}) กดลองใหม่ได้", step="")
        finally:
            if awake:
                awake.terminate()
                awake.wait()
            canceled.discard(j["id"])
            for d in db.WORK.glob(j["id"] + "*"):
                shutil.rmtree(d, ignore_errors=True)


def start():
    for j in db.all("job"):
        if j["status"] == "running":
            db.patch("job", j["id"], status="queued")
    threading.Thread(target=loop, daemon=True).start()


def create(cfg, plan=None, stage="plan"):
    j = db.add("job", dict(status="queued", stage=stage, step="รอคิว", progress=0, error="", cfg=cfg, plan=plan, clips=[], notes=[]))
    wake.set()
    return j


def add_media(path: Path, name):
    """ลงทะเบียนไฟล์ที่อยู่ใน MEDIA แล้ว"""
    image = path.suffix.lower() in media.IMAGE_EXT
    info = media.probe(path)
    if not info["video"]:
        raise media.MediaError("ไฟล์นี้ไม่มีภาพ")
    if not image and info["duration"] < 0.5:
        raise media.MediaError("วิดีโอสั้นเกินไป")
    if image:
        info.update(duration=0, audio=False)
    th = path.with_name(path.stem + "_t.jpg")
    th.write_bytes(media.frame(path, 0 if image else min(1, info["duration"] / 2), 320, info))
    return db.add("media", {**info, "kind": "image" if image else "video", "file": path.name, "thumb": th.name, "name": name[:120],
                            "scores": [] if image else media.analyze(path, info)})
