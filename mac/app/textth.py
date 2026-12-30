"""ตัดคำไทย วัดความกว้าง ตัดบรรทัด และตรวจคำเสี่ยง"""
import re
from functools import lru_cache
from fontTools.ttLib import TTFont
from PIL import ImageFont
from pythainlp.tokenize import word_tokenize
from .db import ROOT, setting

FONTS = {  # family ใน ASS -> ไฟล์
    "Kanit SemiBold": ROOT / "fonts/Kanit-SemiBold.ttf",
    "Kanit Medium": ROOT / "fonts/Kanit-Medium.ttf",
    "Mitr SemiBold": ROOT / "fonts/Mitr-SemiBold.ttf",
}


def words(t):
    return word_tokenize(t, engine="newmm", keep_whitespace=True) if t else []


@lru_cache(64)
def _em_ratio(family):
    f = TTFont(FONTS[family])
    o = f["OS/2"]
    return f["head"].unitsPerEm / (o.usWinAscent + o.usWinDescent)


@lru_cache(128)
def pil_font(family, px):
    return ImageFont.truetype(str(FONTS[family]), px, layout_engine=ImageFont.Layout.BASIC)


def width(text, family, ass_size):
    """ความกว้างจริงเมื่อ libass วาดที่ขนาด ass_size"""
    return pil_font(family, max(1, round(ass_size * _em_ratio(family)))).getlength(text)


def wrap(text, family, size, maxw):
    lines, cur = [], ""
    for w in words(re.sub(r"\s+", " ", text.strip())):
        if cur and width((cur + w).rstrip(), family, size) > maxw:
            lines.append(cur.strip())
            cur = w.lstrip()
        else:
            cur += w
    if cur.strip():
        lines.append(cur.strip())
    return lines


def fit(text, family, size, maxw, maxlines, minsize=40):
    """ย่อฟอนต์จนพอดีจำนวนบรรทัด"""
    while True:
        ls = wrap(text, family, size, maxw)
        if (len(ls) <= maxlines and all(width(l, family, size) <= maxw for l in ls)) or size <= minsize:
            return ls[:maxlines], size
        size -= 4


def visible_len(t):
    return len(re.sub(r"[\s\u0e31\u0e34-\u0e3a\u0e47-\u0e4e]", "", t))


def chunks(text, family, size, maxw):
    """แบ่งซับเป็นท่อนสั้น อ่านทัน โดยไม่ตัดกลางคำ และไม่เหลือท่อนจิ๋วท้ายประโยค"""
    ls = wrap(text, family, size, maxw)
    if len(ls) > 1 and visible_len(ls[-1]) < 7:
        target = width(text, family, size) / len(ls) * 1.08
        alt = wrap(text, family, size, min(maxw, target))
        if len(alt) <= len(ls) + 1 and visible_len(alt[-1]) >= 5:
            return alt
    return ls


# ---------- คำเสี่ยงผิดกฎแพลตฟอร์ม/โฆษณา ----------
RISKY = {
    "อ้างผลทางการแพทย์": ["รักษา", "หายขาด", "บำบัดโรค", "ป้องกันโรค", "ต้านมะเร็ง", "แทนยา", "ลดความดัน", "ลดเบาหวาน"],
    "การันตีผล": ["การันตี", "รับประกันผล", "เห็นผล 100", "เห็นผลทันที", "ได้ผลจริง 100", "ปลอดภัย 100", "ไม่มีผลข้างเคียง"],
    "เปรียบเทียบสูงสุด": ["ดีที่สุด", "ถูกที่สุด", "อันดับ 1", "อันดับหนึ่ง", "เบอร์ 1", "ที่สุดในโลก", "เจ้าเดียว"],
    "รูปร่างและผิว": ["ขาวขึ้น", "ผิวขาว", "ลดน้ำหนัก", "ผอม", "สลายไขมัน", "ลดพุง", "กระชับสัดส่วน"],
    "สินค้าต้องห้าม": ["ของแท้ราคาก็อป", "เกรดมิลเลอร์", "งานก็อป", "พนัน", "บุหรี่ไฟฟ้า"],
}


def risky(text):
    out = []
    extra = [w.strip() for w in re.split(r"[,\n]", setting("extra_banned")) if w.strip()]
    for why, ws in {**RISKY, "คำที่คุณกันไว้": extra}.items():
        out += [{"word": w, "why": why} for w in ws if w in text]
    return out


def price_claims(text, product):
    """ราคาในบทที่ไม่ตรงกับข้อมูลสินค้า"""
    ok = {float(p) for p in (product.get("price_min"), product.get("price_max")) if p}
    out = []
    for m in re.finditer(r"(?:฿\s*([\d,]+(?:\.\d+)?))|(?:([\d,]+(?:\.\d+)?)\s*บาท)", text):
        n = float((m[1] or m[2]).replace(",", "") or 0)
        if not any(abs(n - p) < 1 for p in ok):
            out.append({"word": m[0].strip(), "why": "ราคาไม่ตรงกับข้อมูลสินค้า"})
    return out


def check(text, product):
    return risky(text) + price_claims(text, product or {})
