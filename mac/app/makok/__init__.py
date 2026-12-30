"""MaKokTTS ในเครื่อง (ทดลอง): โมเดล, คิว, โปรเซสที่โหลดโมเดล และเสียงที่บันทึกไว้

ไม่มีอะไรถูกโหลด ติดตั้ง หรือดาวน์โหลดจนกว่าผู้ใช้จะเปิดใช้และกดเอง ตัวโมเดลอยู่ใน worker.py ซึ่งเป็นโปรเซสแยก
แอปจึงเปิดเร็วเท่าเดิม และหน่วยความจำคืนครบเมื่อปิดโปรเซสนั้น
"""
import hashlib, json, os, platform, queue, re, shutil, subprocess, sys, threading, time, uuid, wave
from collections import deque
from pathlib import Path
import httpx
from .. import db, media
from ..ai import EMOTIONS as _E, AIError

HERE = Path(__file__).resolve().parent
ROOT = db.DATA / "makok"
ENV, MODELS, REFS, TESTS = (ROOT / n for n in ("env", "models", "refs", "tests"))
PY = ENV / "bin/python"
IDLE = 300  # วินาทีที่ไม่ได้ใช้แล้วคืนหน่วยความจำ

# ---------- โมเดล: ล็อกรุ่นและ sha256 เพื่อให้แน่ใจว่าเป็น MaKokTTS-v1 จริง ----------
REPO, REV = "pythainlp/MaKokTTS-v1", "d1916051e11f0ce865f6ee498bd7a05d111c67bf"
_TOK = {"merges.txt": (1671839, "599bab54075088774b1733fde865d5bd747cbcc7a547c5bc12610e874e26f5e3"),
        "vocab.json": (2776833, "ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910"),
        "tokenizer_config.json": (7344, "dc3c31c3bdaedd5016382bb3cbe07323026775ad51f5a4fb564505992ae4a670")}
SOURCES = {
    "onnx": ("onnx/", {**_TOK,
        "onnx_config.json": (440, "30cf07a146bc67e19330a44f6f8c465675146c0ab7666379e58d7a7f0572f3da"),
        "codec_embed.onnx": (12583158, "f1cc6e3d09c8874c9d6dfbefb207a4508685c1a771cf0a8ac5ed71cf6d27f473"),
        "speaker_encoder.onnx": (35625110, "4d568537b91230b2f5ca21c93737881ea28331742539802181eab36156757be2"),
        "speech_decoder.onnx": (456658483, "dbff4b0d57d964067b9ac04688684d3a86d04f031bdf212d822a96bc030251cb"),
        "code_predictor.onnx": (580809773, "a39d3d182fe619cc66bc1daf8354fb1a0752bc6faff4ecc4c4df0b276e1eedb8"),
        "text_project.onnx": (1269839114, "3fbe79188f120c986429427d8647392588d08b537cf79180268f246723b00adf"),
        "talker.onnx": (1776691118, "be45ad717311d94eae147a2410939e841127ff877d0c500e4eba280a29a549f2")}),
    "torch": ("", {**_TOK,
        "config.json": (4494, "2e714c787c8edb98b05432685cddb634add2de4d4e645f653d68251ef72ba011"),
        "generation_config.json": (245, "f1b90b4513f3b34c62851049e2492d7b4c5940daf1276f89c82b8ef04127f3aa"),
        "preprocessor_config.json": (127, "efdde1022ea9d76928bf7a9cd53139138f5ba2e466e837f08f6105ab1af1c119"),
        "speech_tokenizer/config.json": (2336, "ee65bb901c876664ab8707c487157aa1a6ee57c65969b28fb5ec9dc211e68167"),
        "speech_tokenizer/configuration.json": (76, "6bc26d64eb5024b4d1dab5a52371958b429256d6c9d59787f1f5294a54e0cebd"),
        "speech_tokenizer/preprocessor_config.json": (234, "fcb3805e597e786d4067706e602f6688524640f8d3396790e2e09b5942fcbdfb"),
        "speech_tokenizer/model.safetensors": (682293092, "836b7b357f5ea43e889936a3709af68dfe3751881acefe4ecf0dbd30ba571258"),
        "model.safetensors": (1829344272, "8e6271f98e50556dd7b5b94533e94ee502dcb532b429a6373cceff7c61bb75cd")})}
SAMPLE_SHA = "50f2f0d71238442fba2cf6a27e94610abe6b22d985502403a33be80f342614fc"
QWEN_BASE = "180b3b10eb1c9f1b4db7806d5475bae3071c0243c299d49926bab1da3b6946f6"  # ขนาดไฟล์เท่า MaKokTTS เป๊ะ ต่างกันที่เนื้อใน
# หน่วยความจำโดยประมาณ (MB) ใช้ตัดสินว่าเปิดไหวไหมเท่านั้น ตัวเลขที่แสดงผู้ใช้วัดจริงทุกครั้ง
VARIANTS = {("mlx", "bf16"): ("torch", 3500), ("mlx", "int8"): ("torch", 2800), ("mlx", "int4"): ("torch", 2400),
            ("onnx", "fp32"): ("onnx", 5200), ("onnx", "int8"): ("onnx", 3900), ("onnx", "int4"): ("onnx", 3500)}
RUNTIMES = {"auto": "อัตโนมัติ", "mlx": "MLX", "onnx": "ONNX CPU"}

# ---------- แท็กอารมณ์ ----------
EMOTIONS = dict(zip(_E, ("ปกติ", "ดีใจ", "เศร้า", "โกรธ", "กลัว", "ประหลาดใจ", "สงบ", "กระซิบ", "เสียงดัง")))
TAG = re.compile(r"\[(" + "|".join(EMOTIONS) + r")\]", re.I)


def plain(text):
    """ข้อความที่ไม่มีแท็กอารมณ์ สำหรับซับและเสียงจากบริการอื่น"""
    return re.sub(r"\s{2,}", " ", TAG.sub(" ", text)).strip() if TAG.search(text) else text


def plain_plan(plan):
    return {**plan, "lines": [{**l, "text": plain(l["text"])} for l in plan["lines"]]}


def tagged(text, emotion=""):
    text = TAG.sub(lambda m: m[0].lower(), re.sub(r"\s+", " ", text).strip())
    return text if TAG.match(text) else f"[{emotion if emotion in EMOTIONS else 'neutral'}]{text}"


def pieces(text, size=180):
    """แบ่งข้อความยาวเป็นท่อน โดยพาอารมณ์ล่าสุดไปขึ้นต้นท่อนถัดไป"""
    out, cur, mood = [], "", "[neutral]"
    for w in re.findall(r"\[\w+\]|[^\s\[]+\s*|\s+|\[", text):
        if cur and not TAG.fullmatch(w) and len(plain(cur + w)) > size:
            out.append(cur.strip())
            cur = mood
        if TAG.fullmatch(w):
            mood = w
        cur += w
    return [p for p in out + [cur.strip()] if plain(p)]


# ---------- สถานะเครื่อง ----------
def enabled():
    return db.setting("makok_enabled") == "1"


def mlx_supported():
    if os.environ.get("PAICLIP_MLX_CPU"):  # สำหรับทดสอบบน Linux เท่านั้น
        return True
    return sys.platform == "darwin" and platform.machine() == "arm64" and int(platform.mac_ver()[0].split(".")[0] or 0) >= 14


def _marker(f):
    try:
        return json.loads(f.read_text())
    except (OSError, ValueError):
        return None


def env_ready():
    m = _marker(ENV / "ready.json")
    return bool(m and PY.exists() and m.get("req") == _req_hash())


def _reqs():
    return [HERE / "requirements.txt"] + ([HERE / "requirements-mlx.txt"] if mlx_supported() else [])


def _req_hash():
    return hashlib.sha256(b"".join(f.read_bytes() for f in _reqs())).hexdigest()[:16]


def path_of(rt, q):
    return MODELS / ("src-onnx" if (rt, q) == ("onnx", "fp32") else f"{rt}-{q}")


def has(d):
    m = _marker(d / "ready.json")
    return bool(m and m.get("rev") == REV)


def ready(rt, q):
    return env_ready() and has(path_of(rt, q)) and (rt != "mlx" or mlx_supported())


def size_of(d):
    return sum(f.stat().st_size for f in d.rglob("*") if f.is_file()) if d.exists() else 0


def available_mb():
    """หน่วยความจำที่ยังใช้ได้ คืน None ถ้าอ่านไม่ได้"""
    try:
        if sys.platform == "darwin":
            o = subprocess.run(["vm_stat"], capture_output=True, text=True, timeout=5).stdout
            page = int(re.search(r"page size of (\d+)", o)[1])
            n = lambda k: int(m[1]) if (m := re.search(rf"Pages {k}:\s+(\d+)", o)) else 0
            return sum(map(n, ("free", "inactive", "speculative", "purgeable"))) * page / 1048576
        return int(re.search(r"MemAvailable:\s+(\d+)", Path("/proc/meminfo").read_text())[1]) / 1024
    except (OSError, TypeError, subprocess.SubprocessError):
        return None


def pressure():
    """1 ปกติ 2 เริ่มตึง 4 วิกฤต (ค่าของ macOS)"""
    if sys.platform != "darwin":
        return 1
    try:
        return int(subprocess.run(["sysctl", "-n", "kern.memorystatus_vm_pressure_level"], capture_output=True, text=True, timeout=5).stdout)
    except (ValueError, OSError, subprocess.SubprocessError):
        return 1


def candidates(rt="auto", q="auto"):
    """รุ่นที่พร้อมใช้ เรียงตามที่ควรลองก่อน เลือกเจาะจงแล้วจะไม่สลับไปรุ่นอื่นเอง"""
    ok = [k for k in VARIANTS if ready(*k) and rt in ("auto", k[0])]
    if rt == "auto":
        return sorted(ok, key=lambda k: (k[0] != "mlx", q not in ("auto", k[1])))
    return [k for k in ok if q in ("auto", k[1])]


def status():
    w = _worker
    return {"enabled": enabled(), "env": env_ready(), "mlx": mlx_supported(), "machine": f"{platform.system()} {platform.machine()}",
            "loaded": {"runtime": w.key[0], "quant": w.key[1], "device": w.info["device"]} if w and w.info else None,
            "auto": next(iter(candidates()), None), "env_size": size_of(ENV) if ENV.exists() and not task["busy"] else 0,
            "sources": [{"id": k, "ready": has(MODELS / f"src-{k}"), "size": sum(s for s, _ in fs.values())} for k, (_, fs) in SOURCES.items()],
            "variants": [{"runtime": r, "quant": q, "ready": ready(r, q), "files": has(path_of(r, q)), "source": s, "supported": r != "mlx" or mlx_supported(),
                          "size": size_of(path_of(r, q))} for (r, q), (s, _) in VARIANTS.items()],
            "task": {k: v for k, v in task.items() if k != "proc"}}


# ---------- เตรียมโมเดล (ทำเมื่อผู้ใช้สั่งเท่านั้น ทีละงาน) ----------
task = {"busy": False, "step": "", "done": 0, "total": 0, "error": "", "stop": False, "proc": None}
_task_lock = threading.Lock()


def _check():
    if task["stop"]:
        raise media.Canceled()


def _run(cmd, step, env=None):
    task.update(step=step, done=0, total=0)
    ROOT.mkdir(parents=True, exist_ok=True)
    with open(ROOT / "setup.log", "w+", errors="replace") as log:
        p = task["proc"] = subprocess.Popen([str(c) for c in cmd], stdout=log, stderr=log, stdin=subprocess.DEVNULL, env={**os.environ, **(env or {})})
        try:
            while p.poll() is None:
                _check()
                time.sleep(0.2)
        finally:
            if p.poll() is None:
                p.kill()
                p.wait()
            task["proc"] = None
        if p.returncode:
            log.seek(0)
            tail = [l.strip() for l in log.read().splitlines() if l.strip()][-1:]
            raise AIError(f"{step} ไม่สำเร็จ: {' '.join(tail)[:300]} (ดู {ROOT / 'setup.log'})")


def _finish(d, **info):
    (d / "ready.json").write_text(json.dumps({"rev": REV, "at": time.time(), **info}))


def install_env():
    if env_ready():
        return
    shutil.rmtree(ENV, ignore_errors=True)
    uv = next((u for u in (db.DATA.parent / "bin/uv", shutil.which("uv")) if u and Path(u).exists()), None)
    req = [x for f in _reqs() for x in ("-r", f)]
    ROOT.mkdir(parents=True, exist_ok=True)
    if uv:
        _run([uv, "venv", "--python", sys.executable, ENV], "สร้างที่ติดตั้งแยก")
        _run([uv, "pip", "install", "--python", PY, *req], "ติดตั้งตัวรันโมเดล", {"UV_CACHE_DIR": str(ROOT / "uv-cache")})
        shutil.rmtree(ROOT / "uv-cache", ignore_errors=True)
    else:
        _run([sys.executable, "-m", "venv", ENV], "สร้างที่ติดตั้งแยก")
        _run([PY, "-m", "pip", "install", "--no-cache-dir", *req], "ติดตั้งตัวรันโมเดล")
    (ENV / "ready.json").write_text(json.dumps({"req": _req_hash()}))


def _need_space(n):
    if shutil.disk_usage(db.DATA).free < n + 1e9:
        raise AIError(f"พื้นที่ใน Mac ไม่พอ ต้องว่างอีกราว {(n + 1e9) / 1e9:.1f} GB")


def _sha(f):
    h = hashlib.sha256()
    with open(f, "rb") as r:
        while b := r.read(1 << 22):
            _check()
            h.update(b)
            task["done"] += len(b)
    return h.hexdigest()


def download(src):
    d = MODELS / f"src-{src}"
    if has(d):
        return
    prefix, files = SOURCES[src]
    have = sum(f.stat().st_size for f in d.rglob("*") if f.is_file()) if d.exists() else 0
    _need_space(sum(s for s, _ in files.values()) - have)
    task.update(step="ดาวน์โหลดโมเดล", done=0, total=sum(s for s, _ in files.values()))
    base = 0
    for name, (size, sha) in files.items():
        f, part = d / name, d / (name + ".part")
        f.parent.mkdir(parents=True, exist_ok=True)
        for i in range(5):
            if f.exists():
                break
            at = part.stat().st_size if part.exists() else 0
            try:
                if at < size:
                    with httpx.stream("GET", f"https://huggingface.co/{REPO}/resolve/{REV}/{prefix}{name}", follow_redirects=True, timeout=60,
                                      headers={"Range": f"bytes={at}-"} if at else {}) as r:
                        r.raise_for_status()
                        with open(part, "ab" if r.status_code == 206 else "wb") as w:
                            for b in r.iter_bytes(1 << 20):
                                _check()
                                w.write(b)
                                task["done"] = base + w.tell()
                h = hashlib.sha256()
                with open(part, "rb") as r:
                    while b := r.read(1 << 22):
                        _check()
                        h.update(b)
                if h.hexdigest() == sha:
                    part.replace(f)
                else:
                    part.unlink()
            except httpx.HTTPError as e:
                if i == 4:
                    raise AIError("ดาวน์โหลดโมเดลไม่สำเร็จ ตรวจอินเทอร์เน็ตแล้วกดอีกครั้ง จะโหลดต่อจากเดิม") from e
                time.sleep(2 * (i + 1))
        if not f.exists():
            raise AIError(f"ไฟล์ {name} ที่ดาวน์โหลดไม่ตรงกับ MaKokTTS-v1")
        base += size
        task["done"] = base
    _finish(d)


def import_folder(path):
    root = Path(path).expanduser()
    if not root.is_dir():
        raise AIError("ไม่พบโฟลเดอร์นี้")
    found = 0
    for src, (prefix, files) in SOURCES.items():
        at = next((p for p in (root / prefix, root) if all((p / n).is_file() for n in files)), None)
        if not at:
            continue
        task.update(step="ตรวจว่าเป็น MaKokTTS-v1", done=0, total=sum(s for s, _ in files.values()))
        for n, (size, sha) in files.items():
            got = _sha(at / n) if (at / n).stat().st_size == size or n == "model.safetensors" else ""
            if got == QWEN_BASE:
                raise AIError("โฟลเดอร์นี้เป็น Qwen3-TTS Base ไม่ใช่ MaKokTTS-v1 จึงไม่นำเข้า")
            if got != sha:
                raise AIError(f"ไฟล์ {n} ไม่ตรงกับ MaKokTTS-v1 จึงไม่นำเข้า")
        found += 1
        d = MODELS / f"src-{src}"
        if has(d):
            continue
        _need_space(task["total"])
        task.update(step="คัดลอกโมเดล", done=0)
        for n, (size, _) in files.items():
            _check()
            (d / n).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(at / n, d / n)
            task["done"] += size
        _finish(d)
    if not found:
        raise AIError("ไม่พบไฟล์โมเดลครบชุดในโฟลเดอร์นี้ ต้องเป็นโฟลเดอร์ที่ดาวน์โหลดจาก pythainlp/MaKokTTS-v1")


def build(rt, q):
    dst = path_of(rt, q)
    if has(dst):
        return
    src = MODELS / f"src-{VARIANTS[rt, q][0]}"
    _need_space(size_of(src))
    tmp = MODELS / f"tmp-{rt}-{q}"
    shutil.rmtree(tmp, ignore_errors=True)
    shutil.rmtree(dst, ignore_errors=True)
    try:
        _run([PY, "-I", HERE / "convert.py", rt, q, src, tmp], f"แปลงเป็น {RUNTIMES[rt]} {q.upper()}")
        (tmp / "ready.json").unlink(missing_ok=True)
        tmp.replace(dst)
        _finish(dst, source=src.name)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def prepare(rt, q):
    install_env()
    if not has(path_of(rt, q)):
        download(VARIANTS[rt, q][0])
        build(rt, q)


def start(fn, *a):
    with _task_lock:
        if task["busy"]:
            raise AIError("กำลังเตรียมโมเดลอยู่ รอให้เสร็จหรือกดหยุดก่อน")
        task.update(busy=True, step="เริ่ม", done=0, total=0, error="", stop=False)

    def go():
        try:
            fn(*a)
        except media.Canceled:
            task["error"] = "หยุดแล้ว กดเตรียมอีกครั้งเพื่อทำต่อจากเดิม"
        except AIError as e:
            task["error"] = str(e)
        except Exception as e:
            import logging
            logging.getLogger("paiclip").exception("makok setup failed")
            task["error"] = f"เตรียมโมเดลไม่สำเร็จ ({type(e).__name__}: {e})"[:300]
        finally:
            task.update(busy=False, step="")
    threading.Thread(target=go, daemon=True).start()


def remove(what):
    """ลบโมเดลหนึ่งรุ่น ไฟล์ต้นฉบับ หรือทั้งหมด (เสียงที่บันทึกไว้ไม่ถูกลบ)"""
    if task["busy"]:
        raise AIError("กำลังเตรียมโมเดลอยู่ หยุดก่อนแล้วค่อยลบ")
    if gate.line:
        raise AIError("กำลังสร้างเสียงอยู่ รอให้เสร็จก่อน")
    close()
    if what == "all":
        for d in (MODELS, ENV):
            shutil.rmtree(d, ignore_errors=True)
    elif what in {"src-onnx", "src-torch"} | {f"{r}-{q}" for r, q in VARIANTS}:
        shutil.rmtree(MODELS / what, ignore_errors=True)
    else:
        raise AIError("ไม่รู้จักโมเดลนี้")


# ---------- โปรเซสโมเดล ----------
class Broken(Exception):
    """โมเดลหรือ runtime มีปัญหา (ไม่ใช่ผู้ใช้ยกเลิก)"""


class Worker:
    def __init__(self, key):
        self.key, self.info, self.used, self.q = key, None, time.time(), queue.Queue()
        env = {k: v for k, v in os.environ.items() if k in ("PATH", "HOME", "TMPDIR", "LANG", "LC_ALL")}
        ROOT.mkdir(parents=True, exist_ok=True)
        with open(ROOT / "worker.log", "w") as log:
            self.p = subprocess.Popen([str(PY), "-I", "-u", str(HERE / "worker.py")], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=log,
                                      text=True, encoding="utf-8", env=env)
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self.p.stdout:
            self.q.put(json.loads(line))
        self.q.put({"ev": "error", "error": "โปรเซสโมเดลปิดไปเอง อาจเพราะหน่วยความจำไม่พอ", "dead": True})

    def send(self, **k):
        try:
            self.p.stdin.write(json.dumps(k, ensure_ascii=False) + "\n")
            self.p.stdin.flush()
        except OSError as e:
            raise Broken("โปรเซสโมเดลปิดไปแล้ว") from e

    def call(self, stop=None, progress=None, **k):
        self.send(**k)
        asked = 0
        while True:
            self.used = time.time()
            try:
                r = self.q.get(timeout=0.2)
            except queue.Empty:
                r = None
            if r and r["ev"] == "progress":
                if progress:
                    progress(r["seconds"])
            elif r and r["ev"] == "canceled":
                raise media.Canceled()
            elif r and r["ev"] == "error":
                if r.get("dead") and asked:
                    raise media.Canceled()
                raise Broken(r["error"])
            elif r:
                if asked:
                    raise media.Canceled()
                return r
            if stop and stop():
                if not asked:
                    asked = time.time()
                    if k["op"] == "speak":
                        self.send(op="cancel")
                    else:
                        self.kill()
                elif time.time() - asked > 5:
                    self.kill()

    def kill(self):
        self.p.kill()
        self.p.wait()


class Gate:
    """คิวสร้างเสียง ทีละงานตามลำดับที่มาถึง ใช้ร่วมกันทั้ง Voice Lab และงานตัดคลิป"""

    def __init__(self):
        self.cv, self.line = threading.Condition(), deque()

    def enter(self, stop=None):
        me = object()
        with self.cv:
            self.line.append(me)
            while self.line[0] is not me:
                self.cv.wait(0.3)
                if stop and stop():
                    self.line.remove(me)
                    self.cv.notify_all()
                    raise media.Canceled()

    def leave(self):
        with self.cv:
            self.line.popleft()
            self.cv.notify_all()


gate, _worker, _reaper = Gate(), None, None


def _drop():
    global _worker
    if _worker:
        _worker.kill()
        _worker = None


def close():
    """ปิดโมเดลและคืนหน่วยความจำ (รอให้งานที่กำลังสร้างเสียงจบก่อน)"""
    gate.enter()
    try:
        _drop()
    finally:
        gate.leave()


def _reap():
    while True:
        time.sleep(5)
        w = _worker
        if w and (time.time() - w.used > IDLE or time.time() - w.used > 5 and pressure() >= 2) and not gate.line:
            close()


def _open(key, stop):
    """คืน (worker, เวลาโหลดรอบนี้) เปิดได้ทีละรุ่นเพื่อไม่ให้หน่วยความจำบวม"""
    global _worker, _reaper
    if _worker and _worker.key == key and _worker.p.poll() is None:
        return _worker, 0.0
    _drop()
    need, free = VARIANTS[key][1], available_mb()
    if pressure() >= 4 or free is not None and free < need * 0.7:
        raise Broken(f"หน่วยความจำว่างไม่พอ ต้องใช้ราว {need / 1024:.1f} GB ปิดแอปอื่นหรือเลือกรุ่นที่เล็กกว่า")
    _worker = Worker(key)
    if not _reaper:
        _reaper = threading.Thread(target=_reap, daemon=True)
        _reaper.start()
    try:
        _worker.info = _worker.call(stop, op="load", runtime=key[0], dir=str(path_of(*key)))
    except BaseException:
        _drop()
        raise
    return _worker, _worker.info["load_s"]


def generate(text, ref, ref_text="", runtime="auto", quant="auto", seed=1, out=None, stop=None, progress=None):
    """สร้างไฟล์ WAV 24 kHz ที่ out คืนตัวเลขที่วัดจริง text ต้องมีแท็กอารมณ์นำแล้ว"""
    if not enabled():
        raise AIError("ยังไม่ได้เปิดใช้ MaKokTTS เปิดได้ในหน้า Voice Lab")
    if not Path(ref).is_file():
        raise AIError("ไม่พบเสียงต้นแบบ เลือกหรืออัดเสียงใหม่ใน Voice Lab")
    ps, notes = pieces(text), []
    if not ps:
        raise AIError("ใส่ข้อความที่จะให้พูดก่อน")
    gate.enter(stop)
    try:
        keys = candidates(runtime, quant)
        if not keys:
            raise AIError("ยังไม่ได้เตรียมโมเดลรุ่นที่เลือก เตรียมได้ในหน้า Voice Lab")
        if runtime == "auto" and keys[0][0] != "mlx":
            notes.append("ใช้ ONNX CPU เพราะ" + ("ยังไม่ได้เตรียมรุ่น MLX" if mlx_supported() else "เครื่องนี้ใช้ MLX ไม่ได้"))
        for n, key in enumerate(keys):
            tmp = [Path(out).with_suffix(f".p{i}") for i in range(len(ps))]
            try:
                w, load = _open(key, stop)
                rs, base = [], 0.0
                for p, f in zip(ps, tmp):
                    rs.append(w.call(stop, (lambda s, b=base: progress(b + s)) if progress else None, op="speak", text=p, ref=str(ref),
                                     ref_text=ref_text, out=str(f), seed=seed))
                    base += rs[-1]["audio_s"]
                _join(tmp, out)
                break
            except Broken as e:
                _drop()
                if n == len(keys) - 1:
                    raise AIError(f"MaKokTTS สร้างเสียงไม่สำเร็จ: {e}") from e
                notes.append(f"{RUNTIMES[key[0]]} {key[1].upper()} ใช้ไม่ได้ ({e}) จึงเปลี่ยนไปใช้รุ่นถัดไป")
            finally:
                for f in tmp:
                    f.unlink(missing_ok=True)
        if quant not in ("auto", key[1]):
            notes.append(f"ไม่มีรุ่น {quant.upper()} ที่พร้อมใช้ จึงใช้ {key[1].upper()}")
        if ref_text and rs[0]["mode"] != "icl":
            notes.append("รุ่น ONNX ใช้เฉพาะน้ำเสียงจากไฟล์ ยังไม่ใช้คำถอดเสียง")
        if any(r["capped"] for r in rs):
            notes.append("เสียงถูกตัดที่ความยาวสูงสุด ควรสร้างใหม่")
        infer, secs = sum(r["infer_s"] for r in rs), _seconds(out)
        return {"runtime": key[0], "quant": key[1], "device": w.info["device"], "version": w.info["version"], "mode": rs[0]["mode"], "load_s": load,
                "cold": load > 0, "infer_s": round(infer, 2), "audio_s": round(secs, 2), "rtf": round(infer / max(secs, 0.01), 2),
                "peak_mb": max(r["peak_mb"] for r in rs), "mlx_peak_mb": max((r.get("mlx_peak_mb", 0) for r in rs)) or None, "notes": notes}
    finally:
        gate.leave()


def _seconds(f):
    with wave.open(str(f), "rb") as w:
        return w.getnframes() / w.getframerate()


def _join(parts, out):
    part = Path(out).with_suffix(".tmp")
    with wave.open(str(part), "wb") as w:
        w.setparams((1, 2, 24000, 0, "NONE", ""))
        for i, f in enumerate(parts):
            if i:
                w.writeframes(b"\0\0" * 4320)  # เว้น 0.18 วินาทีระหว่างท่อน
            with wave.open(str(f), "rb") as r:
                w.writeframes(r.readframes(r.getnframes()))
    part.replace(out)


# ---------- เสียงต้นแบบและเสียงที่บันทึกไว้ ----------
def add_ref(data, name):
    """เก็บเสียงต้นแบบเป็น WAV 24 kHz โมโน ในเครื่องเท่านั้น"""
    REFS.mkdir(parents=True, exist_ok=True)
    f = uuid.uuid4().hex[:16]
    raw, out = REFS / f"{f}.in", REFS / f"{f}.wav"
    try:
        raw.write_bytes(data)
        x = media.trim(media.load_audio(raw), 0.1)
        secs = len(x) / media.SR
        if not 2.5 <= secs <= 20:  # นับหลังตัดเงียบหัวท้าย
            raise media.MediaError(f"เสียงต้นแบบต้องยาว 3 ถึง 20 วินาที (แนะนำ 5 ถึง 10) ไฟล์นี้มีเสียงพูด {secs:.1f} วินาที")
        raw.write_bytes(media.wav_bytes(x))
        media.run(["-i", raw, "-vn", "-ac", 1, "-ar", 24000, "-c:a", "pcm_s16le", "-map_metadata", -1, "-f", "wav", "-bitexact", out])
    finally:
        raw.unlink(missing_ok=True)
    return db.add("mref", {"name": str(name or "เสียงต้นแบบ")[:60], "file": out.name, "seconds": round(secs, 1)})


def sample_ref():
    """เสียงตัวอย่างที่ PyThaiNLP แจกมากับโมเดล ไว้ลองก่อนมีเสียงของตัวเอง"""
    try:
        r = httpx.get(f"https://huggingface.co/{REPO}/resolve/{REV}/samples/showcase_neutral_to_sad.wav", follow_redirects=True, timeout=60)
        r.raise_for_status()
    except httpx.HTTPError as e:
        raise AIError("โหลดเสียงตัวอย่างไม่ได้ ตรวจอินเทอร์เน็ต") from e
    if hashlib.sha256(r.content).hexdigest() != SAMPLE_SHA:
        raise AIError("เสียงตัวอย่างที่ได้มาไม่ตรงกับต้นฉบับ")
    return {**add_ref(r.content, "เสียงตัวอย่าง MaKokTTS"), "ref_text": "ผมมีข่าวร้าย คุณยายจากเราไปแล้ว"}


def ref_path(id):
    r = db.get("mref", str(id or ""))
    if not r:
        raise AIError("เลือกเสียงต้นแบบก่อน")
    return REFS / r["file"]


def del_ref(id):
    if any(p["ref"] == id for p in db.all("mvoice")):
        raise AIError("เสียงต้นแบบนี้ใช้อยู่ในเสียงที่บันทึกไว้ ลบเสียงนั้นก่อน")
    if r := db.get("mref", id):
        (REFS / r["file"]).unlink(missing_ok=True)
        db.delete("mref", id)


def engine():
    """รายการใน "เสียงพากย์" ของหน้าสร้างคลิป มีเฉพาะตอนเปิดใช้"""
    vs = [{"id": p["id"], "name": p["name"]} for p in db.all("mvoice")]
    ok = bool(candidates())
    return {"id": "makok", "name": "MaKokTTS ในเครื่อง", "ready": ok and bool(vs), "hint": "" if ok and vs else "บันทึกเสียงใน Voice Lab ก่อน" if ok else "เตรียมโมเดลใน Voice Lab ก่อน",
            "voices": vs or [{"id": "", "name": "ยังไม่มีเสียงที่บันทึกไว้"}]}


def speak(text, voice, emotion="", take=0, stop=None, progress=None):
    """เสียงหนึ่งประโยคสำหรับคลิป แคชไว้ take เปลี่ยนเมื่อผู้ใช้กดสร้างใหม่"""
    p = db.get("mvoice", voice or "")
    if not p:
        raise AIError("เลือกเสียง MaKokTTS ที่บันทึกไว้ก่อน สร้างได้ในหน้า Voice Lab")
    t, seed = tagged(text, emotion or p["emotion"]), int(p["seed"]) + int(take)
    key = json.dumps([REV, p["ref"], p["ref_text"], p["runtime"], p["quant"], seed, t], ensure_ascii=False)
    f = db.CACHE / ("makok_" + hashlib.sha256(key.encode()).hexdigest()[:32] + ".wav")
    if not f.exists():
        generate(t, ref_path(p["ref"]), p["ref_text"], p["runtime"], p["quant"], seed, f, stop, progress)
    return f


def speak_lines(lines, voice, stop=None, step=None):
    out = []
    for i, l in enumerate(lines):
        if step:
            step(i, len(lines))
        out.append(speak(l["text"], voice, l.get("emotion", ""), l.get("take", 0), stop))
    return out


def relax():
    """ก่อนเรนเดอร์วิดีโอ ถ้าหน่วยความจำเริ่มตึงให้คืนของโมเดลก่อน"""
    free = available_mb()
    if _worker and (pressure() >= 2 or free is not None and free < 3000):
        close()
