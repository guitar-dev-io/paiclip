"""โปรเซสแยกที่โหลดโมเดล MaKokTTS จริง (รันด้วย Python ของ makok/env ไม่ใช่ของแอป)

รับคำสั่งเป็น JSON บรรทัดละคำสั่งทาง stdin ตอบเป็น JSON ทาง stdout
  {"op":"load","runtime":"onnx|mlx","dir":"...","threads":0}
  {"op":"speak","text":"[happy]...","ref":"ref.wav","ref_text":"","out":"out.wav","seed":1}
  {"op":"cancel"}   หยุดงานที่กำลังทำ โดยโมเดลยังอยู่ในหน่วยความจำ
ไม่ต่ออินเทอร์เน็ต และไม่ import อะไรจากแอป
"""
import json, os, queue, resource, sys, threading, time, wave
from pathlib import Path

os.environ.update(HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1", HF_HUB_DISABLE_TELEMETRY="1", TOKENIZERS_PARALLELISM="false")
import numpy as np

SR, FPS = 24000, 12.5
GEN = dict(temperature=0.9, top_k=50, top_p=1.0, repetition_penalty=1.05)
stop = threading.Event()


class Canceled(Exception):
    pass


def read_wav(path):
    with wave.open(str(path), "rb") as w:
        if (w.getframerate(), w.getnchannels(), w.getsampwidth()) != (SR, 1, 2):
            raise ValueError("reference must be 24 kHz mono 16-bit WAV")
        return np.frombuffer(w.readframes(w.getnframes()), "<i2").astype(np.float32) / 32768


def write_wav(path, x):
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes((np.clip(x, -1, 1) * 32767).astype("<i2").tobytes())


def peak_rss_mb():
    """หน่วยความจำสูงสุดของโปรเซสนี้ตั้งแต่เริ่ม (รวมตอนโหลดโมเดล)"""
    try:  # Linux: ru_maxrss ติดค่าของโปรเซสแม่มาด้วย จึงอ่าน VmHWM
        return int(next(l for l in open("/proc/self/status") if l.startswith("VmHWM")).split()[1]) / 1024
    except (OSError, StopIteration):
        return resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 1048576  # macOS รายงานเป็นไบต์


def frame_cap(text):
    """เพดานความยาว กันโมเดลพูดไม่หยุด (ภาษาไทยปกติราว 1 เฟรมต่อตัวอักษร)"""
    return min(1500, 50 + 3 * len(text))


# ---------- ONNX ----------
def mel_filters(n_mels=128, n_fft=1024, fmax=12000.0):
    """ตัวกรอง mel แบบ Slaney (เท่ากับ librosa.filters.mel)"""
    f_sp, brk = 200 / 3, 1000.0
    step = np.log(6.4) / 27
    to_mel = lambda f: np.where(f >= brk, brk / f_sp + np.log(np.maximum(f, 1e-9) / brk) / step, f / f_sp)
    to_hz = lambda m: np.where(m >= brk / f_sp, brk * np.exp(step * (m - brk / f_sp)), f_sp * m)
    pts = to_hz(np.linspace(0, float(to_mel(np.float64(fmax))), n_mels + 2))
    freqs = np.linspace(0, SR / 2, n_fft // 2 + 1)
    d = np.diff(pts)
    ramps = pts[:, None] - freqs[None]
    w = np.maximum(0, np.minimum(-ramps[:-2] / d[:-1, None], ramps[2:] / d[1:, None]))
    return (w * (2 / (pts[2:] - pts[:-2]))[:, None]).astype(np.float32)


def log_mel(x, n_fft=1024, hop=256):
    p = (n_fft - hop) // 2
    x = np.pad(x, (p, p), mode="reflect")
    fr = np.lib.stride_tricks.sliding_window_view(x, n_fft)[::hop]
    win = 0.5 - 0.5 * np.cos(2 * np.pi * np.arange(n_fft) / n_fft)
    mag = np.sqrt(np.abs(np.fft.rfft(fr * win, axis=1)) ** 2 + 1e-9).astype(np.float32)
    return np.log(np.maximum(mag @ mel_filters().T, 1e-5))[None].astype(np.float32)


def load_tokenizer(d):
    from tokenizers import AddedToken, Tokenizer, decoders, models, normalizers, pre_tokenizers
    if (d / "tokenizer.json").exists():
        return Tokenizer.from_file(str(d / "tokenizer.json"))
    from tokenizers import Regex
    t = Tokenizer(models.BPE.from_file(str(d / "vocab.json"), str(d / "merges.txt")))
    t.normalizer = normalizers.NFC()
    t.pre_tokenizer = pre_tokenizers.Sequence([
        pre_tokenizers.Split(Regex(r"(?i:'s|'t|'re|'ve|'m|'ll|'d)|[^\r\n\p{L}\p{N}]?\p{L}+|\p{N}| ?[^\s\p{L}\p{N}]+[\r\n]*|\s*[\r\n]+|\s+(?!\S)|\s+"), "isolated"),
        pre_tokenizers.ByteLevel(add_prefix_space=False, use_regex=False)])
    t.decoder = decoders.ByteLevel()
    added = json.loads((d / "tokenizer_config.json").read_text(encoding="utf-8")).get("added_tokens_decoder", {})
    for i, a in sorted(added.items(), key=lambda x: int(x[0])):
        t.add_special_tokens([AddedToken(a["content"], special=True, normalized=False)])
        if t.token_to_id(a["content"]) != int(i):
            raise ValueError("tokenizer ids do not match the checkpoint")
    return t


class Onnx:
    """ตรงกับ scripts/infer_onnx.py ของ MaKokTTS แต่ไม่ต้องใช้ librosa / transformers"""

    def __init__(self, d, threads=0):
        import onnxruntime as ort
        ort.disable_telemetry_events()
        self.cfg = json.loads((d / "onnx_config.json").read_text(encoding="utf-8"))
        self.tok = load_tokenizer(d)
        o = ort.SessionOptions()
        o.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_ALL
        o.log_severity_level = 3
        if threads:
            o.intra_op_num_threads = threads
        self.s = {n: ort.InferenceSession(str(d / f"{n}.onnx"), o, providers=["CPUExecutionProvider"])
                  for n in ("speaker_encoder", "text_project", "codec_embed", "talker", "code_predictor", "speech_decoder")}
        self.device, self.version, self.spk = "cpu", "onnxruntime " + ort.__version__, {}

    def reset_peak(self):
        pass

    def extra(self):
        return {}

    def run(self, n, **k):
        return self.s[n].run(None, k)

    def pick(self, logits, used, rng, eos):
        x = logits.astype(np.float64)
        keep = x[eos]
        x[2048:] = -np.inf
        x[eos] = keep
        ids = list(set(used))
        if ids:
            v = x[ids]
            x[ids] = np.where(v > 0, v / GEN["repetition_penalty"], v * GEN["repetition_penalty"])
        x /= GEN["temperature"]
        top = np.argpartition(x, -GEN["top_k"])[-GEN["top_k"]:]
        p = np.exp(x[top] - x[top].max())
        return int(rng.choice(top, p=p / p.sum()))

    def speak(self, text, ref, ref_text, seed, tick):
        c, sp, rng = self.cfg, self.cfg["special_ids"], np.random.default_rng(seed)
        key = str(ref) + str(os.stat(ref).st_mtime_ns)
        if key not in self.spk:
            self.spk = {key: self.run("speaker_encoder", ref_mel=log_mel(read_wav(ref)))[0].reshape(1, 1, -1)}
        ids = lambda *v: np.array([v], dtype=np.int64)
        txt = lambda a: self.run("text_project", text_ids=a)[0]
        cod = lambda a: self.run("codec_embed", codec_ids=a)[0]
        full = np.array([self.tok.encode(f"<|im_start|>assistant\n{text}<|im_end|>\n<|im_start|>assistant\n", add_special_tokens=False).ids], dtype=np.int64)
        bos, eos, pad = np.split(txt(ids(sp["tts_bos"], sp["tts_eos"], sp["tts_pad"])), 3, axis=1)
        cpad, cbos = np.split(cod(ids(sp["codec_pad"], sp["codec_bos"])), 2, axis=1)
        think = cod(ids(sp["codec_nothink"], sp["codec_think_bos"], sp["codec_think_eos"]))
        x = np.concatenate([txt(full[:, :3]), pad + think, pad + self.spk[key], bos + cpad,
                            np.concatenate([txt(full[:, 3:-5]), eos], 1) + cpad, pad + cbos], 1).astype(np.float32)
        n = x.shape[1]
        pos = np.broadcast_to(np.arange(n, dtype=np.int64), (3, 1, n)).copy()
        L = c["num_layers"]
        kv = [np.zeros((1, c["num_kv_heads"], 0, c["head_dim"]), np.float32)] * (2 * L)
        used, frames = [], []
        for _ in range(frame_cap(text)):
            feed = {"inputs_embeds": x, "position_ids": pos}
            for i in range(L):
                feed[f"past_key_{i}"], feed[f"past_value_{i}"] = kv[2 * i], kv[2 * i + 1]
            logits, hidden, *kv = self.s["talker"].run(None, feed)
            c0 = self.pick(logits[0, -1], used, rng, sp["codec_eos"])
            if c0 == sp["codec_eos"]:
                break
            used.append(c0)
            rest, emb = self.run("code_predictor", talker_hidden=hidden[:, -1:], code_0=ids(c0))
            frames.append(np.concatenate([ids(c0), rest], 1)[0])
            x, pos, n = (pad + emb).astype(np.float32), np.full((3, 1, 1), n, np.int64), n + 1
            tick(len(frames))
        else:
            self.capped = True
        if not frames:
            raise RuntimeError("model produced no audio")
        return self.run("speech_decoder", codes=np.stack(frames, 1)[None].astype(np.int64))[0][0, 0], "xvector"


# ---------- MLX ----------
class Mlx:
    """MaKokTTS ที่แปลงด้วย convert.py รันผ่าน Qwen3-TTS ของ mlx-audio"""

    def __init__(self, d, threads=0):
        import mlx.core as mx
        from mlx_audio.tts.utils import load_model
        self.mx = mx
        self.m = load_model(d)
        if self.m.tokenizer is None or self.m.speech_tokenizer is None or self.m.speaker_encoder is None:
            raise RuntimeError("converted model is incomplete (tokenizer / speech tokenizer / speaker encoder)")
        mx.eval(self.m.parameters())
        self.device = "gpu" if mx.default_device().type == mx.DeviceType.gpu else "cpu"
        self.version = "mlx " + mx.__version__
        self.pick, self.tick, self.calls = self.m._sample_token, None, 0
        self.per = self.m.config.talker_config.num_code_groups
        self.m._sample_token = self.sample

    def sample(self, *a, **k):  # ถูกเรียกทุกโทเคน จึงใช้นับเฟรมและเช็กการยกเลิก
        self.calls += 1
        if self.calls % self.per == 0:
            self.tick(self.calls // self.per)
        return self.pick(*a, **k)

    def reset_peak(self):
        self.mx.reset_peak_memory()

    def extra(self):
        return {"mlx_peak_mb": round(self.mx.get_peak_memory() / 1048576)}

    def speak(self, text, ref, ref_text, seed, tick):
        self.tick, self.calls = tick, 0
        self.mx.random.seed(seed)
        cap = frame_cap(text)
        r = list(self.m.generate(text, ref_audio=self.mx.array(read_wav(ref)), ref_text=ref_text or None, lang_code="auto",
                                 split_pattern="", max_tokens=cap, **GEN))
        if not r:
            raise RuntimeError("model produced no audio")
        self.capped = r[-1].token_count >= cap
        icl = bool(ref_text and self.m.speech_tokenizer.has_encoder)
        return np.concatenate([np.array(x.audio, dtype=np.float32) for x in r]), "icl" if icl else "xvector"


# ---------- วงรอบคำสั่ง ----------
def main():
    out = os.fdopen(os.dup(1), "w", buffering=1, encoding="utf-8")
    os.dup2(2, 1)  # ไลบรารีที่ print ออก stdout ต้องไม่ปนกับคำตอบ
    say = lambda **k: out.write(json.dumps(k, ensure_ascii=False) + "\n")
    q = queue.Queue()

    def listen():
        for line in sys.stdin:
            r = json.loads(line)
            stop.set() if r["op"] == "cancel" else q.put(r)
        os._exit(0)  # แอปปิดไปแล้ว อย่าค้างกินหน่วยความจำ
    threading.Thread(target=listen, daemon=True).start()
    eng = None
    while True:
        r = q.get()
        try:
            if r["op"] == "load":
                t = time.perf_counter()
                eng = {"onnx": Onnx, "mlx": Mlx}[r["runtime"]](Path(r["dir"]), r.get("threads", 0))
                say(ev="loaded", load_s=round(time.perf_counter() - t, 3), device=eng.device, version=eng.version, peak_mb=round(peak_rss_mb()))
            elif r["op"] == "speak":
                stop.clear()
                eng.capped = False
                eng.reset_peak()

                def tick(n):
                    if stop.is_set():
                        raise Canceled()
                    if n % 5 == 0:
                        say(ev="progress", seconds=round(n / FPS, 1))
                t = time.perf_counter()
                x, mode = eng.speak(r["text"], r["ref"], r.get("ref_text", ""), r.get("seed", 1), tick)
                dt = time.perf_counter() - t
                if not np.isfinite(x).all():
                    raise RuntimeError("model produced invalid audio")
                write_wav(r["out"], x)
                say(ev="done", infer_s=round(dt, 3), audio_s=round(len(x) / SR, 3), mode=mode, capped=eng.capped, peak_mb=round(peak_rss_mb()), **eng.extra())
        except Canceled:
            say(ev="canceled")
        except Exception as e:
            import traceback
            traceback.print_exc()
            say(ev="error", error=f"{type(e).__name__}: {e}"[:400])


if __name__ == "__main__":
    main()
