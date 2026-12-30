"""เสียงพากย์: Gemini / ElevenLabs / Edge (ฟรี)"""
import asyncio, base64, hashlib, re
import httpx
from concurrent.futures import ThreadPoolExecutor
from .ai import AIError, request
from . import db, makok
from .db import CACHE, setting

EDGE = {"th-TH-PremwadeeNeural": "เปรมวดี (หญิง)", "th-TH-NiwatNeural": "นิวัฒน์ (ชาย)"}
GEMINI = {"Kore": "Kore หนักแน่น", "Leda": "Leda สดใสวัยรุ่น", "Aoede": "Aoede สบายๆ", "Sulafat": "Sulafat อบอุ่น",
          "Puck": "Puck ร่าเริง", "Charon": "Charon ให้ข้อมูล", "Achird": "Achird เป็นกันเอง", "Fenrir": "Fenrir ตื่นเต้น"}


def engines():
    return [
        {"id": "edge", "name": "ฟรี", "ready": True, "voices": [{"id": k, "name": v} for k, v in EDGE.items()]},
        {"id": "gemini", "name": "Gemini", "ready": bool(setting("gemini_key")), "voices": [{"id": v["voice"], "name": v["name"] + " (เสียงของฉัน)"} for v in db.all("voice")] + [{"id": k, "name": v} for k, v in GEMINI.items()]},
        {"id": "eleven", "name": "ElevenLabs", "ready": bool(setting("eleven_key") and setting("eleven_voice")),
         "voices": [{"id": setting("eleven_voice"), "name": "เสียงจากหน้าตั้งค่า"}]},
    ] + ([makok.engine()] if makok.enabled() else [])


def _edge(text, voice):
    import edge_tts
    async def go():
        buf = b""
        async for c in edge_tts.Communicate(text, voice if voice in EDGE else next(iter(EDGE))).stream():
            if c["type"] == "audio":
                buf += c["data"]
        return buf
    try:
        return asyncio.run(asyncio.wait_for(go(), 60))
    except Exception as e:
        raise AIError("เสียงฟรีใช้ไม่ได้ในตอนนี้ ลองใหม่หรือเปลี่ยนเป็น Gemini / ElevenLabs") from e


def _gemini(text, voice):
    body = {"model": setting("gemini_tts_model"),
            "input": [{"type": "user_input", "content": [{"type": "text", "text": text, "annotations": [
                {"type": "speech_metadata", "style": "natural, upbeat Thai product reviewer, clear and friendly"}]}]}],
            "response_format": {"type": "audio"},
            "generation_config": {"speech_config": [{"voice": voice if voice in GEMINI or any(v["voice"] == voice for v in db.all("voice")) else "Leda"}]}}
    d = request("https://generativelanguage.googleapis.com/v1beta/interactions", {"x-goog-api-key": setting("gemini_key")}, body).json()
    found = [c["data"] for s in d.get("steps", []) if s.get("type") == "model_output"
             for c in s.get("content", []) if c.get("type") == "audio" and c.get("data")]
    if not found:
        raise AIError("Gemini ไม่ได้ส่งเสียงกลับมา")
    return base64.b64decode(found[-1])


def _eleven(text, voice):
    v = re.sub(r"[^A-Za-z0-9]", "", voice or setting("eleven_voice"))
    return request(f"https://api.elevenlabs.io/v1/text-to-speech/{v}?output_format=mp3_44100_128",
                   {"xi-api-key": setting("eleven_key")}, {"text": text, "model_id": setting("eleven_model")}).content


def eleven_ping():
    if not (setting("eleven_key") and setting("eleven_voice")):
        raise AIError("ใส่ทั้ง API key และ Voice ID ก่อน")
    v = re.sub(r"[^A-Za-z0-9]", "", setting("eleven_voice"))
    try:
        r = httpx.get(f"https://api.elevenlabs.io/v1/voices/{v}", headers={"xi-api-key": setting("eleven_key")}, timeout=30)
    except httpx.HTTPError as e:
        raise AIError("ต่ออินเทอร์เน็ตไปยัง ElevenLabs ไม่ได้") from e
    if r.status_code != 200:
        raise AIError("ElevenLabs ไม่รับ key นี้" if r.status_code in (401, 403) else "ไม่พบ Voice ID นี้ใน ElevenLabs")


CONSENT = "ฉันเป็นเจ้าของเสียงนี้ และฉันยินยอมให้ Google ใช้เสียงนี้เพื่อสร้างแบบจำลองเสียงสังเคราะห์"


def clone(name, sample, consent):
    """สร้างเสียงจำลองของผู้ใช้เอง sample/consent เป็น WAV 24kHz โมโน คืนรหัสเสียง"""
    if not setting("gemini_key"):
        raise AIError("ใส่ Gemini API key ในหน้าตั้งค่าก่อน")
    wav = lambda b: {"mime_type": "audio/wav", "data": base64.b64encode(b).decode()}
    d = request("https://generativelanguage.googleapis.com/v1beta/voices", {"x-goog-api-key": setting("gemini_key")},
                {"store": True, "voice": {"model": setting("gemini_tts_model"), "type": "replicated", "display_name": name,
                                          "replicated": {"source_audio": wav(sample), "consent_audio": wav(consent)}}}).json()
    id = d.get("id") or (d.get("voice") or {}).get("id")
    if not id:
        raise AIError("Google ไม่ได้ส่งรหัสเสียงกลับมา")
    return id


def fresh(text, engine, voice):
    """ไบต์เสียงที่สร้างใหม่ทุกครั้ง ไม่ผ่านแคช"""
    return {"edge": _edge, "gemini": _gemini, "eleven": _eleven}[engine](text, voice)


def speak(text, engine, voice):
    """คืน path ของไฟล์เสียง (แคชไว้ ทำซ้ำไม่เสียเครดิต)"""
    model = {"gemini": setting("gemini_tts_model"), "eleven": setting("eleven_model")}.get(engine, "")
    f = CACHE / ("tts_" + hashlib.sha256(f"{engine}|{model}|{voice}|{text}".encode()).hexdigest()[:32] + ".bin")
    if not f.exists():
        data = fresh(text, engine, voice)
        if len(data) < 200:
            raise AIError("ได้ไฟล์เสียงว่าง กดลองใหม่อีกครั้ง")
        tmp = f.with_suffix(".tmp")
        tmp.write_bytes(data)
        tmp.replace(f)
    return f


def speak_all(texts, engine, voice):
    with ThreadPoolExecutor(3) as ex:
        return list(ex.map(lambda t: speak(t, engine, voice), texts))
