"""เรียก Claude Code ที่ติดตั้งและล็อกอินไว้ในเครื่อง ไม่ต้องมี API key แยก"""
import json, os, shutil, subprocess, tempfile, threading, time
from pathlib import Path

MODELS = {"opus": "Opus (เก่งสุด)", "sonnet": "Sonnet (เร็วกว่า)", "haiku": "Haiku (ประหยัดสุด)"}
_lock, _seen = threading.Lock(), [0.0, "missing"]


class CLIError(Exception):
    pass


def find():
    # แอปที่เปิดจากไอคอนไม่ได้ PATH ของ Terminal จึงต้องหาตามที่ติดตั้งปกติด้วย
    h = Path.home()
    own = os.environ.get("CLAUDE_CLI")
    for p in [own] if own else [shutil.which("claude"), h / ".local/bin/claude", h / ".claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]:
        if p and os.access(p, os.X_OK) and Path(p).is_file():
            return str(p)


def _env(exe):
    # ตัวที่ติดตั้งผ่าน npm ต้องหา node เจอ
    return {**os.environ, "PATH": os.pathsep.join([str(Path(exe).parent), os.environ.get("PATH", ""), "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"])}


def status(fresh=False):
    """missing = ไม่ได้ติดตั้ง, login = ยังไม่ล็อกอิน, ready = พร้อมใช้"""
    with _lock:
        age = time.monotonic() - _seen[0]
        if _seen[0] and not fresh and age < (300 if _seen[1] == "ready" else 20):
            return _seen[1]
        exe, st = find(), "missing"
        if exe:
            try:
                r = subprocess.run([exe, "auth", "status"], capture_output=True, text=True, timeout=20, env=_env(exe), stdin=subprocess.DEVNULL)
                st = "ready" if json.loads(r.stdout).get("loggedIn") else "login"
            except (OSError, ValueError, AttributeError, subprocess.TimeoutExpired):
                st = "login"
        _seen[:] = [time.monotonic(), st]
        return st


def ask(content, system, model, stop=None, timeout=420):
    """ส่งข้อความกับภาพ คืนข้อความตอบ ปิดเครื่องมือทั้งหมด Claude จึงแตะไฟล์ในเครื่องไม่ได้"""
    exe = find()
    if not exe:
        raise CLIError("ไม่พบ Claude Code ในเครื่อง ติดตั้งก่อน หรือเปลี่ยนไปใช้ Gemini ในหน้าตั้งค่า")
    cmd = [exe, "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--model", model, "--effort", "medium", "--tools", "",
           "--safe-mode", "--strict-mcp-config", "--no-session-persistence", "--system-prompt", system]
    msg = json.dumps({"type": "user", "message": {"role": "user", "content": content}}) + "\n"
    with tempfile.TemporaryDirectory() as d:
        try:
            p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, encoding="utf-8", cwd=d, env=_env(exe))
        except OSError as e:
            raise CLIError("เปิด Claude Code ไม่ได้ ลองติดตั้งใหม่") from e
        end, first = time.monotonic() + timeout, msg
        try:
            while True:
                try:
                    out, err = p.communicate(first, timeout=1)
                    break
                except subprocess.TimeoutExpired:
                    first = None
                    if stop and stop():
                        raise CLIError("หยุดแล้ว")
                    if time.monotonic() > end:
                        raise CLIError("Claude ใช้เวลานานเกินไป ลองใหม่อีกครั้ง")
        finally:
            if p.poll() is None:
                p.kill()
                p.communicate()
    res = {}
    for line in out.splitlines():
        try:
            x = json.loads(line)
        except ValueError:
            continue
        if isinstance(x, dict) and x.get("type") == "result":
            res = x
    if res.get("stop_reason") == "refusal":
        raise CLIError("Claude ไม่ตอบคำขอนี้ ลองปรับบรีฟหรือข้อมูลสินค้า")
    if not res or res.get("is_error") or res.get("subtype") != "success":
        why = str(res.get("result") or err or "").strip()
        low = why.lower()
        if any(w in low for w in ("/login", "not logged in", "authentication", "oauth", "invalid api key")):
            _seen[0] = 0.0
            raise CLIError("Claude Code ยังไม่ได้ล็อกอิน เปิด Terminal พิมพ์ claude แล้วล็อกอินก่อน")
        if "limit" in low:
            raise CLIError("ใช้ Claude ครบโควตาแล้ว รอรอบใหม่ หรือเปลี่ยนไปใช้ Gemini ในหน้าตั้งค่า")
        raise CLIError("Claude ตอบกลับไม่สำเร็จ " + why[:200])
    return str(res.get("result") or "")
