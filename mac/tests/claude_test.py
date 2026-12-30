"""ทดสอบการใช้ Claude Code แบบออฟไลน์: ใช้ตัวจำลองแทน claude ไม่ตัดวิดีโอจริง"""
import json, os, sys, tempfile, threading, time
from pathlib import Path
T = Path(tempfile.mkdtemp())
os.environ["DATA_DIR"], os.environ["CLAUDE_CLI"] = str(T / "data"), str(T / "claude")
os.environ.pop("GEMINI_API_KEY", None)
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
FAKE = """#!%s
import json, os, sys, time
from pathlib import Path
T = Path(%r)
if sys.argv[1:3] == ["auth", "status"]:
    print(json.dumps({"loggedIn": not (T / "out").exists()})); sys.exit()
m = json.loads(sys.stdin.readline())
(T / "seen.json").write_text(json.dumps({"args": sys.argv[1:], "content": m["message"]["content"], "cwd": os.listdir(".")}))
a = json.loads((T / "answer.json").read_text())
time.sleep(a.get("sleep", 0))
print("not json"); print(json.dumps({"type": "system"}))
print(json.dumps({"type": "result", "subtype": "success", "is_error": False, "stop_reason": "end_turn", **a}))
""" % (sys.executable, str(T))
(T / "claude").write_text(FAKE); (T / "claude").chmod(0o755)
from fastapi.testclient import TestClient
from app import ai, claude_cli, db, main, media, pipeline

def answer(d, **k): (T / "answer.json").write_text(json.dumps({"result": d if isinstance(d, str) else "```json\n" + json.dumps(d, ensure_ascii=False) + "\n```", **k}))
def seen(): return json.loads((T / "seen.json").read_text())
def fails(f, word):
    try: f()
    except ai.AIError as e: assert word in str(e), e
    else: raise AssertionError("ต้องไม่สำเร็จ")
def wait(id, *st):
    for _ in range(80):
        j = db.get("job", id)
        if j["status"] in st: return j
        time.sleep(.1)
    raise AssertionError((j["status"], j["error"]))

H = {"x-paiclip": "1"}
with TestClient(main.app, base_url="http://localhost:8787", client=("127.0.0.1", 5)) as c:
    def ok(r): assert r.status_code == 200, (r.status_code, r.text[:300]); return r.json()
    b = ok(c.get("/api/boot")); assert (b["ai"], b["claude"]) == ("claude", "ready"), b["claude"]
    # ข้อความผิดพลาดที่คนอ่านเข้าใจ
    answer("Not logged in - Please run /login", is_error=True); fails(lambda: ai.ask(["x"]), "ล็อกอิน")
    answer("You've hit your limit", is_error=True); fails(lambda: ai.ask(["x"]), "โควตา")
    answer("", stop_reason="refusal"); fails(lambda: ai.ask(["x"]), "ไม่ตอบ")
    answer("ไม่ใช่ JSON"); fails(lambda: ai.ask(["x"]), "ไม่ครบ")
    # เขียนบทจากวิดีโอจริง
    f = db.MEDIA / "a.mp4"; media.run(["-f", "lavfi", "-t", 6, "-i", "testsrc2=s=360x640:r=30", "-pix_fmt", "yuv420p", f]); m = pipeline.add_media(f, "a.mp4")
    line = lambda t, s: {"text": t, "clip": 0, "start": s, "label": "", "number": 0, "price": False}
    answer({"clips": [{"theme": "tech", "headline": "ลมแรง", "caption": "ก", "hashtags": ["พัดลม"], "lines": [line("หนึ่ง", 0), line("สอง", 2), line("สาม", 4)]}]})
    j = wait(ok(c.post("/api/jobs", headers=H, json={"media": [{"id": m["id"]}], "brief": "ลองดู"}))["id"], "review", "error"); assert j["status"] == "review", j["error"]
    s = seen(); a = s["args"]
    assert a[a.index("--tools") + 1] == "" and "--safe-mode" in a and a[a.index("--model") + 1] == "opus" and s["cwd"] == [], a
    assert sum(x["type"] == "image" for x in s["content"]) >= 2 and j["plan"][0]["theme"] == "tech"
    # สั่งแก้บทที่รอตรวจ: ตัด สลับ เพิ่ม และค่าที่ไม่รู้จักต้องถูกทิ้ง
    answer({"say": "สลับแล้ว", "headline": "ใหม่", "style": {"grade": "vivid", "sfx": "boom", "speed": 9, "subs": "no", "secret": 1}, "lines": [{"from": 2}, {"from": 0, "text": "หนึ่งใหม่"}, {"from": None, "text": "สี่", "clip": 0, "start": 3}, {"from": 77}, 5]})
    r = ok(c.post(f"/api/jobs/{j['id']}/ai-edit", headers=H, json={"n": 0, "text": "สลับ", "plan": j["plan"]}))
    assert [x["text"] for x in r["plan"][0]["lines"]] == ["สาม", "หนึ่งใหม่", "สี่"] and r["plan"][0]["headline"] == "ใหม่" and r["say"] == "สลับแล้ว" and "take" not in r["plan"][0]["lines"][0], r["plan"]
    assert (r["cfg"]["grade"], r["cfg"]["sfx"], r["cfg"]["speed"], r["cfg"]["subs"]) == ("vivid", "light", 1.6, True) and "secret" not in r["cfg"]
    assert c.post(f"/api/jobs/{j['id']}/ai-edit", headers=H, json={"n": 0, "text": " "}).status_code == 400
    assert c.post(f"/api/jobs/{j['id']}/ai-edit", headers=H, json={"n": 5, "text": "x"}).status_code == 409
    # เสียงที่อัดแล้ว: ย้ายตามบรรทัด แก้คำพูดไม่ได้
    cfg, dur, plan = {**j["cfg"], "voice": "read"}, [6.0], j["plan"][0]
    e, _, _ = ai.edit_plan(plan, cfg, None, "x", [], dur, True)
    assert [(x["text"], x["take"]) for x in e["lines"]] == [("สาม", 2), ("หนึ่ง", 0)], e["lines"]
    rec = pipeline.REC / j["id"]; rec.mkdir(parents=True)
    for i in range(3): (rec / f"0_{i}").write_text(str(i))
    n = main.copy_job({"n": 0}, j, cfg, e); assert [(pipeline.REC / n["id"] / f"0_{i}").read_text() for i in (0, 1)] == ["2", "0"]
    # พากย์ทับและเสียงจากวิดีโอ
    e, _, _ = ai.edit_plan(plan, {**cfg, "voice": "dub"}, None, "x", [], dur, True); assert [x["text"] for x in e["lines"]] == ["หนึ่ง", "สอง", "สาม"]
    own = {**plan, "lines": [{**x, "dur": 1.0} for x in plan["lines"]]}
    answer({"lines": [{"from": 1, "start": 5, "text": "ซับใหม่"}]}); e, _, _ = ai.edit_plan(own, {**cfg, "voice": "original"}, None, "x", [], dur, True)
    assert [(x["text"], x["start"], x["dur"]) for x in e["lines"]] == [("ซับใหม่", 2.0, 1.0)], e["lines"]
    # หยุดงานระหว่างรอ Claude ต้องหยุดทันที
    answer({}, sleep=20); k = ok(c.post("/api/jobs", headers=H, json={"media": [{"id": m["id"]}]})); wait(k["id"], "running"); time.sleep(2)
    t = time.time(); c.post(f"/api/jobs/{k['id']}/cancel", headers=H); assert wait(k["id"], "canceled", "error")["status"] == "canceled" and time.time() - t < 5
    # ออกจากระบบแล้วต้องกลับไปแบบไม่มี AI
    (T / "out").touch(); r = ok(c.put("/api/settings", headers=H, json={})); assert (r["ai"], r["claude"]) == ("", "login")
    r = ok(c.put("/api/settings", headers=H, json={"gemini_key": "k" * 20})); assert r["ai"] == "gemini"
    assert ok(c.put("/api/settings", headers=H, json={"writer": "claude"}))["ai"] == ""
print("PASS")
