"""เปิดแอปด้วยเสียงจำลอง สำหรับทดสอบหน้าจอโดยไม่ใช้ API จริง"""
import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import hashlib
import numpy as np
from app import db, main, media, textth, tts
def fake(text, engine, voice):
    x = np.arange(int(textth.visible_len(text) / 9 * media.SR)) / media.SR
    y = np.sin(2 * np.pi * 180 * x) * .3
    f = db.CACHE / ("fake" + hashlib.md5(text.encode()).hexdigest()); f.write_bytes(media.wav_bytes(np.stack([y, y], 1))); return f
tts.speak = fake
main.main()
