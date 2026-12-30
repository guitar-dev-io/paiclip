"""ffmpeg: ตรวจไฟล์ วิเคราะห์ช็อต เตรียมภาพและเสียง"""
import io, os, re, subprocess, wave
from pathlib import Path
import numpy as np

FF = os.environ.get("FFMPEG") or __import__("imageio_ffmpeg").get_ffmpeg_exe()
SR = 44100
IMAGE_EXT = {".jpg", ".jpeg", ".png", ".webp"}
VIDEO_EXT = {".mp4", ".mov", ".m4v", ".webm", ".mkv", ".3gp"}


class MediaError(Exception):
    pass


class Canceled(Exception):
    pass


def run(args, stop=None, progress=None, total=1.0, stdin=None):
    p = subprocess.Popen([FF, "-hide_banner", "-nostdin", "-y", "-progress", "pipe:1", "-nostats", *map(str, args)],
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, errors="replace")
    import threading
    err = []
    th = threading.Thread(target=lambda: err.extend(p.stderr), daemon=True)
    th.start()
    try:
        for line in p.stdout:
            if stop and stop():
                raise Canceled()
            if progress and (m := re.match(r"out_time_us=(\d+)", line)):
                progress(min(1.0, int(m[1]) / 1e6 / max(total, 0.1)))
    except BaseException:
        p.kill()
        raise
    finally:
        p.wait()
        th.join(5)
        p.stdout.close()
        p.stderr.close()
    if p.returncode:
        raise MediaError("ประมวลผลวิดีโอไม่สำเร็จ: " + "".join(err)[-400:])


def probe(path):
    e = subprocess.run([FF, "-hide_banner", "-nostdin", "-i", str(path)], capture_output=True, text=True, errors="replace").stderr
    v = re.search(r"Stream #.*?Video: (.+)", e)
    d = re.search(r"Duration: (\d+):(\d+):([\d.]+)", e)
    a = bool(re.search(r"Stream #.*?Audio:", e))
    if not v and not a:
        raise MediaError("เปิดไฟล์นี้ไม่ได้ ลองไฟล์ MP4, MOV, JPG หรือ PNG")
    dur = int(d[1]) * 3600 + int(d[2]) * 60 + float(d[3]) if d else 0.0
    w = h = 0
    if v and (m := re.search(r"(?<![x\d])(\d{2,5})x(\d{2,5})", re.sub(r"\b0x[0-9A-Fa-f]+", "", v[1]))):
        w, h = int(m[1]), int(m[2])
        if (r := re.search(r"rotation of (-?[\d.]+)", e)) and round(abs(float(r[1]))) in (90, 270):
            w, h = h, w
    hdr = "arib-std-b67" if v and "arib-std-b67" in v[1] else "smpte2084" if v and "smpte2084" in v[1] else ""
    return {"duration": dur, "w": w, "h": h, "audio": a, "video": bool(v), "hdr": hdr}


def tonemap(info):
    return ("zscale=t=linear:npl=203,format=gbrpf32le,zscale=p=bt709,tonemap=hable:desat=0,"
            "zscale=t=bt709:m=bt709:r=tv,format=yuv420p,") if info.get("hdr") else ""


def frame(path, t, w=384, info=None):
    vf = tonemap(info or {}) + f"scale={w}:-2"
    r = subprocess.run([FF, "-v", "error", "-nostdin", *(["-ss", f"{t:.2f}"] if t > 0 else []), "-i", str(path), "-frames:v", "1", "-vf", vf,
                        "-f", "image2pipe", "-c:v", "mjpeg", "-q:v", "4", "-"], capture_output=True)
    return r.stdout


def analyze(path, info, fps=2):
    """คะแนนความน่าใช้ของภาพทุกครึ่งวินาที: คมชัด สว่างพอดี ไม่สั่น"""
    W, H = 96, 160
    r = subprocess.run([FF, "-v", "error", "-nostdin", "-i", str(path), "-vf", f"{tonemap(info)}fps={fps},scale={W}:{H},format=gray", "-f", "rawvideo", "-"],
                       capture_output=True)
    n = len(r.stdout) // (W * H)
    if not n:
        return [0.5]
    g = np.frombuffer(r.stdout[: n * W * H], np.uint8).reshape(n, H, W).astype(np.float32)
    lap = np.abs(4 * g[:, 1:-1, 1:-1] - g[:, :-2, 1:-1] - g[:, 2:, 1:-1] - g[:, 1:-1, :-2] - g[:, 1:-1, 2:]).mean((1, 2))
    sharp = lap / (np.percentile(lap, 90) + 1e-3)
    br = g.mean((1, 2))
    light = 1 - np.clip(np.abs(br - 125) / 125, 0, 1) ** 2
    d = np.abs(np.diff(g, axis=0, prepend=g[:1])).mean((1, 2))
    shake = np.clip((d - 18) / 30, 0, 1)
    return [round(float(x), 3) for x in np.clip(sharp, 0, 1.2) * 0.6 + light * 0.4 - shake * 0.5]


def load_audio(path, start=None, dur=None, tempo=1.0):
    a = [FF, "-v", "error", "-nostdin"]
    if start is not None:
        a += ["-ss", f"{start:.3f}"]
    a += ["-i", str(path), "-vn"]
    if dur is not None:
        a += ["-t", f"{dur:.3f}"]
    if abs(tempo - 1) > 0.01:
        a += ["-af", f"atempo={min(2, max(0.5, tempo)):.3f}"]
    r = subprocess.run(a + ["-ac", "2", "-ar", str(SR), "-f", "f32le", "-"], capture_output=True)
    if r.returncode and not r.stdout:
        raise MediaError("อ่านไฟล์เสียงไม่ได้")
    return np.frombuffer(r.stdout[: len(r.stdout) // 8 * 8], np.float32).reshape(-1, 2).copy()


def _voiced(x, hop, rel=0.04):
    n = len(x) // hop
    if not n:
        return np.zeros(0, bool)
    rms = np.sqrt((x[: n * hop].mean(1).reshape(n, hop) ** 2).mean(1))
    peak = np.percentile(rms, 95)
    return rms > max(peak * rel, 0.003)


def trim(x, pad=0.04):
    """ตัดเงียบหัวท้ายของเสียงพากย์"""
    hop = SR // 100
    v = np.flatnonzero(_voiced(x, hop))
    if not len(v):
        return x
    p = int(pad * SR)
    return x[max(0, v[0] * hop - p): (v[-1] + 1) * hop + p]


def speech_segments(x, min_gap=0.35, min_len=0.35, max_len=7.0, pad=0.08):
    """ช่วงที่มีเสียงพูด [(start, end)] เป็นวินาที"""
    hop = SR // 50
    v = _voiced(x, hop, 0.12)
    segs, s, gap = [], None, 0
    for i, on in enumerate(v):
        if on:
            s, gap = i if s is None else s, 0
        elif s is not None:
            gap += 1
            if gap * 0.02 >= min_gap:
                segs.append((s, i - gap + 1))
                s, gap = None, 0
    if s is not None:
        segs.append((s, len(v)))
    total, out = len(x) / SR, []
    for a, b in segs:
        a, b = max(0, a * 0.02 - pad), min(total, b * 0.02 + pad)
        if b - a < min_len:
            continue
        k = max(1, int(np.ceil((b - a) / max_len)))
        out += [(a + (b - a) * j / k, a + (b - a) * (j + 1) / k) for j in range(k)]
    return out


def wav_bytes(x, sr=SR):
    b = io.BytesIO()
    with wave.open(b, "wb") as w:
        w.setnchannels(x.shape[1])
        w.setsampwidth(2)
        w.setframerate(sr)
        w.writeframes((np.clip(x, -1, 1) * 32767).astype("<i2").tobytes())
    return b.getvalue()


def small_wav(x):
    """โมโน ~14.7kHz สำหรับส่งถอดเสียง"""
    m = x.mean(1)
    m = m[: len(m) // 3 * 3].reshape(-1, 3).mean(1)
    return wav_bytes(m[:, None], SR // 3)
