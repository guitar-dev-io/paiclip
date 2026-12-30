"""ทดสอบ MaKokTTS และ Voice Lab แบบออฟไลน์ ใช้ worker ปลอมแทนโมเดล (ไม่ต้องดาวน์โหลดอะไร)"""
import json, os, sys, tempfile, threading, time
from pathlib import Path
os.environ["DATA_DIR"] = tempfile.mkdtemp()
os.environ["PAICLIP_MLX_CPU"] = "1"
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import httpx
import numpy as np
from fastapi.testclient import TestClient
from app import ai, db, lab, main, makok, media, pipeline, tts

FAKE = '''
import json, os, sys, threading, queue, time, wave
q, stop = queue.Queue(), threading.Event()
def rd():
    for l in sys.stdin:
        r = json.loads(l); stop.set() if r["op"] == "cancel" else q.put(r)
    os._exit(0)
threading.Thread(target=rd, daemon=True).start()
say = lambda **k: print(json.dumps(k), flush=True)
while True:
    r = q.get()
    if r["op"] == "load":
        if "mlx-int8" in r["dir"]: say(ev="error", error="metal broke"); continue
        rt = r["runtime"]; say(ev="loaded", load_s=0.1, device="cpu", version="fake", peak_mb=10); continue
    stop.clear(); n = 200 if "SLOW" in r["text"] else 2; gone = False
    for i in range(n):
        time.sleep(.02); say(ev="progress", seconds=i / 10)
        if stop.is_set(): gone = True; break
    if gone: say(ev="canceled"); continue
    with wave.open(r["out"], "wb") as w:
        w.setparams((1, 2, 24000, 0, "NONE", "")); w.writeframes((b"\\0\\x20" * 30 + b"\\0\\xe0" * 30) * (400 + r["seed"] % 7 * 10))
    say(ev="done", infer_s=.05, audio_s=1.0, mode="icl" if r["ref_text"] and rt == "mlx" else "xvector", capped=False, peak_mb=12, text=r["text"])
'''
H = {"x-paiclip": "1"}
c = TestClient(main.app, base_url="http://localhost:8787", client=("127.0.0.1", 5))


def ok(r):
    assert r.status_code == 200, (r.status_code, r.text[:300])
    return r.json()


def bad(r, code=400):
    assert r.status_code == code, (r.status_code, r.text[:300])
    return r.json()["detail"]


def until(f, sec=60):
    for _ in range(sec * 20):
        if v := f():
            return v
        time.sleep(.05)
    raise SystemExit("timeout")


def fake_model():
    here = Path(tempfile.mkdtemp())
    for f in ("requirements.txt", "requirements-mlx.txt"):
        (here / f).write_bytes((makok.HERE / f).read_bytes())
    (here / "worker.py").write_text(FAKE)
    makok.HERE = here
    makok.PY.parent.mkdir(parents=True)
    makok.PY.write_text(f'#!/bin/sh\nexec "{sys.executable}" "$@"\n')
    makok.PY.chmod(0o755)
    (makok.ENV / "ready.json").write_text(json.dumps({"req": makok._req_hash()}))


def add_model(rt, q):
    d = makok.path_of(rt, q)
    d.mkdir(parents=True, exist_ok=True)
    makok._finish(d)


with c:
    # แท็กอารมณ์
    assert makok.plain("[happy]ดี [whisper]จัง") == "ดี จัง" and makok.plain("ลด [50%] เลย") == "ลด [50%] เลย"
    assert makok.tagged("สวัสดี", "sad") == "[sad]สวัสดี" and makok.tagged("[HAPPY]ดี", "sad") == "[happy]ดี" and makok.tagged("ก", "x") == "[neutral]ก"
    ps = makok.pieces("[sad]" + "ข้อความ ยาว " * 60 + "[happy]จบ แล้ว")
    assert len(ps) > 2 and all(p.startswith("[sad]") for p in ps[:-1]) and all(len(makok.plain(p)) <= 180 for p in ps) and "[happy]จบ แล้ว" in ps[-1]
    assert makok.plain(" ".join(ps)).split() == ("ข้อความ ยาว " * 60 + "จบ แล้ว").split()

    # ปิดอยู่ = เหมือนไม่มี และไม่มีอะไรถูกสร้าง
    b = ok(c.get("/api/boot"))
    assert [e["id"] for e in b["engines"]] == ["edge", "gemini", "eleven"] and b["defaults"]["engine"] == "edge" and not makok.ROOT.exists()
    assert "เปิดใช้" in bad(c.post("/api/lab/setup", headers=H, json={"runtime": "onnx", "quant": "fp32"}))
    ext = TestClient(main.app, base_url="http://192.168.1.5:8787", client=("192.168.1.9", 5))
    assert ext.get("/api/lab").status_code == 401 and c.put("/api/lab/enabled", json={"on": True}).status_code == 403
    v = ok(c.put("/api/lab/enabled", headers=H, json={"on": True}))
    assert v["engines"][-1]["id"] == "makok" and not v["engines"][-1]["ready"] and makok._worker is None
    # มือถือที่จับคู่แล้วใช้เสียงได้ แต่จัดการโมเดลไม่ได้
    tok = ok(c.post("/api/pair", headers=H))["url"].split("/pair/")[1]
    ext.cookies.set("paiclip", ext.get("/pair/" + tok, follow_redirects=False).cookies["paiclip"])
    ok(ext.get("/api/lab"))
    assert ext.post("/api/lab/setup", headers=H, json={"path": "/"}).status_code == 403 and ext.delete("/api/lab/models/all", headers=H).status_code == 403

    # เสียงต้นแบบ
    tone = lambda s: media.wav_bytes(np.repeat((np.sin(np.arange(int(s * media.SR)) / 30) * .3)[:, None], 2, 1))
    assert "3 ถึง 20" in bad(c.put("/api/lab/refs", headers=H, content=tone(1)))
    ref = ok(c.put("/api/lab/refs?name=ฉัน", headers=H, content=tone(6)))["id"]
    fake_model()
    base = {"text": "[happy]ดีใจ [sad]เสียใจ", "ref": ref, "ref_text": "ทดสอบ", "consent": True, "targets": [{"engine": "makok"}]}
    assert "ยืนยัน" in bad(c.post("/api/lab/tests", headers=H, json={**base, "consent": False}))
    assert "ด้วยกันไม่ได้" in bad(c.post("/api/lab/tests", headers=H, json={**base, "targets": [{"engine": "makok", "runtime": "onnx", "quant": "bf16"}]}))
    bad(c.post("/api/lab/tests", headers=H, json={**base, "targets": [{"engine": "gemini"}]}))
    get = lambda i: db.get("vtest", i)
    fin = lambda i: until(lambda: get(i) if get(i)["status"] not in ("queued", "running") else None)

    def go(n=1, **k):
        return [fin(t["id"]) for t in ok(c.post("/api/lab/tests", headers=H, json={**base, **k}))["tests"][:n]]
    t, = go()
    assert t["status"] == "error" and "ยังไม่ได้เตรียม" in t["error"]

    # Auto: MLX ก่อน พังแล้วสลับไป ONNX พร้อมบอกเหตุผล ส่วนที่เลือกเจาะจงต้องไม่สลับ
    add_model("onnx", "fp32")
    t, = go()
    assert t["status"] == "done" and t["metrics"]["runtime"] == "onnx" and "ยังไม่ได้เตรียมรุ่น MLX" in t["metrics"]["notes"][0] and any("คำถอดเสียง" in n for n in t["metrics"]["notes"]), t
    assert t["metrics"]["cold"] and len(t["peaks"]) == 180 and go()[0]["metrics"]["cold"] is False
    add_model("mlx", "int8")
    t, = go()
    assert t["metrics"]["runtime"] == "onnx" and any("metal broke" in n for n in t["metrics"]["notes"]), t
    t, = go(targets=[{"engine": "makok", "runtime": "mlx"}])
    assert t["status"] == "error" and "metal broke" in t["error"]
    add_model("mlx", "bf16")
    t, = go()
    assert (t["metrics"]["runtime"], t["metrics"]["quant"], t["metrics"]["mode"]) == ("mlx", "bf16", "icl") and not t["metrics"]["notes"]

    # เปรียบเทียบข้อความเดียวกัน เสียงออนไลน์ไม่เห็นแท็กและไม่อ่านแคช
    seen, tts_edge = [], tts._edge
    tts._edge = lambda text, voice: seen.append(text) or tone(1)
    a = go(2, targets=[{"engine": "makok", "runtime": "onnx"}, {"engine": "edge"}])
    go(1, targets=[{"engine": "edge"}])
    assert a[0]["group"] == a[1]["group"] and seen == ["ดีใจ เสียใจ"] * 2 and a[0]["metrics"]["peak_mb"] is None and a[0]["metrics"]["runtime"] == "online"

    # ส่งออก
    u = f"/api/lab/tests/{t['id']}/audio"
    assert c.get(u).content[:4] == b"RIFF" and c.get(u + "?fmt=mp3").content[:3] in (b"ID3", b"\xff\xfb\x90", b"\xff\xfb\xb0")

    # ยกเลิกกลางคัน โมเดลต้องยังอยู่ คิวไปต่อได้
    pid = makok._worker.p.pid
    q = ok(c.post("/api/lab/tests", headers=H, json={**base, "text": "SLOW", "targets": [{"engine": "makok", "runtime": "onnx"}]}))["tests"][0]["id"]
    until(lambda: "ได้เสียงแล้ว" in get(q)["step"])
    ok(c.post(f"/api/lab/tests/{q}/cancel", headers=H))
    assert fin(q)["status"] == "canceled" and not (makok.TESTS / f"{q}.wav").exists()
    t, = go(targets=[{"engine": "makok", "runtime": "onnx"}])
    assert t["status"] == "done" and makok._worker.p.pid == pid
    # โปรเซสตายเอง ต้องเปิดใหม่ได้
    makok._worker.p.kill()
    assert go()[0]["status"] == "done"

    # เสียงที่บันทึกไว้ -> คลิปจริง
    n_tests = len(db.all("vtest"))
    prof = ok(c.post("/api/lab/profiles", headers=H, json={**base, "name": "ฉันเอง", "emotion": "calm", "runtime": "onnx", "quant": "fp32", "seed": 3}))["profiles"][0]
    assert "ใช้อยู่" in bad(c.delete(f"/api/lab/refs/{ref}", headers=H)) and tts.engines()[-1]["ready"]
    said, real = [], makok.generate
    makok.generate = lambda text, *a, **k: said.append((text, a[4])) or real(text, *a, **k)
    vid = db.WORK / "v.mp4"
    media.run(["-f", "lavfi", "-t", 5, "-i", "testsrc2=s=360x640:r=30", "-pix_fmt", "yuv420p", db.MEDIA / "v.mp4"])
    m = pipeline.add_media(db.MEDIA / "v.mp4", "v")
    P = ok(c.post("/api/products", headers=H, json={"name": "พัดลมพกพา", "price_min": 199, "highlights": ["ปรับลมได้ 3 ระดับ", "ชาร์จผ่าน USB-C"]}))
    wait = lambda i: until(lambda: j if (j := ok(c.get(f"/api/jobs/{i}")))["status"] not in ("queued", "running") else None, 120)
    j = wait(ok(c.post("/api/jobs", headers=H, json={"media": [{"id": m["id"]}], "product_id": P["id"], "length": 8, "engine": "makok", "voice_name": prof["id"]}))["id"])
    assert j["status"] == "review" and not said, j
    plan = j["plan"]
    plan[0]["lines"] = plan[0]["lines"][:3]
    plan[0]["lines"][0]["text"] = "เปิดเรื่อง [surprise]ตกใจเลย"
    plan[0]["lines"][1]["emotion"] = "happy"
    say = lambda l, i: c.post(f"/api/jobs/{i}/say", headers=H, json=l)
    w0, w1 = say(plan[0]["lines"][1], j["id"]), say({**plan[0]["lines"][1], "take": 1}, j["id"])
    assert w0.content[:4] == b"RIFF" and w0.content != w1.content and [s for _, s in said] == [3, 4]
    plan[0]["lines"][1]["take"] = 1
    drawn, old_make = [], pipeline.render.make
    pipeline.render.make = lambda p, *a: drawn.append((p, a[4])) or old_make(p, *a)
    j = wait(ok(c.post(f"/api/jobs/{j['id']}/approve", headers=H, json={"plan": plan}))["id"])
    assert j["status"] == "done", j
    assert [t for t, _ in said][2:] == ["[calm]เปิดเรื่อง [surprise]ตกใจเลย", "[calm]" + plan[0]["lines"][2]["text"]], said  # ประโยคที่ฟังไว้ใช้ไฟล์เดิม
    assert drawn[0][0]["lines"][0]["text"] == "เปิดเรื่อง ตกใจเลย" and len(drawn[0][1]) == 3  # ซับไม่มีแท็ก เสียงแยกประโยค
    clip = db.get("clip", j["clips"][0])
    assert media.probe(db.CLIPS / clip["file"])["audio"] and j["plan"][0]["lines"][1]["take"] == 1
    # แก้เสียงเฉพาะประโยคจากคลิปที่เสร็จแล้ว
    k = len(said)
    r = ok(c.post(f"/api/clips/{clip['id']}/remake", headers=H, json={"review": True}))
    assert r["status"] == "review"
    r["plan"][0]["lines"][2]["take"] = 1
    assert wait(ok(c.post(f"/api/jobs/{r['id']}/approve", headers=H, json={"plan": r["plan"]}))["id"])["status"] == "done" and len(said) == k + 1

    # MaKokTTS พัง ต้องไม่แอบส่งบทไปบริการออนไลน์
    makok.generate = lambda *a, **k: (_ for _ in ()).throw(ai.AIError("พัง"))
    edge = len(seen)
    j = wait(ok(c.post("/api/jobs", headers=H, json={"media": [{"id": m["id"]}], "product_id": P["id"], "length": 8, "engine": "makok", "voice_name": prof["id"], "review": False}))["id"])
    assert j["status"] == "error" and j["error"] == "พัง" and len(seen) == edge
    makok.generate = real
    # แผนเก่าที่ไม่มีฟิลด์ใหม่ต้องได้ผลเหมือนเดิม
    x = ai.normalize({"clips": [{"lines": [{"text": "ก", "emotion": "bad", "take": "z"}]}]}, pipeline.clean({}), [])[0]["lines"][0]
    assert set(x) == {"text", "clip", "start", "label", "number", "price"}

    # ดาวน์โหลด: ต่อจากที่ค้าง ตรวจ sha256 และไม่ยอมรับไฟล์ผิด
    import hashlib
    data = os.urandom(3_000_000)
    makok.SOURCES["onnx"] = ("onnx/", {"a.bin": (len(data), hashlib.sha256(data).hexdigest())})
    makok.remove("src-onnx")
    d = makok.MODELS / "src-onnx"
    d.mkdir(parents=True)
    (d / "a.bin.part").write_bytes(data[:1_000_000])
    old, ranges, wrong = httpx.stream, [], [False]

    def stream(m, url, headers=None, **k):
        ranges.append((headers or {}).get("Range"))
        at = int((headers or {}).get("Range", "bytes=0-")[6:-1])
        tr = httpx.MockTransport(lambda r: httpx.Response(206 if at else 200, content=b"x" * len(data) if wrong[0] else data[at:]))
        return httpx.Client(transport=tr).stream(m, url)
    httpx.stream = stream
    makok.start(makok.download, "onnx")
    until(lambda: not makok.task["busy"])
    assert ranges == ["bytes=1000000-"] and makok.has(d) and (d / "a.bin").read_bytes() == data, (ranges, makok.task)
    makok.remove("src-onnx")
    wrong[0] = True
    makok.start(makok.download, "onnx")
    until(lambda: not makok.task["busy"])
    assert "ไม่ตรงกับ MaKokTTS-v1" in makok.task["error"] and not makok.has(d)
    httpx.stream = old

    # ปิดใช้ = โปรเซสถูกปิด รายการเสียงหายไป งานที่เลือกไว้บอกสาเหตุ
    ok(c.put("/api/lab/enabled", headers=H, json={"on": False}))
    assert makok._worker is None and len(tts.engines()) == 3
    bad(c.post("/api/voice/sample", headers=H, json={"engine": "makok", "voice": "x"}))
    tts._edge = tts_edge
print("PASS")
