"""ดึงข้อมูลสินค้าจากลิงก์ Shopee / Lazada"""
import hashlib, html, ipaddress, json, re, socket, time
from urllib.parse import urljoin, urlparse
import httpx
from .db import setting

PAGE_HOSTS = ("shopee.co.th", "shp.ee", "shope.ee", "lazada.co.th", "lzd.co")
IMG_HOSTS = PAGE_HOSTS + ("susercontent.com", "slatic.net", "alicdn.com", "shopee.sg", "shopee.com", "lazcdn.com")
UA = {"User-Agent": "Mozilla/5.0 (compatible; PaiClip/1.0; link preview)", "Accept-Language": "th,en;q=0.8"}


class ProductError(Exception):
    pass


def _allowed(url, hosts):
    u = urlparse(url)
    h = (u.hostname or "").lower()
    if u.scheme not in ("http", "https") or u.port not in (None, 80, 443) or not any(h == d or h.endswith("." + d) for d in hosts):
        return False
    try:
        return all(ipaddress.ip_address(a[4][0]).is_global for a in socket.getaddrinfo(h, None))
    except OSError:
        return False


def _get(url, hosts, limit, hops=6):
    with httpx.Client(timeout=15, headers=UA, follow_redirects=False) as c:
        for _ in range(hops):
            if not _allowed(url, hosts):
                raise ProductError("เปิดลิงก์นี้ไม่ได้ ตรวจว่าเป็นลิงก์ Shopee หรือ Lazada")
            with c.stream("GET", url) as r:
                if r.is_redirect:
                    url = urljoin(url, r.headers["location"])
                    continue
                buf = b""
                for b in r.iter_bytes():
                    buf += b
                    if len(buf) > limit:
                        break
                return url, r.status_code, buf
    raise ProductError("ลิงก์เปลี่ยนเส้นทางหลายครั้งเกินไป")


def find_url(text):
    m = re.search(r"https?://[^\s\"'<>]+", text or "")
    return m[0].rstrip(").,") if m else None


def ids(url):
    p = urlparse(url).path
    for rx in (r"-i\.(\d+)\.(\d+)", r"/product/(\d+)/(\d+)", r"^/[^/]+/(\d+)/(\d+)"):
        if m := re.search(rx, p):
            return m[1], m[2]
    return None, None


def num(v):
    try:
        return float(re.sub(r"[^\d.]", "", str(v))) if v not in (None, "") else None
    except ValueError:
        return None


def shopee_sign(app, secret, ts, payload):
    return hashlib.sha256(f"{app}{ts}{payload}{secret}".encode()).hexdigest()


def shopee_api(item_id=None):
    app, secret = setting("shopee_app_id"), setting("shopee_secret")
    q = ("{productOfferV2(%slimit:1){nodes{itemId productName priceMin priceMax commissionRate commission "
         "sales ratingStar imageUrl offerLink productLink shopName}}}" % (f"itemId:{int(item_id)}," if item_id else ""))
    payload = json.dumps({"query": q}, separators=(",", ":"))
    ts = int(time.time())
    r = httpx.post("https://open-api.affiliate.shopee.co.th/graphql", content=payload.encode(), timeout=20, headers={
        "Content-Type": "application/json",
        "Authorization": f"SHA256 Credential={app}, Timestamp={ts}, Signature={shopee_sign(app, secret, ts, payload)}"})
    r.raise_for_status()
    d = r.json()
    if d.get("errors"):
        raise ProductError("Shopee Affiliate API ตอบว่า: " + str(d["errors"][0].get("message", ""))[:200])
    nodes = ((d.get("data") or {}).get("productOfferV2") or {}).get("nodes") or []
    if not nodes:
        return None
    n = nodes[0]
    rate = num(n.get("commissionRate"))
    return {"name": n.get("productName"), "price_min": num(n.get("priceMin")), "price_max": num(n.get("priceMax")),
            "commission_rate": round(rate * 100, 2) if rate is not None else None, "commission": num(n.get("commission")),
            "sold": num(n.get("sales")), "rating": num(n.get("ratingStar")), "image_url": n.get("imageUrl"),
            "link": n.get("offerLink") or n.get("productLink"), "shop": n.get("shopName")}


def shopee_ping():
    """ตรวจว่า App ID กับ Secret ใช้ได้ โดยขอสินค้ามา 1 ชิ้น"""
    if not (setting("shopee_app_id") and setting("shopee_secret")):
        raise ProductError("ใส่ทั้ง App ID และ Secret ก่อน")
    try:
        shopee_api()
    except httpx.HTTPError as e:
        raise ProductError("ต่อ Shopee Affiliate API ไม่ได้ ตรวจ App ID กับ Secret") from e


def parse_page(text):
    out = {}
    for m in re.finditer(r"<script[^>]+application/ld\+json[^>]*>(.*?)</script>", text, re.S | re.I):
        try:
            d = json.loads(m[1])
        except ValueError:
            continue
        for x in d if isinstance(d, list) else [d]:
            if isinstance(x, dict) and x.get("@type") == "Product":
                of = x.get("offers") or {}
                of = of[0] if isinstance(of, list) and of else of
                img = x.get("image")
                rt = x.get("aggregateRating") or {}
                out = {"name": x.get("name"), "description": x.get("description"),
                       "image_url": img[0] if isinstance(img, list) and img else img,
                       "price_min": num(of.get("lowPrice") or of.get("price")), "price_max": num(of.get("highPrice") or of.get("price")),
                       "rating": num(rt.get("ratingValue"))}
    def meta(k):
        for tag in re.findall(r"<meta[^>]+>", text, re.I):
            if re.search(r"(property|name)=[\"']%s[\"']" % re.escape(k), tag):
                if m := re.search(r"content=\"([^\"]*)\"|content='([^']*)'", tag):
                    return html.unescape(m[1] or m[2] or "")
    for k, tag in (("name", "og:title"), ("description", "og:description"), ("image_url", "og:image")):
        out[k] = html.unescape(out.get(k) or "") or meta(tag)
    if out.get("name"):
        out["name"] = re.split(r"\s*\|\s*(?:Shopee|Lazada)", out["name"])[0].strip()
        if re.match(r"^(shopee|lazada|ช้อป|verify|captcha|security)", out["name"], re.I) or len(out["name"]) < 6:
            out["name"] = None
    return {k: v for k, v in out.items() if v}


def blank():
    return dict(name="", price_min=None, price_max=None, commission_rate=None, commission=None, sold=None, rating=None,
                image_url="", image="", link="", shop="", platform="", description="", highlights=[])


def from_link(text):
    url = find_url(text)
    if not url:
        raise ProductError("ไม่พบลิงก์ในข้อความที่วาง")
    if not _allowed(url, PAGE_HOSTS):
        raise ProductError("รองรับลิงก์ Shopee และ Lazada ประเทศไทย สินค้าจากที่อื่นกรอกเองได้")
    p, notes, page = blank(), [], ""
    p["link"] = url
    try:
        final, code, buf = _get(url, PAGE_HOSTS, 3_000_000)
        page = buf.decode("utf-8", "replace") if code == 200 else ""
    except httpx.HTTPError:
        final = url
    p["platform"] = "Lazada" if "laz" in (urlparse(final).hostname or "") or "lzd" in final else "Shopee"
    p.update(parse_page(page))
    if p["platform"] == "Shopee":
        _, item = ids(final)
        if item and setting("shopee_app_id") and setting("shopee_secret"):
            try:
                if d := shopee_api(item):
                    p.update({k: v for k, v in d.items() if v is not None})
                else:
                    notes.append("สินค้านี้ไม่อยู่ในโปรแกรม Affiliate")
            except (httpx.HTTPError, ProductError) as e:
                notes.append(str(e) if isinstance(e, ProductError) else "ต่อ Shopee Affiliate API ไม่ได้")
        elif not p["name"]:
            notes.append("Shopee ไม่เปิดข้อมูลในหน้าเว็บ ใส่ Shopee Affiliate API ในหน้าตั้งค่า หรือใช้ภาพหน้าจอสินค้าแทน")
    if not p["name"]:
        notes.append("ยังไม่ได้ชื่อสินค้า กรอกเองหรือเลือกภาพหน้าจอให้ AI อ่าน")
    p["notes"] = notes
    return p


def fetch_image(url):
    final, code, buf = _get(url, IMG_HOSTS, 12_000_000)
    if code != 200:
        raise ProductError("โหลดรูปสินค้าไม่ได้")
    return buf
