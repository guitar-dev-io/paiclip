"""HTTP API + หน้าแอป"""
import hashlib, hmac, io, json, mimetypes, os, re, secrets, shutil, signal, socket, threading, time, uuid
from contextlib import asynccontextmanager
from pathlib import Path
import segno
from fastapi import Body, FastAPI, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import FileResponse, JSONResponse, RedirectResponse, Response
from PIL import Image, ImageOps
from . import ai, db, lab, makok, media, pipeline, product, render, sounds, textth, tts

PORT = int(os.environ.get("PORT", 8787))
WEB = db.ROOT / "web"
MAX_FILE = 4 * 1024 ** 3
UPLOADS, PAIR = {}, {}


@asynccontextmanager
async def life(_):
    if not db.raw("secret"):
        db.save_setting("secret", secrets.token_hex(32))
    pipeline.start()
    yield


app = FastAPI(lifespan=life, docs_url=None, redoc_url=None, openapi_url=None)


# ---------- ความปลอดภัย: เครื่องนี้เข้าได้เลย เครื่องอื่นต้องสแกน QR ----------
def is_local(req):
    host = (req.headers.get("host") or "").rsplit(":", 1)[0]
    return req.client and req.client.host in ("127.0.0.1", "::1") and host in ("localhost", "127.0.0.1")


def sign(v):
    return hmac.new(db.raw("secret").encode(), v.encode(), hashlib.sha256).hexdigest()


def paired(req):
    dev, _, sig = (req.cookies.get("paiclip") or "").partition(".")
    return bool(dev and hmac.compare_digest(sig, sign(dev)) and db.get("device", dev))


@app.middleware("http")
async def guard(req: Request, nxt):
    p = req.url.path
    if p.startswith("/api/"):
        if not (is_local(req) or paired(req)):
            return JSONResponse({"detail": "มือถือเครื่องนี้ยังไม่ได้เชื่อม สแกน QR จากแอปบน Mac ในหน้าตั้งค่า"}, 401)
        if req.method != "GET" and req.headers.get("x-paiclip") != "1":
            return JSONResponse({"detail": "คำขอไม่ถูกต้อง"}, 403)
    r = await nxt(req)
    r.headers["X-Content-Type-Options"] = "nosniff"
    r.headers["X-Frame-Options"] = "DENY"
    r.headers["Referrer-Policy"] = "no-referrer"
    r.headers["Content-Security-Policy"] = "default-src 'self'; img-src 'self' blob: data:; media-src 'self' blob:; style-src 'self' 'unsafe-inline'; frame-ancestors 'none'"
    if p == "/" or p.endswith((".js", ".css")):
        r.headers["Cache-Control"] = "no-cache"
    return r


@app.exception_handler(product.ProductError)
@app.exception_handler(ai.AIError)
@app.exception_handler(media.MediaError)
async def friendly(_, e):
    return JSONResponse({"detail": str(e)}, 400)


def need(kind, id):
    d = db.get(kind, id)
    if not d:
        raise HTTPException(404, "ไม่พบรายการนี้ อาจถูกลบไปแล้ว")
    return d


def lan_ip():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(("10.255.255.255", 1))
        return s.getsockname()[0]
    except OSError:
        return "127.0.0.1"
    finally:
        s.close()


@app.post("/api/pair")
def pair(req: Request):
    if not is_local(req):
        raise HTTPException(403, "สร้าง QR ได้จากเครื่อง Mac เท่านั้น")
    tok = secrets.token_urlsafe(18)
    PAIR.clear()
    PAIR[tok] = time.time() + 600
    url = f"http://{lan_ip()}:{PORT}/pair/{tok}"
    b = io.BytesIO()
    segno.make(url, error="m").save(b, kind="svg", scale=6, border=2, dark="#14213a", light="#ffffff")
    return {"url": url, "svg": b.getvalue().decode().split("?>", 1)[-1]}


@app.get("/pair/{tok}")
def do_pair(tok: str, req: Request):
    if PAIR.pop(tok, 0) < time.time():
        return Response("<meta charset=utf-8><meta name=viewport content='width=device-width'><p style='font:18px sans-serif;padding:24px'>QR นี้หมดอายุหรือใช้ไปแล้ว สร้างใหม่ในหน้าตั้งค่าบน Mac", 410, media_type="text/html")
    d = db.add("device", {"name": "Android" if "Android" in (req.headers.get("user-agent") or "") else "อุปกรณ์อื่น"})
    r = RedirectResponse("/", 303)
    r.set_cookie("paiclip", f"{d['id']}.{sign(d['id'])}", max_age=31536000, httponly=True, samesite="lax")
    return r


@app.post("/api/quit")
def quit_app(req: Request):
    if not is_local(req):
        raise HTTPException(403, "ปิดโปรแกรมได้จากเครื่อง Mac เท่านั้น")
    threading.Timer(0.4, lambda: os.kill(os.getpid(), signal.SIGTERM)).start()
    return {}


@app.delete("/api/devices/{id}")
def unpair(id: str):
    db.delete("device", id)
    return {}


# ---------- ข้อมูลรวม / ตั้งค่า ----------
@app.get("/api/boot")
def boot(req: Request):
    size = sum(f.stat().st_size for d in (db.MEDIA, db.CLIPS, db.CACHE, pipeline.REC) if d.exists() for f in d.rglob("*") if f.is_file())
    return {"settings": db.public_settings(), "engines": tts.engines(), "ai": ai.ready(), "local": bool(is_local(req)), "defaults": pipeline.DEFAULT,
            "looks": [{"id": k, "name": v["name"], "box": v["box"], "head": v["head"], "acc": v["acc"], "acct": v["acct"], "r": v["r"]} for k, v in render.LOOKS.items()],
            "tracks": sounds.names() + [{"id": t["id"], "name": t["name"], "own": True} for t in db.all("track")],
            "recipes": db.all("recipe"), "emotions": makok.EMOTIONS, "voices": db.all("voice"), "consent": tts.CONSENT, "products": db.all("product")[:50], "devices": db.all("device"), "storage": size}


@app.put("/api/settings")
def put_settings(d: dict = Body(...)):
    for k, v in d.items():
        if k in db.DEFAULTS and isinstance(v, str):
            db.save_setting(k, v.strip()[:4000])
    return {"settings": db.public_settings(), "engines": tts.engines(), "ai": ai.ready()}


@app.post("/api/settings/test")
def test_key(d: dict = Body(...)):
    what = d.get("what")
    if what == "gemini":
        ai.gemini(['ตอบ {"ok":true}'], temperature=0)
    elif what == "shopee":
        product.shopee_ping()
    elif what == "eleven":
        tts.eleven_ping()
    else:
        raise HTTPException(400, "ไม่รู้จักบริการนี้")
    return {"ok": True}


@app.put("/api/voices/draft/{part}")
async def voice_draft(part: str, req: Request):
    if part not in ("sample", "consent"):
        raise HTTPException(404, "ไม่พบรายการนี้")
    data = await body(req, 60_000_000)
    def work():
        raw, out = db.CACHE / f"draft_{part}.in", db.CACHE / f"draft_{part}.wav"
        try:
            raw.write_bytes(data)
            secs = len(media.load_audio(raw)) / media.SR
            if part == "sample" and not 10 <= secs <= 30.5:
                raise media.MediaError(f"ตัวอย่างเสียงต้องยาว 10 ถึง 30 วินาที รอบนี้ได้ {secs:.0f} วินาที")
            if secs < 3:
                raise media.MediaError("เสียงสั้นเกินไป อ่านให้ครบประโยค")
            media.run(["-i", raw, "-vn", "-ac", 1, "-ar", 24000, "-c:a", "pcm_s16le", "-t", 30, out])
            return {"seconds": round(secs, 1)}
        finally:
            raw.unlink(missing_ok=True)
    return await run_in_threadpool(work)


@app.post("/api/voices")
def add_voice(d: dict = Body(...)):
    fs = [db.CACHE / f"draft_{p}.wav" for p in ("sample", "consent")]
    if not all(f.exists() for f in fs):
        raise HTTPException(400, "อัดเสียงให้ครบทั้งสองช่วงก่อน")
    name = str(d.get("name") or "").strip()[:30] or "เสียงของฉัน"
    v = db.add("voice", {"name": name, "voice": tts.clone(name, *(f.read_bytes() for f in fs))})
    for f in fs:
        f.unlink(missing_ok=True)
    return {"voice": v, "engines": tts.engines(), "voices": db.all("voice")}


@app.delete("/api/voices/{id}")
def del_voice(id: str):
    db.delete("voice", id)
    return {"engines": tts.engines(), "voices": db.all("voice")}


@app.post("/api/voice/sample")
def sample(d: dict = Body(...)):
    if d.get("engine") == "makok":
        return Response(makok.speak("สวัสดี วันนี้พามาดูของน่าใช้กัน", str(d.get("voice") or "")).read_bytes(), media_type="audio/wav")
    if d.get("engine") not in ("edge", "gemini", "eleven"):
        raise HTTPException(400, "ไม่รู้จักเสียงนี้")
    f = tts.speak("สวัสดีค่ะ วันนี้พามาดูของน่าใช้กัน" if "Niwat" not in str(d.get("voice")) else "สวัสดีครับ วันนี้พามาดูของน่าใช้กัน", d["engine"], str(d.get("voice") or ""))
    return Response(media.wav_bytes(media.load_audio(f)), media_type="audio/wav")


@app.post("/api/recipes")
def add_recipe(d: dict = Body(...)):
    c = pipeline.clean(d.get("cfg"))
    for k in ("media", "product_id", "headline", "closing"):
        c.pop(k)
    return db.add("recipe", {"name": str(d.get("name") or "สูตรของฉัน")[:40], "cfg": c})


@app.delete("/api/recipes/{id}")
def del_recipe(id: str):
    db.delete("recipe", id)
    return {}


# ---------- อัปโหลดเป็นท่อน (ไฟล์ใหญ่จากมือถือ) ----------
@app.post("/api/uploads")
def up_start(d: dict = Body(...)):
    ext = Path(str(d.get("name") or "")).suffix.lower()
    kind = d.get("kind", "media")
    ok = media.VIDEO_EXT | media.IMAGE_EXT if kind == "media" else {".mp3", ".m4a", ".wav", ".aac", ".ogg", ".flac"}
    if ext not in ok:
        raise HTTPException(400, f"ไฟล์ {ext or 'นี้'} ยังใช้ไม่ได้ รองรับ " + ", ".join(sorted(e[1:].upper() for e in ok)))
    size = int(d.get("size") or 0)
    if not 0 < size <= MAX_FILE:
        raise HTTPException(400, "ไฟล์ต้องไม่เกิน 4 GB")
    if shutil.disk_usage(db.DATA).free < size * 2 + 5e8:
        raise HTTPException(400, "พื้นที่ใน Mac ไม่พอ ลบคลิปเก่าก่อน")
    id = uuid.uuid4().hex[:16]
    UPLOADS[id] = dict(path=db.WORK / f"up_{id}{ext}", name=str(d["name"]), size=size, got=0, kind=kind)
    UPLOADS[id]["path"].touch()
    return {"id": id, "chunk": 16 * 1024 * 1024}


@app.put("/api/uploads/{id}")
async def up_chunk(id: str, offset: int, req: Request):
    u = UPLOADS.get(id)
    if not u:
        raise HTTPException(404, "การอัปโหลดนี้หมดอายุ เลือกไฟล์ใหม่")
    if offset != u["got"]:
        return {"got": u["got"]}
    n = offset
    with open(u["path"], "r+b") as f:
        f.seek(offset)
        async for b in req.stream():
            n += len(b)
            if n > u["size"]:
                raise HTTPException(400, "ขนาดไฟล์ไม่ตรง")
            f.write(b)
    u["got"] = n
    return {"got": n}


@app.post("/api/uploads/{id}/finish")
def up_finish(id: str):
    u = UPLOADS.pop(id, None)
    if not u or u["got"] != u["size"]:
        raise HTTPException(400, "ไฟล์มาไม่ครบ ลองอัปโหลดใหม่")
    dst = (db.MEDIA if u["kind"] == "media" else db.MUSIC) / (id + u["path"].suffix)
    shutil.move(u["path"], dst)
    try:
        if u["kind"] == "media":
            if dst.suffix in media.IMAGE_EXT:
                dst = save_image(dst.read_bytes(), dst)
            return strip(pipeline.add_media(dst, u["name"]))
        if not media.probe(dst)["audio"]:
            raise media.MediaError("ไฟล์นี้ไม่มีเสียง")
        t = db.add("track", {"name": Path(u["name"]).stem[:60], "file": dst.name})
        return {"id": t["id"], "name": t["name"], "own": True}
    except Exception:
        dst.unlink(missing_ok=True)
        raise


def strip(m):
    return {k: v for k, v in m.items() if k != "scores"}


def save_image(data, near=None):
    try:
        im = ImageOps.exif_transpose(Image.open(io.BytesIO(data)))
        im.thumbnail((2400, 2400))
        im = im.convert("RGBA")
        bg = Image.new("RGB", im.size, "white")
        bg.paste(im, mask=im.split()[3])
    except Exception:
        raise media.MediaError("เปิดรูปนี้ไม่ได้")
    if near:
        near.unlink(missing_ok=True)
    f = near.with_suffix(".jpg") if near else db.MEDIA / f"{uuid.uuid4().hex[:16]}.jpg"
    bg.save(f, quality=92)
    return f


@app.get("/api/media")
def list_media():
    return [strip(m) for m in db.all("media")]


@app.get("/api/media/{id}/frame")
def media_frame(id: str, t: float = 0):
    """ภาพ ณ เวลาหนึ่งของวิดีโอ สำหรับเลือกช็อต"""
    m = need("media", id)
    t = min(max(0.0, t if t == t else 0.0), max(0.0, m["duration"] - 0.1))
    f = db.CACHE / f"f_{m['id']}_{round(t * 10)}.jpg"
    if not f.exists():
        data = media.frame(db.MEDIA / m["file"], t, 240, m)
        if not data:
            raise HTTPException(404, "ไม่พบภาพ")
        f.write_bytes(data)
    return FileResponse(f, media_type="image/jpeg", headers={"Cache-Control": "private, max-age=86400"})


@app.delete("/api/media/{id}")
def del_media(id: str):
    m = need("media", id)
    if any(j["status"] not in ("done", "error", "canceled") and any(x["id"] == id for x in j["cfg"]["media"]) for j in db.all("job")):
        raise HTTPException(409, "วิดีโอนี้ยังถูกใช้ในงานที่กำลังทำ")
    for k in ("file", "thumb"):
        (db.MEDIA / m[k]).unlink(missing_ok=True)
    db.delete("media", id)
    return {}


@app.delete("/api/tracks/{id}")
def del_track(id: str):
    (db.MUSIC / need("track", id)["file"]).unlink(missing_ok=True)
    db.delete("track", id)
    return {}


@app.get("/api/file/{kind}/{name}")
def file(kind: str, name: str, download: str = ""):
    base = {"media": db.MEDIA, "clips": db.CLIPS}.get(kind)
    if not base or not re.fullmatch(r"[\w-]+\.\w+", name) or not (base / name).is_file():
        raise HTTPException(404, "ไม่พบไฟล์")
    return FileResponse(base / name, media_type=mimetypes.guess_type(name)[0], filename=download[:80] or None)


# ---------- สินค้า ----------
P_FIELDS = dict(name=300, link=1000, shop=100, platform=30, description=6000)
P_NUM = ("price_min", "price_max", "commission_rate", "commission", "sold", "rating")


def clean_product(d):
    o = {k: str(d.get(k) or "").strip()[:n] for k, n in P_FIELDS.items() if k in d}
    o |= {k: product.num(d.get(k)) for k in P_NUM if k in d}
    if "highlights" in d:
        o["highlights"] = [str(h).strip()[:120] for h in d["highlights"] or [] if str(h).strip()][:10]
    if o.get("link") and not re.match(r"https?://", o["link"]):
        o["link"] = ""
    return o


def product_jpg(p):
    f = db.MEDIA / p["image"] if p.get("image") else None
    return media.frame(f, 0, 768) if f and f.exists() else None


@app.post("/api/products/link")
def from_link(d: dict = Body(...)):
    p = product.from_link(str(d.get("text") or ""))
    notes = p.pop("notes")
    if p.get("image_url"):
        try:
            p["image"] = save_image(product.fetch_image(p["image_url"])).name
        except Exception:
            notes.append("โหลดรูปสินค้าไม่ได้ เลือกรูปเองได้")
    p = {**p, **clean_product(p)}
    if p["name"] and ai.ready():
        try:
            p["highlights"] = ai.highlights(p, product_jpg(p))
        except ai.AIError as e:
            notes.append(str(e))
    return {**db.add("product", p), "notes": notes}


@app.post("/api/products")
def add_product(d: dict = Body(...)):
    return db.add("product", {**product.blank(), **clean_product(d)})


@app.patch("/api/products/{id}")
def edit_product(id: str, d: dict = Body(...)):
    need("product", id)
    return db.patch("product", id, **clean_product(d))


@app.delete("/api/products/{id}")
def del_product(id: str):
    db.delete("product", id)
    return {}


async def body(req, limit):
    b = b""
    async for x in req.stream():
        b += x
        if len(b) > limit:
            raise HTTPException(413, "ไฟล์ใหญ่เกินไป")
    return b


@app.post("/api/products/{id}/image")
async def product_image(id: str, req: Request, scan: bool = False):
    p = need("product", id)
    data = await body(req, 30_000_000)
    def work():
        f = save_image(data)
        if not scan:
            return db.patch("product", id, image=f.name)
        try:
            d = ai.scan_product(media.frame(f, 0, 1080))
        finally:
            f.unlink(missing_ok=True)
        return db.patch("product", id, **{k: v for k, v in clean_product(d).items() if v})
    return await run_in_threadpool(work)


@app.post("/api/products/{id}/highlights")
def product_hl(id: str):
    p = need("product", id)
    return db.patch("product", id, highlights=ai.highlights(p, product_jpg(p)))


@app.post("/api/products/{id}/prompts")
def product_prompts(id: str):
    p = need("product", id)
    return ai.video_prompts(p, product_jpg(p))


# ---------- งาน ----------
def view_job(j):
    p = db.get("product", j["cfg"]["product_id"]) if j["cfg"]["product_id"] else None
    m = db.get("media", j["cfg"]["media"][0]["id"]) if j["cfg"]["media"] else None
    rec = pipeline.REC / j["id"]
    out = {**j, "product_name": (p or {}).get("name", ""), "thumb": (m or {}).get("thumb", ""),
           "recorded": sorted(f.name for f in rec.iterdir() if f.suffix == "") if rec.exists() else []}
    if j.get("plan") and j["status"] == "review":
        out["checks"] = [[textth.check(makok.plain(l["text"]) + " " + l["label"], p) for l in c["lines"]] for c in j["plan"]]
        out["head_checks"] = [textth.check(" ".join((c["headline"], c["cta"], c["caption"])), p) for c in j["plan"]]
    return out


@app.post("/api/jobs")
def add_job(d: dict = Body(...)):
    c = pipeline.clean(d)
    if not c["media"]:
        raise HTTPException(400, "เลือกวิดีโอหรือรูปอย่างน้อย 1 ไฟล์")
    return view_job(pipeline.create(c))


@app.get("/api/jobs")
def jobs():
    return [view_job(j) for j in db.all("job")[:60]]


@app.get("/api/jobs/{id}")
def job(id: str):
    return view_job(need("job", id))


def requeue(id, **kw):
    pipeline.canceled.discard(id)
    j = db.patch("job", id, status="queued", step="รอคิว", progress=0, error="", **kw)
    pipeline.wake.set()
    return view_job(j)


@app.post("/api/jobs/{id}/approve")
def approve(id: str, d: dict = Body(...)):
    j = need("job", id)
    if j["status"] != "review":
        raise HTTPException(409, "งานนี้ไม่ได้รอตรวจบทแล้ว")
    durs = [db.get("media", m["id"])["duration"] if db.get("media", m["id"]) else 0 for m in j["cfg"]["media"]]
    return requeue(id, plan=ai.normalize({"clips": d.get("plan")}, {**j["cfg"], "theme": "auto", "headline": "", "closing": ""}, durs))


@app.post("/api/jobs/{id}/rewrite")
def rewrite(id: str):
    if need("job", id)["status"] != "review":
        raise HTTPException(409, "งานนี้ไม่ได้รอตรวจบทแล้ว")
    return requeue(id, stage="plan")


@app.post("/api/jobs/{id}/retry")
def retry(id: str):
    if need("job", id)["status"] not in ("error", "canceled"):
        raise HTTPException(409, "งานนี้ยังทำอยู่")
    return requeue(id)


@app.post("/api/jobs/{id}/cancel")
def cancel(id: str):
    j = need("job", id)
    if j["status"] == "running":
        pipeline.canceled.add(id)
    elif j["status"] in ("queued", "review", "record"):
        db.patch("job", id, status="canceled", step="")
    return {}


@app.delete("/api/jobs/{id}")
def del_job(id: str):
    if need("job", id)["status"] in ("queued", "running"):
        raise HTTPException(409, "หยุดงานก่อนลบ")
    shutil.rmtree(pipeline.REC / id, ignore_errors=True)
    db.delete("job", id)
    return {}


@app.post("/api/jobs/{id}/say")
def say_line(id: str, d: dict = Body(...)):
    """ฟังหรือสร้างเสียงใหม่เฉพาะประโยคตอนตรวจบท เสียงที่ได้คือไฟล์เดียวกับที่จะใช้ในคลิป"""
    j = need("job", id)
    if j["cfg"]["engine"] != "makok" or j["cfg"]["voice"] not in ("ai", "mix"):
        raise HTTPException(400, "ฟังทีละประโยคใช้ได้กับ MaKokTTS เท่านั้น")
    l = ai.normalize({"clips": [{"lines": [d]}]}, j["cfg"], [])[0]["lines"][0]
    return FileResponse(makok.speak(l["text"], j["cfg"]["voice_name"], l.get("emotion", ""), l.get("take", 0)), media_type="audio/wav")


@app.put("/api/jobs/{id}/voice/{name}")
async def put_voice(id: str, name: str, req: Request):
    j = need("job", id)
    if j["status"] != "record" or not re.fullmatch(r"\d+_(\d+|dub)", name):
        raise HTTPException(409, "งานนี้ไม่ได้รอเสียงพากย์")
    data = await body(req, 60_000_000)
    d = pipeline.REC / id
    d.mkdir(parents=True, exist_ok=True)
    (d / (name + ".tmp")).write_bytes(data)
    def check():
        try:
            if len(media.load_audio(d / (name + ".tmp"))) < media.SR * 0.2:
                raise media.MediaError("ไม่ได้ยินเสียงในไฟล์ อัดใหม่อีกครั้ง")
            (d / (name + ".tmp")).replace(d / name)
        finally:
            (d / (name + ".tmp")).unlink(missing_ok=True)
    await run_in_threadpool(check)
    return {}


@app.get("/api/jobs/{id}/voice/{name}")
def get_voice(id: str, name: str):
    f = pipeline.REC / need("job", id)["id"] / name
    if not re.fullmatch(r"\d+_(\d+|dub|preview\.mp4)", name) or not f.is_file():
        raise HTTPException(404, "ไม่พบไฟล์")
    if name.endswith("mp4"):
        return FileResponse(f, media_type="video/mp4")
    return Response(media.wav_bytes(media.load_audio(f)), media_type="audio/wav")


@app.post("/api/jobs/{id}/voice-done")
def voice_done(id: str):
    j = need("job", id)
    if j["status"] != "record":
        raise HTTPException(409, "งานนี้ไม่ได้รอเสียงพากย์")
    want = [f"{n}_dub" for n in range(len(j["plan"]))] if j["cfg"]["voice"] == "dub" else [f"{n}_{i}" for n, c in enumerate(j["plan"]) for i in range(len(c["lines"]))]
    miss = [w for w in want if not (pipeline.REC / id / w).exists()]
    if miss:
        raise HTTPException(400, f"ยังอัดไม่ครบ เหลืออีก {len(miss)} ท่อน")
    return requeue(id)


# ---------- คลิป ----------
@app.get("/api/clips")
def clips():
    return db.all("clip")


@app.patch("/api/clips/{id}")
def edit_clip(id: str, d: dict = Body(...)):
    need("clip", id)
    o = {}
    if "posted" in d:
        o["posted"] = bool(d["posted"])
    if "caption" in d:
        o["caption"] = str(d["caption"])[:1500]
    o |= {k: product.num(d[k]) for k in ("views", "commission") if k in d}
    return db.patch("clip", id, **o)


@app.delete("/api/clips/{id}")
def del_clip(id: str):
    c = need("clip", id)
    for k in ("file", "thumb"):
        (db.CLIPS / c[k]).unlink(missing_ok=True)
    db.delete("clip", id)
    return {}


@app.post("/api/clips/{id}/remake")
def remake(id: str, d: dict = Body(...)):
    """ทำคลิปนี้ใหม่จากบทเดิม เปลี่ยนเฉพาะการตั้งค่า เสียงที่เคยสร้างใช้ซ้ำจากแคช"""
    c = need("clip", id)
    j = need("job", c["job"])
    cfg = pipeline.clean({**j["cfg"], **{k: v for k, v in d.items() if k in ("speed", "endcard", "theme", "music", "sfx", "subs", "grade", "head", "closing")}, "count": 1})
    cfg["count"] = 1
    plan = json.loads(json.dumps(j["plan"][c["n"]]))
    if cfg["theme"] in ai.THEMES:
        plan["theme"] = cfg["theme"]
    if str(d.get("closing") or "").strip():
        plan["cta"] = str(d["closing"]).strip()[:30]
    if d.get("review") and cfg["voice"] in ("ai", "mix"):  # แก้บทหรือเสียงบางประโยคก่อน ประโยคที่ไม่แตะใช้เสียงเดิมจากแคช
        return view_job(db.add("job", dict(status="review", stage="voice", step="", progress=0, error="", cfg=cfg, plan=[plan], clips=[], notes=[])))
    new = db.add("job", dict(status="hold", stage="render", step="รอคิว", progress=0, error="", cfg=cfg, plan=[plan], clips=[], notes=[]))
    src, dst = pipeline.REC / j["id"], pipeline.REC / new["id"]
    if src.exists():
        dst.mkdir(parents=True)
        for f in src.iterdir():
            if m := re.fullmatch(rf"{c['n']}_(\d+|dub)", f.name):
                shutil.copy(f, dst / f"0_{m[1]}")
    return requeue(new["id"])


lab.routes(app, need, body, is_local)


# ---------- หน้าเว็บ ----------
@app.get("/{path:path}")
def web(path: str):
    f = (WEB / (path or "index.html")).resolve()
    if not f.is_relative_to(WEB) or not f.is_file():
        raise HTTPException(404)
    return FileResponse(f)


def main():
    import uvicorn
    uvicorn.run(app, host=os.environ.get("HOST", "0.0.0.0"), port=PORT, log_level="warning", timeout_graceful_shutdown=2)


if __name__ == "__main__":
    main()
