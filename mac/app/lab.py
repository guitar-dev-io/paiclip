"""Voice Lab: ลองเสียงทุกบริการด้วยข้อความเดียวกันโดยไม่ต้องสร้างคลิป และจัดการโมเดล MaKokTTS"""
import logging, re, subprocess, sys, threading, time
import numpy as np
from fastapi import Body, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import FileResponse, Response
from . import db, makok, media, tts
from .ai import AIError

log = logging.getLogger("paiclip")
KEEP = 100
SCRIPTS = [
    ("รีวิวสินค้า", "[neutral]พัดลมตัวนี้ปรับแรงลมได้ 3 ระดับ [happy]น้ำหนักเบา พกใส่กระเป๋าได้สบายเลย"),
    ("โปรโมชัน Shopee / Lazada", "[loud]ลดแรงวันนี้วันเดียว [happy]ทั้งใน Shopee และ Lazada [surprise]กดตะกร้าก่อนของหมดนะ"),
    ("เสียงโฆษณา", "[calm]ผิวนุ่มชุ่มชื้น ในทุกเช้าของคุณ [whisper]ความลับเล็กๆ ที่อยากบอกต่อ"),
    ("บรรยายทั่วไป", "[neutral]ตลาดน้ำแห่งนี้เปิดมานานกว่าห้าสิบปี และยังมีเรือขายของทุกเช้า"),
    ("ไทยผสมอังกฤษ", "[surprise]หูฟัง Bluetooth รุ่นนี้ [happy]รองรับ USB-C และ Fast Charge ด้วย"),
]
wake, canceled = threading.Event(), set()
_started = threading.Lock()


def peaks(x, n=180):
    m = np.abs(x).max(1) if len(x) else np.zeros(1)
    p = np.array([c.max() if len(c) else 0 for c in np.array_split(m, n)])
    return [round(float(v), 3) for v in p / max(p.max(), 1e-4)]


def run(t):
    """สร้างเสียงหนึ่งรายการ ทุกตัวเลขมาจากการวัดรอบนี้ ไม่ใช้แคช"""
    out, stop = makok.TESTS / f"{t['id']}.wav", lambda: t["id"] in canceled
    makok.TESTS.mkdir(parents=True, exist_ok=True)
    if t["engine"] == "makok":
        last = [0.0]

        def progress(s):
            if s - last[0] >= 0.8:
                last[0] = s
                db.patch("vtest", t["id"], step=f"ได้เสียงแล้ว {s:.0f} วินาที")
        db.patch("vtest", t["id"], step="รอคิวและเปิดโมเดล")
        m = makok.generate(t["text"], makok.ref_path(t["ref"]), t["ref_text"], t["runtime"], t["quant"], t["seed"], out, stop, progress)
        x = media.load_audio(out)
    else:
        db.patch("vtest", t["id"], step="กำลังขอเสียงจากบริการ")
        at = time.perf_counter()
        data = tts.fresh(makok.plain(t["text"]), t["engine"], t["voice"])
        infer = time.perf_counter() - at
        raw = out.with_suffix(".in")
        try:
            raw.write_bytes(data)
            x = media.load_audio(raw)
        finally:
            raw.unlink(missing_ok=True)
        if not len(x):
            raise AIError("ได้ไฟล์เสียงว่าง กดลองใหม่อีกครั้ง")
        out.write_bytes(media.wav_bytes(x))
        secs = len(x) / media.SR
        m = {"runtime": "online", "quant": "", "device": "", "infer_s": round(infer, 2), "audio_s": round(secs, 2), "rtf": round(infer / secs, 2),
             "load_s": None, "peak_mb": None, "notes": ["บริการนี้ไม่รองรับแท็กอารมณ์ จึงตัดแท็กออก"] if makok.TAG.search(t["text"]) else []}
    if stop():
        raise media.Canceled()
    return {"metrics": m, "peaks": peaks(x)}


def loop():
    while True:
        t = next((x for x in reversed(db.all("vtest")) if x["status"] == "queued"), None)
        if not t:
            wake.wait(2)
            wake.clear()
            continue
        db.patch("vtest", t["id"], status="running", step="เริ่ม")
        try:
            db.patch("vtest", t["id"], **run(t), status="done", step="")
        except media.Canceled:
            db.patch("vtest", t["id"], status="canceled", step="")
        except (AIError, media.MediaError) as e:
            db.patch("vtest", t["id"], status="error", error=str(e), step="")
        except Exception as e:
            log.exception("voice test failed")
            db.patch("vtest", t["id"], status="error", error=f"เกิดข้อผิดพลาดที่ไม่คาดคิด ({type(e).__name__})", step="")
        finally:
            if t["id"] in canceled or not db.get("vtest", t["id"]):
                (makok.TESTS / f"{t['id']}.wav").unlink(missing_ok=True)
            canceled.discard(t["id"])


def ensure_loop():
    """เริ่มคิวเมื่อมีคนทดสอบครั้งแรก ไม่ใช่ตอนเปิดแอป"""
    if _started.acquire(blocking=False):
        for t in db.all("vtest"):
            if t["status"] == "running":
                db.patch("vtest", t["id"], status="canceled", step="")
        threading.Thread(target=loop, daemon=True).start()
    wake.set()


def drop(t):
    (makok.TESTS / f"{t['id']}.wav").unlink(missing_ok=True)
    db.delete("vtest", t["id"])


def routes(app, need, body, is_local):
    def mac_only(req):
        if not is_local(req):
            raise HTTPException(403, "จัดการโมเดลได้จากเครื่อง Mac เท่านั้น")

    def view():
        return {"status": makok.status(), "engines": tts.engines(), "tests": db.all("vtest")[:KEEP], "refs": db.all("mref"), "profiles": db.all("mvoice")}

    @app.get("/api/lab")
    def lab_view():
        return {**view(), "scripts": [{"name": n, "text": t} for n, t in SCRIPTS]}

    @app.put("/api/lab/enabled")
    def lab_enable(req: Request, d: dict = Body(...)):
        mac_only(req)
        db.save_setting("makok_enabled", "1" if d.get("on") else "")
        if not d.get("on") and not makok.gate.line:
            makok.close()
        return view()

    # ----- โมเดล -----
    @app.post("/api/lab/setup")
    def lab_setup(req: Request, d: dict = Body(...)):
        mac_only(req)
        if not makok.enabled():
            raise HTTPException(400, "เปิดใช้ MaKokTTS ก่อน")
        if d.get("path"):
            makok.start(makok.import_folder, str(d["path"])[:1000])
        else:
            k = (d.get("runtime"), d.get("quant"))
            if k not in makok.VARIANTS:
                raise HTTPException(400, "ไม่รู้จักโมเดลรุ่นนี้")
            if k[0] == "mlx" and not makok.mlx_supported():
                raise HTTPException(400, "MLX ใช้ได้บน Mac ชิป M ที่เป็น macOS 14 ขึ้นไป")
            makok.start(makok.prepare, *k)
        return view()

    @app.post("/api/lab/setup/cancel")
    def lab_setup_cancel(req: Request):
        mac_only(req)
        makok.task["stop"] = True
        return view()

    @app.post("/api/lab/pick-folder")
    def lab_pick(req: Request):
        mac_only(req)
        if sys.platform != "darwin":
            raise HTTPException(400, "พิมพ์ที่อยู่โฟลเดอร์แทน")
        r = subprocess.run(["osascript", "-e", 'POSIX path of (choose folder with prompt "เลือกโฟลเดอร์ MaKokTTS-v1")'], capture_output=True, text=True)
        return {"path": r.stdout.strip()}

    @app.delete("/api/lab/models/{what}")
    def lab_remove(what: str, req: Request):
        mac_only(req)
        makok.remove(what)
        return view()

    @app.post("/api/lab/unload")
    def lab_unload():
        if makok.gate.line:
            raise HTTPException(409, "กำลังสร้างเสียงอยู่")
        makok.close()
        return view()

    # ----- เสียงต้นแบบ -----
    @app.put("/api/lab/refs")
    async def lab_ref(req: Request, name: str = ""):
        data = await body(req, 60_000_000)
        return await run_in_threadpool(makok.add_ref, data, name)

    @app.post("/api/lab/refs/sample")
    def lab_ref_sample():
        return makok.sample_ref()

    @app.get("/api/lab/refs/{id}")
    def lab_ref_audio(id: str):
        return FileResponse(makok.REFS / need("mref", id)["file"], media_type="audio/wav")

    @app.delete("/api/lab/refs/{id}")
    def lab_ref_delete(id: str):
        makok.del_ref(id)
        return view()

    # ----- เสียงที่บันทึกไว้ -----
    @app.post("/api/lab/profiles")
    def lab_profile(d: dict = Body(...)):
        makok.ref_path(d.get("ref"))
        if not d.get("consent"):
            raise HTTPException(400, "ยืนยันว่าเป็นเสียงของคุณหรือได้รับอนุญาตก่อน")
        db.add("mvoice", {"name": str(d.get("name") or "").strip()[:30] or "เสียงของฉัน", "ref": d["ref"], "consent_at": time.time(), **settings(d),
                          "emotion": d.get("emotion") if d.get("emotion") in makok.EMOTIONS else "neutral"})
        return view()

    @app.delete("/api/lab/profiles/{id}")
    def lab_profile_delete(id: str):
        db.delete("mvoice", id)
        return view()

    def settings(d):
        rt, q = d.get("runtime", "auto"), d.get("quant", "auto")
        if rt not in makok.RUNTIMES or q not in {"auto"} | {q for r, q in makok.VARIANTS if rt in ("auto", r)}:
            raise HTTPException(400, "Runtime กับ Quantization นี้ใช้ด้วยกันไม่ได้")
        try:
            seed = max(1, min(2 ** 31 - 1, int(d.get("seed") or 1)))
        except (TypeError, ValueError):
            seed = 1
        return {"runtime": rt, "quant": q, "seed": seed, "ref_text": makok.plain(str(d.get("ref_text") or "")).strip()[:500]}

    # ----- ทดสอบ -----
    @app.post("/api/lab/tests")
    def lab_test(d: dict = Body(...)):
        """targets มากกว่าหนึ่ง = เปรียบเทียบด้วยข้อความเดียวกัน"""
        text = re.sub(r"[ \t]+", " ", str(d.get("text") or "")).strip()[:1500]
        if not makok.plain(text):
            raise HTTPException(400, "ใส่ข้อความที่จะให้พูดก่อน")
        todo, avail = [], {e["id"]: e for e in tts.engines()}
        for x in (d.get("targets") or [])[:8]:
            e = avail.get(x.get("engine"))
            if not e:
                raise HTTPException(400, "ไม่รู้จักเสียงนี้")
            t = {"engine": e["id"], "text": text, "voice": str(x.get("voice") or "")[:100]}
            if e["id"] == "makok":
                makok.ref_path(d.get("ref"))
                if not d.get("consent"):
                    raise HTTPException(400, "ยืนยันว่าเป็นเสียงของคุณหรือได้รับอนุญาตก่อน")
                t |= {**settings({**d, **x}), "ref": d["ref"], "text": makok.tagged(text)}
            elif not e["ready"]:
                raise HTTPException(400, f"ใส่ key ของ {e['name']} ในหน้าตั้งค่าก่อน")
            else:
                t["voice"] = t["voice"] or e["voices"][0]["id"]
            todo.append(t)
        if not todo:
            raise HTTPException(400, "เลือกเสียงที่จะทดสอบก่อน")
        group = f"g{time.time_ns()}" if len(todo) > 1 else ""
        for t in todo:
            db.add("vtest", {**t, "group": group, "status": "queued", "step": "รอคิว", "error": "", "metrics": None, "peaks": []})
        for old in [t for t in db.all("vtest")[KEEP:] if t["status"] not in ("queued", "running")]:
            drop(old)
        ensure_loop()
        return view()

    @app.post("/api/lab/tests/{id}/cancel")
    def lab_cancel(id: str):
        t = need("vtest", id)
        if t["status"] == "queued":
            db.patch("vtest", id, status="canceled", step="")
        if t["status"] in ("queued", "running"):
            canceled.add(id)
        return view()

    @app.delete("/api/lab/tests/{id}")
    def lab_delete(id: str):
        t = need("vtest", id)
        if t["status"] in ("queued", "running"):
            raise HTTPException(409, "หยุดก่อนลบ")
        drop(t)
        return view()

    @app.get("/api/lab/tests/{id}/audio")
    def lab_audio(id: str, fmt: str = "wav", download: int = 0):
        f = makok.TESTS / f"{need('vtest', id)['id']}.wav"
        if not f.is_file():
            raise HTTPException(404, "ไม่พบไฟล์เสียง")
        name = f"paiclip-voice-{id[:6]}"
        if fmt == "mp3":
            r = subprocess.run([media.FF, "-v", "error", "-nostdin", "-i", str(f), "-c:a", "libmp3lame", "-b:a", "192k", "-f", "mp3", "-"], capture_output=True)
            if r.returncode or not r.stdout:
                raise media.MediaError("แปลงเป็น MP3 ไม่สำเร็จ")
            return Response(r.stdout, media_type="audio/mpeg", headers={"Content-Disposition": f'attachment; filename="{name}.mp3"'})
        return FileResponse(f, media_type="audio/wav", filename=name + ".wav" if download else None)
