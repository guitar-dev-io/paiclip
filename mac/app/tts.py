"""เสียงพากย์: Gemini / ElevenLabs / Edge (ฟรี)"""
import asyncio, base64, hashlib, re
from concurrent.futures import ThreadPoolExecutor
from .ai import AIError, request
from .db import CACHE, setting

EDGE = {"th-TH-PremwadeeNeural": "เปรมวดี (หญิง)", "th-TH-NiwatNeural": "นิวัฒน์ (ชาย)"}
GEMINI = {"Kore": "Kore หนักแน่น", "Leda": "Leda สดใสวัยรุ่น", "Aoede": "Aoede สบายๆ", "Sulafat": "Sulafat อบอุ่น",
          "Puck": "Puck ร่าเริง", "Charon": "Charon ให้ข้อมูล", "Achird": "Achird เป็นกันเอง", "Fenrir": "Fenrir ตื่นเต้น"}


def engines():
    return [
        {"id": "edge", "name": "ฟรี", "ready": True, "voices": [{"id": k, "name": v} for k, v in EDGE.items()]},
        {"id": "gemini", "name": "Gemini", "ready": bool(setting("gemini_key")), "voices": [{"id": k, "name": v} for k, v in GEMINI.items()]},
        {"id": "eleven", "name": "ElevenLabs", "ready": bool(setting("eleven_key") and setting("eleven_voice")),
         "voices": [{"id": setting("eleven_voice"), "name": "เสียงจากหน้าตั้งค่า"}]},
    ]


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
            "generation_config": {"speech_config": [{"voice": voice if voice in GEMINI else "Leda"}]}}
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


def speak(text, engine, voice):
    """คืน path ของไฟล์เสียง (แคชไว้ ทำซ้ำไม่เสียเครดิต)"""
    model = {"gemini": setting("gemini_tts_model"), "eleven": setting("eleven_model")}.get(engine, "")
    f = CACHE / ("tts_" + hashlib.sha256(f"{engine}|{model}|{voice}|{text}".encode()).hexdigest()[:32] + ".bin")
    if not f.exists():
        data = {"edge": _edge, "gemini": _gemini, "eleven": _eleven}[engine](text, voice)
        if len(data) < 200:
            raise AIError("ได้ไฟล์เสียงว่าง กดลองใหม่อีกครั้ง")
        tmp = f.with_suffix(".tmp")
        tmp.write_bytes(data)
        tmp.replace(f)
    return f


def speak_all(texts, engine, voice):
    with ThreadPoolExecutor(3) as ex:
        return list(ex.map(lambda t: speak(t, engine, voice), texts))
