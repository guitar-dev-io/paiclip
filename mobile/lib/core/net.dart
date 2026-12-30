import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'ff.dart';
import 'models.dart';

typedef Transport = Future<(int, Uint8List, Map<String, String>)> Function(String method, Uri url, Map<String, String> headers, List<int>? body);

Future<(int, Uint8List, Map<String, String>)> httpSend(String method, Uri url, Map<String, String> headers, List<int>? body) async {
  final c = HttpClient()..connectionTimeout = const Duration(seconds: 20);
  try {
    final r = await c.openUrl(method, url);
    r.followRedirects = false;
    headers.forEach(r.headers.set);
    if (body != null) {
      r.contentLength = body.length;
      r.add(body);
    }
    final p = await r.close().timeout(const Duration(minutes: 3)), b = BytesBuilder(copy: false);
    await for (final x in p.timeout(const Duration(seconds: 60))) {
      b.add(x);
      if (b.length > 80 << 20) throw AppError('ข้อมูลที่ได้ใหญ่เกินไป');
    }
    return (p.statusCode, b.toBytes(), {if (p.headers.value('location') != null) 'location': p.headers.value('location')!});
  } finally {
    c.close(force: true);
  }
}

class Net {
  final Transport send;
  final Duration wait;
  Net([this.send = httpSend, this.wait = const Duration(seconds: 4)]);

  Future<Uint8List> post(String url, Map<String, String> headers, Object body, {int tries = 3}) async {
    final b = utf8.encode(jsonEncode(body));
    for (var i = 1;; i++) {
      late int code;
      late Uint8List d;
      try {
        (code, d, _) = await send('POST', Uri.parse(url), {'content-type': 'application/json', ...headers}, b);
      } on AppError {
        rethrow;
      } catch (_) {
        if (i >= tries) throw AppError('ต่ออินเทอร์เน็ตไม่ได้ ตรวจสัญญาณแล้วลองใหม่');
        await Future.delayed(wait * i);
        continue;
      }
      if (code < 300) return d;
      if (const [429, 500, 502, 503, 504].contains(code) && i < tries) {
        await Future.delayed(wait * i);
        continue;
      }
      if (code == 401 || code == 403) throw AppError('API key ใช้ไม่ได้ ตรวจในหน้าตั้งค่า');
      if (code == 429) throw AppError('โควตา AI เต็ม รอสักครู่แล้วกดลองใหม่');
      var m = '';
      try {
        m = '${jsonDecode(utf8.decode(d))['error']['message']}';
      } catch (_) {}
      throw AppError('บริการตอบกลับ $code ${m.length > 200 ? m.substring(0, 200) : m}'.trim());
    }
  }

  /// คำตอบแบบ event stream ใช้กับงานที่คิดนาน การเชื่อมต่อจะได้ไม่ขาดระหว่างรอ
  Future<List<Map>> postEvents(String url, Map<String, String> h, Object body) async => [
        for (final l in const LineSplitter().convert(utf8.decode(await post(url, h, body))))
          if (l.startsWith('data:')) jsonDecode(l.substring(5)) as Map
      ];

  Future<J> postJson(String url, Map<String, String> h, Object body) async => J.from(jsonDecode(utf8.decode(await post(url, h, body))) as Map);

  // ---------- สินค้า ----------
  static const _page = ['shopee.co.th', 'shp.ee', 'shope.ee', 'lazada.co.th', 'lzd.co'];
  static const _img = [..._page, 'susercontent.com', 'slatic.net', 'alicdn.com', 'shopee.sg', 'shopee.com', 'lazcdn.com'];
  static bool allowed(Uri u, List<String> hosts) => (u.scheme == 'https' || u.scheme == 'http') && hosts.any((h) => u.host == h || u.host.endsWith('.$h'));

  Future<(Uri, Uint8List)> fetch(String url, {bool image = false}) async {
    var u = Uri.parse(url);
    for (var i = 0; i < 7; i++) {
      if (!allowed(u, image ? _img : _page)) throw AppError('เปิดลิงก์นี้ไม่ได้ ตรวจว่าเป็นลิงก์ Shopee หรือ Lazada');
      final (code, d, h) = await send('GET', u, {'user-agent': 'Mozilla/5.0 (compatible; PaiClip/1.0; link preview)', 'accept-language': 'th,en;q=0.8'}, null);
      if (code >= 300 && code < 400 && h['location'] != null) {
        u = u.resolve(h['location']!);
        continue;
      }
      return (u, code == 200 ? d : Uint8List(0));
    }
    throw AppError('ลิงก์เปลี่ยนเส้นทางหลายครั้งเกินไป');
  }

  static String? findUrl(String t) => RegExp(r'''https?://[^\s"'<>]+''').firstMatch(t)?[0]?.replaceAll(RegExp(r'[).,]+$'), '');

  static String? itemId(Uri u) {
    for (final r in [RegExp(r'-i\.(\d+)\.(\d+)'), RegExp(r'/product/(\d+)/(\d+)'), RegExp(r'^/[^/]+/(\d+)/(\d+)')]) {
      final m = r.firstMatch(u.path);
      if (m != null) return m[2];
    }
    return null;
  }

  static num? number(Object? v) => v is num ? v : num.tryParse('${v ?? ''}'.replaceAll(RegExp(r'[^\d.]'), ''));

  static String _unesc(String s) => s
      .replaceAllMapped(RegExp(r'&#(x?)([0-9a-fA-F]+);'), (m) => String.fromCharCode(int.parse(m[2]!, radix: m[1] == '' ? 10 : 16)))
      .replaceAll('&quot;', '"')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&');

  static J parsePage(String t) {
    final o = <String, dynamic>{};
    for (final m in RegExp(r'<script[^>]+application/ld\+json[^>]*>(.*?)</script>', dotAll: true, caseSensitive: false).allMatches(t)) {
      try {
        final d = jsonDecode(m[1]!);
        for (final x in d is List ? d : [d]) {
          if (x is! Map || x['@type'] != 'Product') continue;
          var of = x['offers'];
          if (of is List) of = of.isEmpty ? null : of.first;
          final im = x['image'];
          o.addAll({
            'name': x['name'], 'description': x['description'], 'image_url': im is List && im.isNotEmpty ? im.first : im,
            'price_min': number(of is Map ? of['lowPrice'] ?? of['price'] : null), 'price_max': number(of is Map ? of['highPrice'] ?? of['price'] : null),
            'rating': number((x['aggregateRating'] as Map?)?['ratingValue']),
          });
        }
      } catch (_) {}
    }
    for (final (k, tag) in const [('name', 'og:title'), ('description', 'og:description'), ('image_url', 'og:image')]) {
      if ('${o[k] ?? ''}'.isEmpty) {
        for (final m in RegExp(r'<meta[^>]+>', caseSensitive: false).allMatches(t)) {
          if (!RegExp('(property|name)=["\']$tag["\']').hasMatch(m[0]!)) continue;
          o[k] = RegExp(r'content="([^"]*)"').firstMatch(m[0]!)?[1];
        }
      }
      if (o[k] is String) o[k] = _unesc(o[k]);
    }
    final n = o['name'];
    if (n is String) {
      final c = n.split(RegExp(r'\s*\|\s*(?:Shopee|Lazada)')).first.trim();
      o['name'] = c.length < 6 || RegExp(r'^(shopee|lazada|ช้อป|verify|captcha|security)', caseSensitive: false).hasMatch(c) ? null : c;
    }
    o.removeWhere((_, v) => v == null || v == '');
    return o;
  }

  static String shopeeSign(String app, String secret, int ts, String payload) => sha256.convert(utf8.encode('$app$ts$payload$secret')).toString();

  Future<J?> shopee(String item, String app, String secret) async {
    final payload = jsonEncode({'query': '{productOfferV2(itemId:$item,limit:1){nodes{itemId productName priceMin priceMax commissionRate commission sales ratingStar imageUrl offerLink productLink shopName}}}'});
    final ts = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final (code, b, _) = await send('POST', Uri.parse('https://open-api.affiliate.shopee.co.th/graphql'),
        {'content-type': 'application/json', 'authorization': 'SHA256 Credential=$app, Timestamp=$ts, Signature=${shopeeSign(app, secret, ts, payload)}'}, utf8.encode(payload));
    if (code >= 300) throw AppError('Shopee Affiliate API ตอบกลับ $code');
    final d = jsonDecode(utf8.decode(b)) as Map;
    final er = d['errors'];
    if (er is List && er.isNotEmpty) throw AppError('Shopee Affiliate API ตอบว่า: ${er.first['message']}');
    final n = ((d['data'] as Map?)?['productOfferV2'] as Map?)?['nodes'];
    if (n is! List || n.isEmpty) return null;
    final x = n.first as Map, rate = number(x['commissionRate']);
    return {
      'name': x['productName'], 'price_min': number(x['priceMin']), 'price_max': number(x['priceMax']), 'commission_rate': rate == null ? null : (rate * 10000).round() / 100,
      'commission': number(x['commission']), 'sold': number(x['sales']), 'rating': number(x['ratingStar']), 'image_url': x['imageUrl'], 'link': x['offerLink'] ?? x['productLink'], 'shop': x['shopName'],
    }..removeWhere((_, v) => v == null);
  }

  /// คืนข้อมูลสินค้า และหมายเหตุที่ควรบอกผู้ใช้
  Future<(J, List<String>)> product(String text, {String app = '', String secret = ''}) async {
    final url = findUrl(text);
    if (url == null) throw AppError('ไม่พบลิงก์ในข้อความที่วาง');
    if (!allowed(Uri.parse(url), _page)) throw AppError('รองรับลิงก์ Shopee และ Lazada ประเทศไทย สินค้าจากที่อื่นกรอกเองได้');
    final p = <String, dynamic>{'name': '', 'link': url, 'highlights': <String>[]}, notes = <String>[];
    var u = Uri.parse(url);
    try {
      final (f, d) = await fetch(url);
      u = f;
      p.addAll(parsePage(utf8.decode(d, allowMalformed: true)));
    } on AppError {
      rethrow;
    } catch (_) {
      notes.add('เปิดหน้าสินค้าไม่ได้ ตรวจอินเทอร์เน็ต');
    }
    final laz = u.host.contains('laz') || u.host.contains('lzd');
    p['platform'] = laz ? 'Lazada' : 'Shopee';
    if (!laz) {
      final item = itemId(u);
      if (item != null && app.isNotEmpty && secret.isNotEmpty) {
        try {
          final d = await shopee(item, app, secret);
          d == null ? notes.add('สินค้านี้ไม่อยู่ในโปรแกรม Affiliate') : p.addAll(d);
        } on AppError catch (e) {
          notes.add(e.message);
        } catch (_) {
          notes.add('ต่อ Shopee Affiliate API ไม่ได้');
        }
      } else if (p['name'] == '') {
        notes.add('Shopee ไม่เปิดข้อมูลในหน้าเว็บ ใส่ Shopee Affiliate API ในหน้าตั้งค่า หรือให้ AI อ่านจากภาพหน้าจอ');
      }
    }
    if (p['name'] == '' && notes.isEmpty) notes.add('ยังไม่ได้ชื่อสินค้า กรอกเองหรือให้ AI อ่านจากภาพหน้าจอ');
    return (p, notes);
  }
}
