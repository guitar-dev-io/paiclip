"""ทดสอบทั้งระบบแบบออฟไลน์: จำลอง AI และเสียง แล้วตัดคลิปจริง"""
import json, os, sys, tempfile, time
from pathlib import Path
os.environ["DATA_DIR"] = os.environ.get("DATA_DIR") or tempfile.mkdtemp()
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import numpy as np
from fastapi.testclient import TestClient
from app import ai, db, main, media, pipeline, product, render, textth, tts

T = Path(tempfile.mkdtemp())
def clip(name, src, extra=(), sec=6):
    media.run(["-f", "lavfi", "-t", sec, "-i", src, *extra, "-pix_fmt", "yuv420p", T / name]); return T / name

def fake_speak(text, engine, voice):
    x = np.arange(int(textth.visible_len(text) / 9 * media.SR)) / media.SR
    y = np.sin(2 * np.pi * 180 * x) * (0.6 + 0.4 * np.sin(2 * np.pi * 4 * x)) * 0.3
    f = db.CACHE / f"fake{abs(hash(text))}.wav"; f.write_bytes(media.wav_bytes(np.stack([y, y], 1))); return f
tts.speak = fake_speak

H = {"x-paiclip": "1"}
c = TestClient(main.app, base_url="http://localhost:8787", client=("127.0.0.1", 5))
def ok(r):
    assert r.status_code == 200, (r.status_code, r.text[:400]); return r.json()
def up(p, kind="media"):
    d = p.read_bytes(); u = ok(c.post("/api/uploads", headers=H, json={"name": p.name, "size": len(d), "kind": kind}))
    ok(c.put(f"/api/uploads/{u['id']}?offset=0", headers=H, content=d)); return ok(c.post(f"/api/uploads/{u['id']}/finish", headers=H))
def wait(id, sec=300):
    for _ in range(sec * 4):
        j = ok(c.get(f"/api/jobs/{id}"))
        if j["status"] not in ("queued", "running"): return j
        time.sleep(.25)
    raise SystemExit("timeout")

with c:
    # การเข้าถึง
    ext = TestClient(main.app, base_url="http://192.168.1.5:8787", client=("192.168.1.9", 5), follow_redirects=False)
    assert ext.get("/api/boot").status_code == 401
    assert TestClient(main.app, base_url="http://evil.com", client=("127.0.0.1", 5)).get("/api/boot").status_code == 401
    assert c.post("/api/jobs", json={}).status_code == 403
    tok = ok(c.post("/api/pair", headers=H))["url"].split("/pair/")[1]
    r = ext.get("/pair/" + tok); assert r.status_code == 303
    ext.cookies.set("paiclip", r.cookies["paiclip"]); ok(ext.get("/api/boot")); assert ext.get("/pair/" + tok).status_code == 410
    assert c.get("/..%2fapp/main.py").status_code == 404
    # สินค้า
    assert product.ids("https://shopee.co.th/abc-i.123.456?x=1") == ("123", "456") and product.ids("https://shopee.co.th/product/1/2") == ("1", "2")
    for bad in ("http://127.0.0.1/", "https://evil.com/shopee.co.th", "https://shopee.co.th.evil.com/x", "https://shopee.co.th:22/x"):
        assert c.post("/api/products/link", headers=H, json={"text": bad}).status_code == 400, bad
    pg = product.parse_page('<meta property="og:title" content="พัดลมพกพา &amp; ที่ชาร์จ | Shopee Thailand"><script type="application/ld+json">{"@type":"Product","offers":{"lowPrice":"99","highPrice":"199"}}</script>')
    assert pg["name"] == "พัดลมพกพา & ที่ชาร์จ" and pg["price_min"] == 99, pg
    P = ok(c.post("/api/products", headers=H, json={"name": "พัดลมพกพาไร้สาย รุ่นมินิ", "price_min": "199", "price_max": 259, "platform": "Shopee", "link": "https://shopee.co.th/product/1/2",
        "highlights": ["ปรับแรงลมได้ 3 ระดับ", "ชาร์จผ่าน USB-C", "น้ำหนักเบา พกใส่กระเป๋าได้", "ตั้งโต๊ะก็ได้ ถือก็ดี"]}))
    from PIL import Image
    im = Image.new("RGB", (900, 900), "#9cc5d9"); im.save(T / "p.jpg")
    P = ok(c.post(f"/api/products/{P['id']}/image", headers=H, content=(T / "p.jpg").read_bytes())); assert P["image"]
    assert textth.check("ราคา 99 บาท การันตีหายขาด", P) and not textth.check("ราคาเริ่มต้น 199 บาท", P)
    # วิดีโอหลายแบบ: แนวตั้ง แนวนอน ภาพนิ่ง มีเสียงพูดเว้นช่วง หมุน HDR
    a = up(clip("a.mp4", "testsrc2=s=720x1280:r=30"))
    b = up(clip("b.mov", "mandelbrot=s=1280x720:r=25", sec=4))
    d = up(clip("talk.mp4", "gradients=s=720x1280:r=30:n=4:c0=orange:c1=teal", ["-f", "lavfi", "-t", 8, "-i", "aevalsrc='0.3*sin(2*PI*200*t)*lt(mod(t,2),1.3)':s=44100", "-shortest"], 8))
    h = up(clip("hdr.mp4", "testsrc2=s=720x1280:r=30", ["-c:v", "libx264", "-color_trc", "arib-std-b67", "-colorspace", "bt2020nc", "-color_primaries", "bt2020"], 3)); assert h["hdr"], h
    media.run(["-display_rotation", 90, "-i", T / "b.mov", "-c", "copy", T / "rot.mp4"]); ro = up(T / "rot.mp4"); assert (ro["w"], ro["h"]) == (720, 1280), ro
    i = up(T / "p.jpg")
    assert all((db.MEDIA / x["thumb"]).stat().st_size > 500 for x in (a, b, d, h, ro, i)) and len(main.product_jpg(P)) > 500
    assert c.post("/api/uploads", headers=H, json={"name": "x.exe", "size": 5}).status_code == 400
    M = [{"id": x["id"]} for x in (a, b, h, ro, i)]
    out = {}
    def go(name, **k):
        j = wait(ok(c.post("/api/jobs", headers=H, json={"media": M, "product_id": P["id"], "length": 12, **k}))["id"])
        if j["status"] == "review":
            j = ok(c.post(f"/api/jobs/{j['id']}/approve", headers=H, json={"plan": j["plan"]})); j = wait(j["id"])
        return j
    def done(name, j, n=1):
        assert j["status"] == "done", (name, j["status"], j["error"]); assert len(j["clips"]) == n
        for cid in j["clips"]:
            k = db.get("clip", cid); f = db.CLIPS / k["file"]; pr = media.probe(f); lv = float(np.abs(media.load_audio(f)).max())
            assert (pr["w"], pr["h"]) == (1080, 1920) and abs(pr["duration"] - k["duration"]) < .15, pr
            print(f"{name:10} {pr['duration']:5.1f}s peak {lv:.2f} {k['theme']:5} {f}", j["notes"] if name == "ai" else "")
        out[name] = j
    done("ai", go("ai"))
    done("multi", go("multi", mode="multi", count=2, theme="soft", review=False, sfx="full"), 2)
    done("plain", go("plain", voice="none", theme="plain", transition="dip"))
    done("night", go("night", voice="none", theme="night", transition="flash"))
    done("none", go("none", voice="none", theme="tech", backdrop=True, grade="vivid"))
    M = [{"id": d["id"]}]
    done("original", go("original", voice="original", theme="fresh")); done("mix", go("mix", voice="mix", mode="fast"))
    rec = fake_speak("ทดสอบเสียงพูดของฉันนะ", 0, 0).read_bytes()
    j = go("read", voice="read"); assert j["status"] == "record", j
    assert c.post(f"/api/jobs/{j['id']}/voice-done", headers=H).status_code == 400
    for n in range(len(j["plan"][0]["lines"])): ok(c.put(f"/api/jobs/{j['id']}/voice/0_{n}", headers=H, content=rec))
    ok(c.post(f"/api/jobs/{j['id']}/voice-done", headers=H)); done("read", wait(j["id"]))
    j = go("dub", voice="dub"); assert j["status"] == "record"; assert c.get(f"/api/jobs/{j['id']}/voice/0_preview.mp4").status_code == 200
    ok(c.put(f"/api/jobs/{j['id']}/voice/0_dub", headers=H, content=rec)); ok(c.post(f"/api/jobs/{j['id']}/voice-done", headers=H)); done("dub", wait(j["id"]))
    j = ok(c.post(f"/api/clips/{out['read']['clips'][0]}/remake", headers=H, json={"theme": "soft", "endcard": False})); done("remake", wait(j["id"]))
    # ยกเลิก
    j = ok(c.post("/api/jobs", headers=H, json={"media": M, "product_id": P["id"], "length": 60, "review": False})); time.sleep(2)
    c.post(f"/api/jobs/{j['id']}/cancel", headers=H); assert wait(j["id"])["status"] == "canceled"
    # รูปแบบคำขอ/คำตอบของ API ภายนอก (จำลองเซิร์ฟเวอร์ตามเอกสาร)
    import base64, httpx
    seen = []
    def post(url, **k):
        seen.append((url, k)); R = lambda d: httpx.Response(200, json=d, request=httpx.Request("POST", url))
        if url.endswith("/interactions"): return R({"steps": [{"type": "model_output", "content": [{"type": "audio", "data": base64.b64encode(rec).decode()}]}]})
        if url.endswith("/voices"): return R({"id": "voice_abc"})
        if "shopee" in url: return R({"data": {"productOfferV2": {"nodes": [{"productName": "ของ", "priceMin": "353", "priceMax": "810", "commissionRate": "0.12", "commission": "42.36", "sales": 107, "ratingStar": "4.6"}]}}})
        return R({"candidates": [{"content": {"parts": [{"text": json.dumps({"clips": [{"theme": "tech", "headline": "ลมแรงพกง่าย", "caption": "ก", "hashtags": ["#พัดลม"], "lines": [{"text": "พัดลมตัวนี้ปรับได้ 3 ระดับ", "clip": 0, "start": 1, "label": "ปรับ 3 ระดับ"}, {"text": "ราคาเริ่มต้น 199 บาท", "clip": 0, "start": 4, "price": True}]}]})}]}}]})
    old, httpx.post = httpx.post, post
    ok(c.put("/api/settings", headers=H, json={"gemini_key": "k" * 20, "shopee_app_id": "1", "shopee_secret": "s"}))
    assert "k" * 20 not in c.get("/api/boot").text
    done("gemini", go("gemini")); assert out["gemini"]["plan"][0]["theme"] == "tech" and sum("inline_data" in p for p in seen[0][1]["json"]["contents"][0]["parts"]) >= 2
    assert tts._gemini("ก", "Leda") == rec and product.shopee_api("5")["commission_rate"] == 12
    for w in ("gemini", "shopee"): ok(c.post("/api/settings/test", headers=H, json={"what": w}))
    # เสียงจำลอง: สั้นไปต้องไม่ผ่าน อัดครบจึงส่งได้
    assert c.put("/api/voices/draft/sample", headers=H, content=rec).status_code == 400 and c.post("/api/voices", headers=H, json={}).status_code == 400
    long = media.wav_bytes(np.tile(media.load_audio(T / "talk.mp4"), (2, 1)))
    assert 10 < ok(c.put("/api/voices/draft/sample", headers=H, content=long))["seconds"] < 30; ok(c.put("/api/voices/draft/consent", headers=H, content=long))
    v = ok(c.post("/api/voices", headers=H, json={"name": "ฉัน"})); assert v["engines"][1]["voices"][0]["id"] == "voice_abc"
    b0 = seen[-1][1]["json"]; assert b0["voice"]["type"] == "replicated" and set(b0["voice"]["replicated"]) == {"source_audio", "consent_audio"}
    tts._gemini("ก", "voice_abc"); assert seen[-1][1]["json"]["generation_config"]["speech_config"] == [{"voice": "voice_abc"}]
    ok(c.delete(f"/api/voices/{v['voice']['id']}", headers=H)); tts._gemini("ก", "voice_abc"); assert seen[-1][1]["json"]["generation_config"]["speech_config"] == [{"voice": "Leda"}]
    httpx.post = old
    assert len(db.get("job", j["id"])["cfg"]["media"]) == 1 and pipeline.DEFAULT["media"] == []
    # เลือกช็อตเอง
    fr = c.get(f"/api/media/{a['id']}/frame?t=2.5"); assert fr.status_code == 200 and len(fr.content) > 500; assert c.get(f"/api/media/{a['id']}/frame?t=999").status_code == 200
    pl = ai.normalize({"clips": [{"lines": [{"text": "ก", "clip": 0, "start": 2.5, "pinned": True}, {"text": "ข", "clip": 0, "start": 2.5, "pinned": True}]}]}, pipeline.clean({}), [6.0])[0]
    tl, tot = render.timeline(pl["lines"], {**pipeline.clean({"length": 6, "endcard": False})}, None)
    sh = [x for x in render.pick_shots(tl, tot, [{**db.get("media", a["id"]), "role": "auto"}], pipeline.clean({})) if x["start"] == 2.5]; assert len(sh) == 2, sh
    # แผนจาก AI ที่เพี้ยน ต้องไม่ทำให้พัง
    n = ai.normalize({"clips": [{"lines": [{"text": "ก", "clip": "x", "start": None, "number": "z"}, {"text": ""}, 5], "theme": "?"}]}, pipeline.clean({}), [3.0])
    assert n[0]["lines"][0]["clip"] is None and n[0]["theme"] == "tag"
print("PASS")
