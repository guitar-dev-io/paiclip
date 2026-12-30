// ---------- พื้นฐาน ----------
const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)];
class Raw { constructor(s) { this.s = s } toString() { return this.s } }
const e = v => v instanceof Raw ? v.s : Array.isArray(v) ? v.map(e).join('') : v == null || v === false ? '' : String(v).replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`);
const h = (s, ...v) => new Raw(s.reduce((a, x, i) => a + e(v[i - 1]) + x));
const baht = n => n == null ? '' : '฿' + Number(n).toLocaleString('th-TH', { maximumFractionDigits: 2 });
const mb = n => n > 1e9 ? (n / 1e9).toFixed(1) + ' GB' : Math.round(n / 1e6) + ' MB';
let tt; const toast = m => { $('#toast').textContent = m; $('#toast').classList.add('on'); clearTimeout(tt); tt = setTimeout(() => $('#toast').classList.remove('on'), 4200) };
async function api(method, path, body) {
  const bin = body instanceof Blob;
  let r;
  try { r = await fetch('/api' + path, { method, headers: { 'x-paiclip': '1', ...(body && !bin ? { 'content-type': 'application/json' } : {}) }, body: body ? bin ? body : JSON.stringify(body) : undefined }) }
  catch { throw Error('ต่อกับแอปบน Mac ไม่ได้ ตรวจว่าเปิดป้ายคลิปอยู่ และใช้ WiFi เดียวกัน') }
  if (!r.ok) { const d = await r.json().catch(() => ({})); throw Object.assign(Error(typeof d.detail === 'string' ? d.detail : 'ทำรายการไม่สำเร็จ ลองใหม่อีกครั้ง'), { code: r.status }) }
  return (r.headers.get('content-type') || '').includes('json') ? r.json() : r.blob();
}
const store = { get: (k, d) => { try { return JSON.parse(localStorage[k]) ?? d } catch { return d } }, set: (k, v) => { try { localStorage[k] = JSON.stringify(v) } catch { } } };
async function copy(t) {
  try { await navigator.clipboard.writeText(t) } catch { const x = document.createElement('textarea'); x.value = t; ($('#sheet').open ? $('#sheet') : document.body).append(x); x.select(); document.execCommand('copy'); x.remove() }
  toast('คัดลอกแล้ว');
}

// ---------- สถานะ ----------
let B, cfg, page = 'make', tab = 'look', media = [], prod = null, jobs = [], clips = [], ups = [], filter = { q: '', s: 'all', d: '' }, notes = [];
const act = {}, chg = {};
const save = () => store.set('cfg', cfg);
const pressed = v => new Raw(`aria-pressed="${!!v}"`);
const seg = (key, opts, wide) => h`<div class="seg ${wide ? 'wide' : ''}" role="group">${opts.map(([v, n, d]) => h`<button data-act="set" data-k="${key}" data-v="${v}" ${pressed(String(cfg[key]) === String(v))}>${n}${d && h`<small>${d}</small>`}</button>`)}</div>`;
const tog = (key, n, d) => h`<label class="tg"><span>${n}${d && h`<small>${d}</small>`}</span><input type="checkbox" role="switch" data-chg="tog" data-k="${key}" ${cfg[key] ? 'checked' : ''}></label>`;

function draw() {
  const live = jobs.filter(j => ['queued', 'running', 'review', 'record'].includes(j.status)).length, un = clips.filter(c => !c.posted).length;
  $('#nav').innerHTML = [['make', 'สร้าง'], ['jobs', 'งาน', live], ['clips', 'คลิป', un], ['lab', 'Voice Lab'], ['set', 'ตั้งค่า']].map(([k, n, c]) => h`<button data-act="go" data-v="${k}" ${page === k ? new Raw('aria-current="page"') : ''}>${n}${c ? h`<em>${c}</em>` : ''}</button>`).join('');
  $('#view').innerHTML = { make: vMake, jobs: vJobs, clips: vClips, lab: vLab, set: vSet }[page]();
}
act.go = b => { page = b.dataset.v; if (page === 'lab') L = null; draw(); scrollTo(0, 0); refresh() };
act.set = b => { const k = b.dataset.k, v = b.dataset.v; cfg[k] = typeof B.defaults[k] === 'number' ? +v : v; if (k === 'engine') cfg.voice_name = B.engines.find(x => x.id === v).voices[0].id; if (k === 'mode') cfg.count = v === 'multi' ? Math.max(3, cfg.count) : 1; save(); keepFocus(draw, `[data-act=set][data-k="${k}"][data-v="${v}"]`) };
chg.tog = i => { cfg[i.dataset.k] = i.checked; save(); keepFocus(draw, `[data-chg=tog][data-k="${i.dataset.k}"]`) };
function keepFocus(f, sel) { f(); $(sel)?.focus({ preventScroll: true }) }

// ---------- หน้าสร้าง ----------
const ROLE = { auto: 'AI เลือก', main: 'คลิปหลัก', broll: 'ภาพเสริม' };
function vMake() {
  const sel = cfg.media.map(m => ({ ...m, d: media.find(x => x.id === m.id) })).filter(x => x.d);
  return h`<div class="make"><div>
  <section><h2>วิดีโอหรือรูปสินค้า</h2>
    ${sel.length || ups.length ? h`<div class="strip">${sel.map(x => h`<div class="th"><img src="/api/file/media/${x.d.thumb}" alt="${x.d.name}"><button class="x" data-act="unpick" data-id="${x.id}" aria-label="เอา ${x.d.name} ออก">×</button><button class="role" data-act="role" data-id="${x.id}">${ROLE[x.role || 'auto']}</button></div>`)}${ups.map(u => h`<div class="th up"><span>${u.name.slice(0, 18)}<br><b data-up="${u.k}">${u.p}%</b></span></div>`)}</div>
    <p class="m">แตะป้ายใต้ภาพเพื่อเปลี่ยนบทบาท ภาพเสริมจะใช้แต่ภาพ ไม่ใช้เสียง</p>` : ''}
    <div class="drop" id="drop"><div class="row" style="justify-content:center"><label class="btn dark">เลือกไฟล์<input type="file" hidden multiple accept="video/*,image/*" data-chg="files"></label><label class="btn">ถ่ายวิดีโอ<input type="file" hidden accept="video/*" capture="environment" data-chg="files"></label>${media.length ? h`<button class="btn" data-act="library">ไฟล์ที่เคยใช้</button>` : ''}</div><p class="m" style="margin:10px 0 0">ลากไฟล์มาวางได้ รองรับ MP4, MOV, JPG, PNG</p></div>
  </section>
  <section><h2>สินค้า</h2>${prod ? vProd() : h`<div class="row"><input class="grow" id="plink" aria-label="ลิงก์สินค้า" placeholder="วางลิงก์ Shopee หรือ Lazada"><button class="btn dark" data-act="link">ดึงข้อมูล</button></div>
    <div class="row" style="margin-top:8px;column-gap:20px"><button class="lnk" data-act="manual">กรอกเอง</button>${B.ai ? h`<label class="lnk">ให้ AI อ่านจากภาพหน้าจอ<input type="file" hidden accept="image/*" data-chg="scan"></label>` : ''}${B.products.length ? h`<button class="lnk" data-act="products">สินค้าที่เคยใช้</button>` : ''}</div>`}
    ${notes.map(n => h`<p class="m err" style="margin:10px 0 0">${n}</p>`)}
  </section>
  <section><h2>บรีฟ</h2><textarea rows="3" maxlength="500" data-inp="brief" aria-label="บรีฟ" placeholder="อยากให้เล่าอะไร น้ำเสียงแบบไหน เน้นตรงไหน จบยังไง">${cfg.brief}</textarea>
    <div class="row" style="margin-top:10px">${'webkitSpeechRecognition' in window && isSecureContext ? h`<button class="btn sm" data-act="dictate">พูดบรีฟ</button>` : ''}${['เน้นสินค้า', 'กระชับ เร็ว', 'เล่าแบบเพื่อนบอกเพื่อน', 'จบด้วยชวนซื้อ'].map(t => h`<button class="btn sm" data-act="chip" data-v="${t}">${t}</button>`)}</div></section>
  <section><h2>แบบคลิป</h2>${seg('mode', [['voice', 'รีวิวพากย์เสียง', 'จังหวะกลางๆ ใช้ได้กับทุกสินค้า'], ['hq', 'ภาพสวย จังหวะช้า', 'ช็อตยาว ไฟล์คมชัดกว่า'], ['multi', 'หลายคลิป หลายมุม', 'วิดีโอชุดเดียวได้หลายคลิป'], ['fast', 'ตัดเร็ว', 'เปลี่ยนภาพทุกราว 1 วินาที']], 1)}
    <div class="g2" style="margin-top:18px"><label class="f">ความยาวต่อคลิป 5 ถึง 180 วินาที<input type="number" min="5" max="180" value="${cfg.length}" data-inp="length"></label>
    <label class="f">จำนวนคลิป<select data-inp="count" ${cfg.voice === 'original' ? 'disabled' : ''}>${[1, 2, 3, 4, 5, 6, 7, 8].map(n => h`<option ${n === cfg.count ? 'selected' : ''}>${n}</option>`)}</select></label></div></section>
  <section><div class="tabs" role="tablist">${[['look', 'ลุค'], ['voice', 'เสียงพูด'], ['music', 'เพลงและเอฟเฟกต์'], ['text', 'ข้อความ'], ['pic', 'ภาพ']].map(([k, n]) => h`<button role="tab" data-act="tab" data-v="${k}" aria-selected="${tab === k}">${n}</button>`)}</div>${TAB[tab]()}</section>
  </div><aside>${vPhone(sel)}<button class="cut" data-act="cut" ${sel.length && !ups.length ? '' : 'disabled'}><b>ตัดคลิป</b><span>${ups.length ? 'รออัปโหลดให้เสร็จ' : sel.length ? cfg.review || ['read', 'dub'].includes(cfg.voice) ? 'ให้ตรวจบทก่อน แล้วค่อยตัด' : 'ตัดรวดเดียวจนเสร็จ' : 'เลือกวิดีโอก่อน'}</span><i>${cfg.count > 1 ? cfg.count + '×' : ''}${cfg.length}<small> วิ</small></i></button>
  <div style="margin-top:10px">${tog('review', 'หยุดให้ตรวจบทก่อน')}</div>
  <h3>สูตรที่บันทึกไว้</h3>${B.recipes.map(r => h`<div class="row sp"><button class="lnk" data-act="recipe" data-id="${r.id}">${r.name}</button><button class="lnk m" data-act="delrecipe" data-id="${r.id}" aria-label="ลบสูตร ${r.name}">ลบ</button></div>`)}
  <div class="row" style="margin-top:6px"><input class="grow" id="rname" aria-label="ชื่อสูตร" placeholder="ชื่อสูตร" maxlength="40" style="min-width:0"><button class="btn" data-act="addrecipe">บันทึก</button></div></aside></div>`;
}
const short = n => { let o = ''; for (const w of (n || '').split(' ')) { if (o && (o + w).length > 26) break; o += (o ? ' ' : '') + w } return o.slice(0, 40) };
const look = () => B.looks.find(l => l.id === cfg.theme) || B.looks[0];
function vPhone(sel) {
  const l = look(), r = `border-radius:${l.r / 10.8}cqw`, im = sel[0]?.d.thumb, name = cfg.headline || short(prod?.name) || 'พาดหัวของคลิป';
  return h`<div class="phone" aria-label="ตัวอย่างลุค" role="img" style="${im ? `background-image:url(/api/file/media/${im})` : ''}">
  ${cfg.head && h`<div class="hd ${l.box ? '' : 'nobox'}" style="background:${l.box ? '#' + l.box : 'none'};color:#${l.head};${r}">${name}</div>`}
  <div class="lb">${cfg.numbers && h`<span style="background:#${l.box || l.acc};color:#${l.box ? l.head : l.acct};${r}">1</span>`}${cfg.labels && h`<span style="background:#${l.acc};color:#${l.acct};${r}">${(prod?.highlights?.[0] || 'ป้ายจุดเด่น').slice(0, 14)}</span>`}</div>
  ${cfg.price_tag && prod?.price_min && h`<div class="pr" style="background:#${l.acc};color:#${l.acct};${r}">${baht(prod.price_min)}</div>`}
  ${cfg.subs && h`<div class="sb"><span class="${cfg.backdrop ? 'bd' : ''}">${prod?.highlights?.[0] || 'ซับไตเติลขึ้นตรงนี้'}</span></div>`}</div>`;
}
const TAB = {
  look: () => h`${seg('theme', [['auto', 'เลือกให้ตามสินค้า'], ...B.looks.map(l => [l.id, l.name])])}<div style="margin-top:12px">${tog('learn', 'เรียนรู้จากผลงาน', 'ใช้สไตล์ของคลิปที่ยอดวิวหรือค่าคอมดี ต้องกรอกยอดในหน้าคลิปก่อน')}${tog('endcard', 'ฉากปิดท้าย 2 วินาที', 'รูปสินค้า ราคา และข้อความชวนซื้อ')}${cfg.endcard && h`<label class="f">ข้อความชวนซื้อตอนจบ<input maxlength="24" data-inp="closing" value="${cfg.closing}" placeholder="เว้นว่างให้ AI คิด เช่น อย่าช้า รีบเลย"></label>`}</div>`,
  voice: () => h`${seg('voice', [['ai', 'AI พากย์', 'AI เขียนบทแล้วอ่านให้'], ['mix', 'AI พากย์ + เสียงเดิม', 'เสียงในวิดีโอเบาลง'], ['original', 'เสียงพูดในวิดีโอ', 'ตัดช่วงเงียบและช่วงพูดผิด'], ['read', 'ฉันอ่านตามบท', 'อัดทีละประโยค'], ['dub', 'ฉันพากย์ทับ', 'ดูภาพแล้วพูดรวดเดียว'], ['none', 'ไม่มีเสียงพูด', 'เพลงกับข้อความ']], 1)}
    ${['ai', 'mix'].includes(cfg.voice) ? h`<h3>เสียง</h3>${seg('engine', B.engines.map(x => [x.id, x.name, x.ready ? '' : x.hint || 'ใส่ key ในหน้าตั้งค่า']))}<div class="row" style="margin-top:12px"><select class="grow" style="width:auto" data-inp="voice_name" aria-label="เลือกเสียง">${(B.engines.find(x => x.id === cfg.engine)?.voices || []).map(v => h`<option value="${v.id}" ${v.id === cfg.voice_name ? 'selected' : ''}>${v.name}</option>`)}</select><button class="btn" data-act="sample">ฟังตัวอย่าง</button></div>
    <label class="f" style="margin-top:14px">ความเร็วเสียง <span data-out="speed">${cfg.speed}</span>×<input type="range" min="0.8" max="1.5" step="0.05" value="${cfg.speed}" data-inp="speed"></label>` : ''}
    ${cfg.voice === 'original' ? tog('cut_flubs', 'ตัดช่วงที่พูดผิด', 'ต้องมี Gemini API key') : ''}`,
  music: () => h`${seg('music', [['auto', 'เลือกให้ตามลุค'], ['none', 'ไม่ใส่เพลง'], ...B.tracks.map(t => [t.id, t.name])])}<div class="row" style="margin-top:12px"><label class="btn sm">เพิ่มเพลงของฉัน<input type="file" hidden accept="audio/*" data-chg="track"></label>${B.tracks.find(t => t.own && t.id === cfg.music) ? h`<button class="btn sm del" data-act="deltrack">ลบเพลงนี้</button>` : ''}</div>
    <p class="m" style="margin-top:8px">เพลงในแอปสังเคราะห์ขึ้นเอง ส่วนเพลงที่คุณเพิ่มต้องมีสิทธิ์ใช้</p>
    <label class="f">ความดังเพลง<input type="range" min="0.1" max="1.5" step="0.1" value="${cfg.music_vol}" data-inp="music_vol"></label><h3>เอฟเฟกต์เสียง</h3>${seg('sfx', [['none', 'ไม่ใส่'], ['light', 'เบาๆ'], ['full', 'จัดเต็ม']])}`,
  text: () => h`<label class="f">พาดหัว<input maxlength="60" data-inp="headline" value="${cfg.headline}" placeholder="เว้นว่างให้ AI คิด"></label><div style="margin-top:8px">${tog('head', 'แสดงพาดหัว')}${tog('subs', 'ซับไตเติล')}${tog('labels', 'ป้ายจุดเด่น', 'ขึ้นตอนพูดถึงจุดเด่น')}${tog('numbers', 'เลขลำดับ', 'ขึ้นตอนไล่เป็นข้อ')}${tog('price_tag', 'ป้ายราคา', 'ใช้ราคาจากข้อมูลสินค้าเท่านั้น')}${tog('backdrop', 'พื้นหลังซับ', 'ช่วยให้อ่านชัดเมื่อภาพสว่าง')}</div>`,
  pic: () => h`<h3 style="margin-top:0">วิดีโอแนวนอน</h3>${seg('fit', [['auto', 'อัตโนมัติ', 'แนวตั้งเต็มจอ แนวนอนเบลอขอบ'], ['cover', 'เต็มจอ', 'ครอปด้านข้าง'], ['blur', 'เห็นครบ', 'เบลอพื้นที่ว่าง']], 1)}<h3>สีภาพ</h3>${seg('grade', [['none', 'สีเดิม'], ['bright', 'สว่างขึ้น'], ['clean', 'สะอาดตา'], ['warm', 'อุ่น'], ['vivid', 'สีสด']])}<h3>ตอนเปลี่ยนประโยค</h3>${seg('transition', [['cut', 'ตัดตรง'], ['flash', 'แฟลชขาว'], ['dip', 'จางจากดำ']])}`,
};
act.tab = b => { tab = b.dataset.v; keepFocus(draw, `[data-act=tab][data-v="${tab}"]`) };
act.chip = b => { cfg.brief = (cfg.brief ? cfg.brief.trim() + ' ' : '') + b.dataset.v; save(); draw() };
act.role = b => { const m = cfg.media.find(x => x.id === b.dataset.id), k = Object.keys(ROLE); m.role = k[(k.indexOf(m.role || 'auto') + 1) % 3]; save(); keepFocus(draw, `[data-act=role][data-id="${m.id}"]`) };
act.unpick = b => { cfg.media = cfg.media.filter(x => x.id !== b.dataset.id); save(); draw() };
act.dictate = b => {
  const R = new webkitSpeechRecognition(); R.lang = 'th-TH'; b.textContent = 'กำลังฟัง'; b.classList.add('rec');
  R.onresult = ev => { cfg.brief = ((cfg.brief ? cfg.brief.trim() + ' ' : '') + ev.results[0][0].transcript).slice(0, 500); save() };
  R.onerror = ev => toast(ev.error === 'not-allowed' ? 'อนุญาตให้ใช้ไมค์ในเบราว์เซอร์ก่อน' : 'ฟังไม่ชัด ลองพูดใหม่'); R.onend = draw; R.start();
};
act.sample = async b => { b.disabled = true; try { await new Audio(URL.createObjectURL(await api('POST', '/voice/sample', { engine: cfg.engine, voice: cfg.voice_name }))).play() } finally { b.disabled = false } };
const nameOf = (k, v) => ({ mode: { voice: 'รีวิวพากย์เสียง', hq: 'ภาพสวย จังหวะช้า', multi: 'หลายคลิป หลายมุม', fast: 'ตัดเร็ว' }, voice: { ai: 'AI พากย์', mix: 'AI พากย์ + เสียงเดิม', original: 'เสียงพูดในวิดีโอ', read: 'ฉันอ่านตามบท', dub: 'ฉันพากย์ทับ', none: 'ไม่มีเสียงพูด' }, sfx: { none: 'ไม่ใส่', light: 'เบาๆ', full: 'จัดเต็ม' } })[k][v];
act.cut = b => {
  if (!(cfg.length >= 5 && cfg.length <= 180)) return toast('ความยาวต้องอยู่ระหว่าง 5 ถึง 180 วินาที');
  if (store.get('noask')) return act.start(b);
  const row = (a, v) => h`<div class="tg"><span class="m">${a}</span><span style="text-align:right">${v}</span></div>`, eng = B.engines.find(x => x.id === cfg.engine), mus = B.tracks.find(t => t.id === cfg.music);
  sheet('ตรวจตั้งค่าก่อนตัด', h`${row('วิดีโอ', cfg.media.length + ' ไฟล์')}${row('จะได้', `${cfg.count} คลิป, ราว ${cfg.length} วินาที, 9:16`)}${row('แบบคลิป', nameOf('mode', cfg.mode))}${row('สินค้า', prod?.name || 'ไม่ได้ระบุ')}${row('ลุค', cfg.theme === 'auto' ? 'เลือกให้ตามสินค้า' : look().name)}${row('เสียงพูด', nameOf('voice', cfg.voice) + (['ai', 'mix'].includes(cfg.voice) ? `, ${eng.name} ${eng.voices.find(v => v.id === cfg.voice_name)?.name || ''}` : ''))}${row('เพลง', `${mus?.name || (cfg.music === 'none' ? 'ไม่ใส่เพลง' : 'เลือกให้ตามลุค')}, เอฟเฟกต์${nameOf('sfx', cfg.sfx)}`)}${row('ปิดท้าย', !cfg.endcard ? 'ไม่มี' : cfg.closing || 'ให้ AI คิดข้อความ')}<label class="tg"><span>ถามก่อนตัดทุกครั้ง</span><input type="checkbox" role="switch" data-chg="ask" checked></label>`, h`<button class="btn" data-act="close">แก้ตั้งค่า</button><button class="btn y" data-act="start">ตัดคลิป</button>`);
};
chg.ask = i => store.set('noask', !i.checked);
act.start = async b => { b.disabled = true; try { await api('POST', '/jobs', { ...cfg, product_id: prod?.id || '' }); cfg.headline = ''; save(); if ($('#sheet').open) act.close(); page = 'jobs'; await refresh(); draw(); scrollTo(0, 0) } catch (x) { b.disabled = false; throw x } };
act.recipe = b => { const r = B.recipes.find(x => x.id === b.dataset.id); cfg = { ...B.defaults, ...r.cfg, media: cfg.media, product_id: cfg.product_id }; fixEngine(); draw(); toast('ใช้สูตร ' + r.name) };
act.addrecipe = async () => { const n = $('#rname').value.trim(); if (!n) return toast('ตั้งชื่อสูตรก่อน'); B.recipes.unshift(await api('POST', '/recipes', { name: n, cfg })); draw(); toast('บันทึกสูตรแล้ว') };
act.delrecipe = async b => { await api('DELETE', '/recipes/' + b.dataset.id); B.recipes = B.recipes.filter(x => x.id !== b.dataset.id); draw() };

// อัปโหลดเป็นท่อน ต่อเองเมื่อเน็ตสะดุด
async function upload(f, kind = 'media') {
  const u = { k: Math.random().toString(36).slice(2), name: f.name, p: 0 }; if (kind === 'media') { ups.push(u); draw() }
  try {
    const s = await api('POST', '/uploads', { name: f.name, size: f.size, kind }); let at = 0, bad = 0;
    while (at < f.size) {
      try { at = (await api('PUT', `/uploads/${s.id}?offset=${at}`, f.slice(at, at + s.chunk))).got; bad = 0 } catch (x) { if (x.code || ++bad > 4) throw x; await new Promise(r => setTimeout(r, 1500 * bad)) }
      u.p = Math.round(at / f.size * 100); const el = $(`[data-up="${u.k}"]`); if (el) el.textContent = u.p === 100 ? 'กำลังดูภาพ' : u.p + '%';
    }
    return await api('POST', `/uploads/${s.id}/finish`);
  } finally { ups = ups.filter(x => x !== u) }
}
async function addFiles(fs) { for (const f of fs) { try { const m = await upload(f); media.unshift(m); cfg.media.push({ id: m.id, role: 'auto' }); save() } catch (x) { toast(f.name + ': ' + x.message) } draw() } }
chg.files = i => addFiles([...i.files]);
chg.track = async i => { toast('กำลังเพิ่มเพลง'); const t = await upload(i.files[0], 'music'); B.tracks.push(t); cfg.music = t.id; save(); draw() };
act.deltrack = async () => { await api('DELETE', '/tracks/' + cfg.music); B.tracks = B.tracks.filter(t => t.id !== cfg.music); cfg.music = 'auto'; save(); draw() };
act.library = () => sheet('ไฟล์ที่เคยใช้', h`<div class="row" style="align-items:stretch">${media.map(m => h`<div><button class="th pick" data-act="pick" data-id="${m.id}" ${pressed(cfg.media.some(x => x.id === m.id))} aria-label="${m.name}"><img src="/api/file/media/${m.thumb}" alt=""></button><br><button class="lnk m" data-act="delmedia" data-id="${m.id}">ลบไฟล์</button></div>`)}</div>`, h`<button class="btn dark" data-act="close">เสร็จแล้ว</button>`);
act.pick = b => { const id = b.dataset.id, i = cfg.media.findIndex(x => x.id === id); i < 0 ? cfg.media.push({ id, role: 'auto' }) : cfg.media.splice(i, 1); save(); b.setAttribute('aria-pressed', i < 0); draw() };
act.delmedia = async b => { if (!sure(b)) return; await api('DELETE', '/media/' + b.dataset.id); media = media.filter(m => m.id !== b.dataset.id); cfg.media = cfg.media.filter(m => m.id !== b.dataset.id); save(); draw(); act.library() };
const sure = b => { if (b.dataset.sure) return true; b.dataset.sure = 1; b.textContent = 'กดอีกครั้งเพื่อลบ'; setTimeout(() => { if (b.isConnected) { delete b.dataset.sure; b.textContent = 'ลบ' } }, 4000); return false };

// สินค้า
function vProd() {
  const p = prod;
  return h`<div class="prod"><div>${p.image ? h`<img src="/api/file/media/${p.image}" alt="รูปสินค้า">` : h`<div class="noimg">ยังไม่มีรูป</div>`}<label class="lnk m">เปลี่ยนรูป<input type="file" hidden accept="image/*" data-chg="pimg"></label></div>
  <div><div class="row sp" style="align-items:start;flex-wrap:nowrap"><b>${p.name || 'ยังไม่มีชื่อสินค้า'}</b><button class="btn sm" data-act="noprod">เปลี่ยน</button></div>
  ${p.price_min ? h`<div class="price">${baht(p.price_min)}${p.price_max > p.price_min ? ' – ' + baht(p.price_max) : ''}</div>` : ''}
  <p class="m">${[p.platform, p.sold ? 'ขายแล้ว ' + p.sold.toLocaleString() : '', p.rating ? 'คะแนน ' + p.rating : '', p.commission_rate ? `ค่าคอม ${p.commission_rate}%${p.commission ? ` (${baht(p.commission)})` : ''}` : ''].filter(Boolean).join(', ')}</p></div></div>
  <label class="f" style="margin-top:14px">จุดเด่น บรรทัดละข้อ<textarea rows="4" data-inp="hl" placeholder="เช่น ปรับแรงลมได้ 3 ระดับ">${(p.highlights || []).join('\n')}</textarea></label>
  <div class="row" style="margin-top:10px"><button class="btn sm" data-act="editprod">แก้ข้อมูลและราคา</button>${B.ai ? h`<button class="btn sm" data-act="genhl">ให้ AI หาจุดเด่น</button><button class="btn sm" data-act="prompts">prompt สร้างวิดีโอเพิ่ม</button>` : ''}</div>`;
}
const setProd = p => { prod = p; notes = p?.notes || []; cfg.product_id = p?.id || ''; save(); if (p && !B.products.some(x => x.id === p.id)) B.products.unshift(p); B.products = B.products.map(x => x.id === p?.id ? p : x); draw() };
act.link = async b => { const t = $('#plink').value; if (!t.trim()) return toast('วางลิงก์สินค้าก่อน'); b.disabled = true; b.textContent = 'กำลังดึง'; try { setProd(await api('POST', '/products/link', { text: t })); if (!prod.name) act.editprod() } finally { b.disabled = false; b.textContent = 'ดึงข้อมูล' } };
act.manual = async () => { setProd(await api('POST', '/products', {})); act.editprod() };
act.noprod = () => setProd(null);
act.products = () => sheet('สินค้าที่เคยใช้', h`${B.products.filter(p => p.name).map(p => h`<div class="tg"><button class="lnk" data-act="useprod" data-id="${p.id}">${p.name}</button><span>${baht(p.price_min)}</span></div>`)}`);
act.useprod = b => { setProd(B.products.find(p => p.id === b.dataset.id)); act.close() };
act.editprod = () => sheet('ข้อมูลสินค้า', h`<label class="f">ชื่อสินค้า<input id="f-name" value="${prod.name}"></label><div class="g2" style="margin-top:12px">${[['price_min', 'ราคาต่ำสุด (บาท)'], ['price_max', 'ราคาสูงสุด (บาท)'], ['commission_rate', 'ค่าคอม (%)'], ['commission', 'ค่าคอมต่อชิ้น (บาท)'], ['sold', 'ขายแล้ว'], ['rating', 'คะแนน']].map(([k, n]) => h`<label class="f">${n}<input id="f-${k}" inputmode="decimal" value="${prod[k]}"></label>`)}</div><label class="f" style="margin-top:12px">ลิงก์ Affiliate<input id="f-link" value="${prod.link}"></label><label class="f" style="margin-top:12px">รายละเอียดจากหน้าร้าน<textarea id="f-description" rows="5">${prod.description}</textarea></label>`, h`<button class="btn dark" data-act="saveprod">บันทึกสินค้า</button>`);
act.saveprod = async () => { const d = {}; $$('[id^=f-]').forEach(i => d[i.id.slice(2)] = i.value); if (!d.name.trim()) return toast('ใส่ชื่อสินค้าก่อน'); setProd(await api('PATCH', '/products/' + prod.id, d)); act.close() };
act.genhl = async b => { b.disabled = true; b.textContent = 'กำลังอ่านสินค้า'; try { setProd(await api('POST', `/products/${prod.id}/highlights`)) } finally { draw() } };
act.prompts = async b => { b.disabled = true; b.textContent = 'กำลังคิด'; try { const ps = await api('POST', `/products/${prod.id}/prompts`); sheet('prompt สร้างวิดีโอสินค้า', h`<p class="m">คัดลอกไปวางในแอปสร้างวิดีโอ AI พร้อมแนบรูปสินค้า แล้วนำคลิปที่ได้กลับมาใส่ที่นี่</p>${ps.map(p => h`<h3>${p.title}</h3><textarea rows="5" readonly>${p.prompt}</textarea><button class="btn sm" data-act="cp" data-v="${p.prompt}" style="margin-top:8px">คัดลอก</button>`)}`) } finally { draw() } };
chg.pimg = async i => setProd(await api('POST', `/products/${prod.id}/image`, i.files[0]));
chg.scan = async i => { toast('AI กำลังอ่านภาพ'); const p = await api('POST', '/products', {}); setProd(await api('POST', `/products/${p.id}/image?scan=true`, i.files[0])); act.editprod() };
act.cp = b => copy(b.dataset.v);

// ---------- หน้างาน ----------
const ST = { queued: 'รอคิว', running: 'กำลังทำ', review: 'รอคุณตรวจบท', record: 'รอเสียงของคุณ', done: 'เสร็จแล้ว', error: 'ไม่สำเร็จ', canceled: 'หยุดแล้ว' };
function vJobs() {
  return h`<h1>งาน</h1>${jobs.length ? jobs.map(j => h`<section class="job">${j.thumb ? h`<img src="/api/file/media/${j.thumb}" alt="">` : h`<span class="ni"></span>`}<div><b>${j.product_name || 'ไม่ได้ระบุสินค้า'}</b><br><span class="${j.status === 'error' ? 'err' : j.status === 'done' ? 'good' : ''}">${j.status === 'running' ? j.step || 'กำลังทำ' : j.error || ST[j.status]}</span>${j.status === 'running' ? h`<div class="bar" role="progressbar" aria-valuenow="${Math.round(j.progress * 100)}" aria-valuemin="0" aria-valuemax="100"><i style="width:${Math.max(2, j.progress * 100)}%"></i></div>` : ''}${(j.notes || []).map(n => h`<div class="m">${n}</div>`)}</div>
  <div class="row">${{ review: h`<button class="btn y" data-act="review" data-id="${j.id}">ตรวจบท</button>`, record: h`<button class="btn y" data-act="record" data-id="${j.id}">อัดเสียง</button>`, done: h`<button class="btn dark" data-act="clip" data-id="${j.clips?.[0]}">ดูคลิป</button>`, error: h`<button class="btn dark" data-act="jr" data-id="${j.id}">ลองใหม่</button>`, canceled: h`<button class="btn" data-act="jr" data-id="${j.id}">ทำต่อ</button>` }[j.status] || ''}${['queued', 'running'].includes(j.status) ? h`<button class="btn" data-act="jc" data-id="${j.id}">หยุด</button>` : h`<button class="btn del" data-act="jd" data-id="${j.id}">ลบ</button>`}</div></section>`) : h`<section class="empty"><p>ยังไม่มีงาน เลือกวิดีโอกับสินค้าแล้วกดตัดคลิป</p><button class="btn y" data-act="go" data-v="make">สร้างคลิปแรก</button></section>`}`;
}
const jpost = (id, p, d) => api('POST', `/jobs/${id}/${p}`, d || {}).then(refresh);
act.jr = b => jpost(b.dataset.id, 'retry'); act.jc = b => jpost(b.dataset.id, 'cancel');
act.jd = async b => { if (sure(b)) { await api('DELETE', '/jobs/' + b.dataset.id); await refresh() } };
// ตรวจบท
let rv;
act.review = async b => { rv = await api('GET', '/jobs/' + b.dataset.id); vReview() };
const warn = c => c?.length ? h`<div class="w">${c.map(x => `${x.word}: ${x.why}`).join(', ')}</div>` : '';
const shotUrl = (n, l) => { const m = rv.cfg.media[l.clip]; return m ? `/api/media/${m.id}/frame?t=${l.start}` : '' };
act.shot = b => {
  const [n, i] = b.dataset.v.split('.').map(Number), all = rv.cfg.media.flatMap((x, c) => { const m = media.find(y => y.id === x.id); if (!m) return []; const k = m.kind === 'image' ? 1 : Math.min(12, Math.max(1, Math.ceil(m.duration / 2))); return Array.from({ length: k }, (_, j) => ({ c, id: m.id, t: +(m.duration * j / k).toFixed(1) })) });
  sheet(`เลือกภาพของประโยคที่ ${i + 1}`, h`<p>${rv.plan[n].lines[i].text}</p><div class="shots">${all.map(s => h`<button class="pick" data-act="setshot" data-v="${n}.${i}.${s.c}" data-t="${s.t}" aria-label="วิดีโอที่ ${s.c + 1} วินาทีที่ ${s.t}"><img src="/api/media/${s.id}/frame?t=${s.t}" alt="" loading="lazy"><span>${s.t} วิ</span></button>`)}</div>`, h`<button class="btn" data-act="backreview">กลับไปบท</button>`);
  $('#sheet').scrollTop = 0;
};
act.backreview = () => vReview();
act.setshot = b => { const [n, i, c] = b.dataset.v.split('.').map(Number); Object.assign(rv.plan[n].lines[i], { clip: c, start: +b.dataset.t, pinned: true }); vReview(); $(`[data-act=shot][data-v="${n}.${i}"]`)?.focus() };
function vReview() {
  sheet('ตรวจบทก่อนตัด', h`${rv.plan.map((c, n) => h`${rv.plan.length > 1 ? h`<h2 style="margin-top:${n ? 28 : 0}px">คลิปที่ ${n + 1}${c.angle ? ': ' + c.angle : ''}</h2>` : ''}
  <div class="g2"><label class="f">พาดหัว<input data-rv="${n}.headline" value="${c.headline}" maxlength="60"></label><label class="f">ลุค<select data-rv="${n}.theme">${B.looks.map(l => h`<option value="${l.id}" ${l.id === c.theme ? 'selected' : ''}>${l.name}</option>`)}</select></label></div>${c.reason ? h`<p class="m" style="margin-top:8px">${c.reason}</p>` : ''}
  ${rv.cfg.endcard && h`<label class="f" style="margin-top:12px">ข้อความชวนซื้อตอนจบ<input data-rv="${n}.cta" value="${c.cta}" maxlength="30"></label>`}
  <h3>บทพูด</h3>${c.lines.map((l, i) => h`<div class="ln">${rv.cfg.voice === 'original' ? h`<b>${i + 1}</b>` : h`<button class="shot" data-act="shot" data-v="${n}.${i}" aria-label="เปลี่ยนภาพของประโยคที่ ${i + 1}">${shotUrl(n, l) ? h`<img src="${shotUrl(n, l)}" alt="">` : h`<i>AI เลือกภาพ</i>`}<span>เปลี่ยน</span></button>`}<textarea rows="2" data-rv="${n}.lines.${i}.text" aria-label="ประโยคที่ ${i + 1}">${l.text}</textarea><input class="lab" data-rv="${n}.lines.${i}.label" value="${l.label}" placeholder="ป้ายบนภาพ" aria-label="ป้ายของประโยคที่ ${i + 1}"><button class="btn sm x del" style="min-height:44px" data-act="rvdel" data-v="${n}.${i}" aria-label="ลบประโยคที่ ${i + 1}">×</button>${local() ? h`<div class="row say"><select data-rv="${n}.lines.${i}.emotion" aria-label="อารมณ์ของประโยคที่ ${i + 1}"><option value="">อารมณ์ตามเสียงที่บันทึก</option>${Object.entries(B.emotions).map(([k, x]) => h`<option value="${k}" ${l.emotion === k ? 'selected' : ''}>${x}</option>`)}</select><button class="btn sm" data-act="say" data-v="${n}.${i}">ฟัง</button><button class="btn sm" data-act="say" data-v="${n}.${i}.1">สร้างเสียงใหม่</button></div>` : ''}${warn(rv.checks?.[n]?.[i])}</div>`)}
  ${rv.cfg.voice === 'original' ? '' : h`<button class="lnk" data-act="rvadd" data-v="${n}">เพิ่มประโยค</button>`}
  <div class="g2" style="margin-top:12px"><label class="f">แคปชั่น<textarea rows="3" data-rv="${n}.caption">${c.caption}</textarea></label><label class="f">แฮชแท็ก คั่นด้วยเว้นวรรค<textarea rows="3" data-rv="${n}.hashtags">${c.hashtags.map(t => '#' + t).join(' ')}</textarea></label></div>${warn(rv.head_checks?.[n]) && h`<p class="err m">${rv.head_checks[n].map(x => `${x.word}: ${x.why}`).join(', ')}</p>`}`)}`,
    h`<button class="btn" data-act="rvnew">เขียนบทใหม่</button><button class="btn y" data-act="rvok">${{ read: 'ใช้บทนี้ แล้วไปอัดเสียง', dub: 'ใช้บทนี้ แล้วไปพากย์' }[rv.cfg.voice] || 'ใช้บทนี้ ตัดเลย'}</button>`);
}
const local = () => rv.cfg.engine === 'makok' && ['ai', 'mix'].includes(rv.cfg.voice);
act.say = async b => { // เสียงรายประโยค take ใหม่ = สร้างใหม่เฉพาะประโยคนี้
  const [n, i, again] = b.dataset.v.split('.').map(Number), l = rv.plan[n].lines[i], t = b.textContent; if (!l.text.trim()) return toast('ใส่ข้อความก่อน');
  b.disabled = true; b.textContent = 'กำลังสร้าง';
  try { const take = (l.take || 0) + (again || 0), f = await api('POST', `/jobs/${rv.id}/say`, { ...l, take }); if (take) l.take = take; await new Audio(URL.createObjectURL(f)).play() } finally { b.disabled = false; b.textContent = t }
};
act.rvdel = b => { const [n, i] = b.dataset.v.split('.').map(Number); if (rv.plan[n].lines.length < 2) return toast('ต้องเหลืออย่างน้อย 1 ประโยค'); rv.plan[n].lines.splice(i, 1); rv.checks?.[n]?.splice(i, 1); vReview() };
act.rvadd = b => { rv.plan[b.dataset.v].lines.push({ text: '', label: '', clip: null, start: 0, number: 0, price: false }); vReview() };
act.rvok = async () => { await jpost(rv.id, 'approve', { plan: rv.plan }); act.close(); toast('รับบทแล้ว กำลังทำต่อ') };
act.rvnew = async () => { await jpost(rv.id, 'rewrite'); act.close() };
// อัดเสียง
let rj, at = 0, mr, takes;
act.record = async b => { rj = await api('GET', '/jobs/' + b.dataset.id); takes = rj.cfg.voice === 'dub' ? rj.plan.map((c, n) => ({ id: `${n}_dub`, n, dub: 1, text: c.lines.map(l => l.text).join('\n') })) : rj.plan.flatMap((c, n) => c.lines.map((l, i) => ({ id: `${n}_${i}`, text: l.text }))); at = Math.max(0, takes.findIndex(t => !rj.recorded.includes(t.id))); vRecord() };
function vRecord() {
  const t = takes[at], has = rj.recorded.includes(t.id), left = takes.filter(x => !rj.recorded.includes(x.id)).length, live = isSecureContext && navigator.mediaDevices;
  sheet(t.dub ? `พากย์ทับคลิป ${at + 1}/${takes.length}` : `อ่านประโยคที่ ${at + 1}/${takes.length}`, h`<div class="${t.dub ? 'two' : ''}">${t.dub ? h`<video id="pv" src="/api/jobs/${rj.id}/voice/${t.n}_preview.mp4" playsinline muted controls></video>` : ''}<div><p class="prompt" style="white-space:pre-line;${t.dub ? 'font-size:18px;padding:18px' : ''}">${t.text}</p>
  <div class="row">${live ? h`<button class="btn dark" data-act="mic" id="mic">${has ? 'อัดใหม่' : 'เริ่มอัด'}</button>` : h`<label class="btn dark">${has ? 'อัดใหม่' : 'อัดเสียง'}<input type="file" hidden accept="audio/*" capture data-chg="voicefile"></label>`}${has ? h`<button class="btn" data-act="listen">ฟัง</button>` : ''}<span class="grow"></span><button class="btn" data-act="rgo" data-v="-1" ${at ? '' : 'disabled'}>ก่อนหน้า</button><button class="btn" data-act="rgo" data-v="1" ${at < takes.length - 1 ? '' : 'disabled'}>ถัดไป</button></div><p class="m" style="margin-top:12px">${left ? `เหลืออีก ${left} ท่อน` : 'อัดครบแล้ว'}</p></div></div>`,
    h`<button class="btn y" data-act="rdone" ${left ? 'disabled' : ''}>ใช้เสียงนี้ ตัดคลิป</button>`);
}
async function sendVoice(blob) { await api('PUT', `/jobs/${rj.id}/voice/${takes[at].id}`, blob); if (!rj.recorded.includes(takes[at].id)) rj.recorded.push(takes[at].id); if (!takes[at].dub && at < takes.length - 1) at++; vRecord() }
chg.voicefile = i => sendVoice(i.files[0]);
act.mic = async b => {
  if (mr?.state === 'recording') return mr.stop();
  let s; try { s = await navigator.mediaDevices.getUserMedia({ audio: { echoCancellation: false, noiseSuppression: true } }) } catch { return toast('อนุญาตให้ใช้ไมค์ในเบราว์เซอร์ก่อน') }
  const parts = []; mr = new MediaRecorder(s); mr.ondataavailable = x => parts.push(x.data);
  mr.onstop = () => { s.getTracks().forEach(t => t.stop()); $('#pv')?.pause(); sendVoice(new Blob(parts, { type: mr.mimeType })).catch(x => { toast(x.message); vRecord() }) };
  const v = $('#pv'); if (v) { v.currentTime = 0; v.muted = true; v.onended = () => mr.state === 'recording' && mr.stop(); await v.play() }
  mr.start(); b.textContent = 'หยุดอัด'; b.classList.add('rec');
};
act.listen = () => new Audio(`/api/jobs/${rj.id}/voice/${takes[at].id}?${Date.now()}`).play();
act.rgo = b => { at += +b.dataset.v; vRecord() };
act.rdone = async () => { await jpost(rj.id, 'voice-done'); act.close() };

// ---------- หน้าคลิป ----------
function vClips() {
  const q = filter.q.toLowerCase(), list = clips.filter(c => (!filter.d || new Date(c.created * 1000).toLocaleDateString('sv') === filter.d) && (filter.s === 'all' || c.posted === (filter.s === 'posted')) && (!q || (c.product_name + c.headline + c.caption).toLowerCase().includes(q))), days = {};
  for (const c of list) (days[new Date(c.created * 1000).toLocaleDateString('th-TH', { weekday: 'long', day: 'numeric', month: 'long' })] ||= []).push(c);
  return h`<h1>คลิป</h1><div class="row" style="margin-bottom:20px"><input class="grow" data-inp="q" id="q" value="${filter.q}" placeholder="ค้นหาชื่อสินค้าหรือพาดหัว" aria-label="ค้นหา" style="max-width:380px"><input type="date" data-chg="day" value="${filter.d}" aria-label="เลือกวัน" style="width:auto"><div class="seg">${[['all', 'ทั้งหมด'], ['new', 'ยังไม่โพสต์'], ['posted', 'โพสต์แล้ว']].map(([k, n]) => h`<button data-act="flt" data-v="${k}" ${pressed(filter.s === k)}>${n}</button>`)}</div></div>
  ${Object.entries(days).map(([d, cs]) => h`<h2>${d}</h2><div class="grid">${cs.map(c => h`<button class="clip" data-act="clip" data-id="${c.id}"><img src="/api/file/clips/${c.thumb}" alt="" loading="lazy"><em class="${c.posted ? 'ok' : ''}">${c.posted ? 'โพสต์แล้ว' : 'ยังไม่โพสต์'}</em><div>${c.headline || c.product_name || 'คลิป'}</div></button>`)}</div>`)}${list.length ? '' : h`<section class="empty">${clips.length ? 'ไม่พบคลิปที่ตรงกับที่ค้นหา' : 'คลิปที่ตัดเสร็จจะอยู่ที่นี่'}</section>`}`;
}
chg.day = i => { filter.d = i.value; draw() };
act.flt = b => { filter.s = b.dataset.v; draw() };
const capt = c => c.caption + (c.hashtags.length ? '\n\n' + c.hashtags.map(t => '#' + t).join(' ') : '');
let cur;
act.clip = b => {
  const c = cur = clips.find(x => x.id === b.dataset.id); if (!c) return toast('คลิปนี้ถูกลบแล้ว');
  const f = `/api/file/clips/${c.file}`, dl = (c.product_name || 'clip').replace(/[^\p{L}\p{M}\p{N} ._-]/gu, '').slice(0, 40).trim() + '.mp4';
  sheet(c.headline || 'คลิป', h`<div class="two"><div><video src="${f}" poster="/api/file/clips/${c.thumb}" controls playsinline></video><p class="m" style="margin-top:8px">${c.duration} วินาที, 1080×1920</p></div><div>
  ${c.warnings?.length ? h`<p class="err">ควรตรวจก่อนโพสต์: ${c.warnings.map(w => `${w.word} (${w.why})`).join(', ')}</p>` : ''}
  <div class="row"><a class="btn y" href="${f}?download=${encodeURIComponent(dl)}" download="${dl}">บันทึกวิดีโอ</a>${navigator.canShare ? h`<button class="btn" data-act="share" data-v="${dl}">แชร์</button>` : ''}</div>
  <label class="f" style="margin-top:16px">แคปชั่นและแฮชแท็ก<textarea rows="6" id="cap">${capt(c)}</textarea></label><div class="row" style="margin-top:8px"><button class="btn sm" data-act="cpcap">คัดลอกแคปชั่น</button>${c.link ? h`<button class="btn sm" data-act="cp" data-v="${c.link}">คัดลอกลิงก์สินค้า</button>` : ''}</div>
  <label class="tg" style="margin-top:12px"><span>โพสต์แล้ว</span><input type="checkbox" role="switch" data-chg="posted" ${c.posted ? 'checked' : ''}></label>
  <div class="g2"><label class="f">ยอดวิว<input inputmode="numeric" data-chg="stat" data-k="views" value="${c.views}"></label><label class="f">ค่าคอมที่ได้ (บาท)<input inputmode="decimal" data-chg="stat" data-k="commission" value="${c.commission}"></label></div>
  <h3>ทำคลิปนี้ใหม่จากบทเดิม</h3><div class="g2"><label class="f">ลุค<select id="r-theme">${B.looks.map(l => h`<option value="${l.id}" ${l.id === c.theme ? 'selected' : ''}>${l.name}</option>`)}</select></label><label class="f">ความเร็วเสียง<select id="r-speed"><option value="">เท่าเดิม</option>${[0.9, 1, 1.1, 1.2, 1.3, 1.4].map(s => h`<option value="${s}">${s}×</option>`)}</select></label></div><label class="f" style="margin-top:10px">ข้อความชวนซื้อตอนจบ<input id="r-closing" maxlength="30" placeholder="เหมือนเดิม"></label><div class="row" style="margin-top:10px"><button class="btn sm" data-act="remake">ทำใหม่</button>${['ai', 'mix'].includes(jobs.find(j => j.id === c.job)?.cfg.voice) ? h`<button class="btn sm" data-act="reline">แก้บทหรือเสียงรายประโยค</button>` : ''}<button class="btn sm del" data-act="delclip">ลบ</button></div></div></div>`);
};
act.cpcap = () => copy($('#cap').value);
act.share = async b => { b.disabled = true; try { const f = new File([await (await fetch('/api/file/clips/' + cur.file)).blob()], b.dataset.v, { type: 'video/mp4' }); if (!navigator.canShare({ files: [f] })) return toast('เบราว์เซอร์นี้แชร์ไฟล์ไม่ได้ ใช้บันทึกวิดีโอแทน'); await navigator.share({ files: [f], text: $('#cap').value }) } catch (x) { if (x.name !== 'AbortError') toast('แชร์ไม่สำเร็จ ใช้บันทึกวิดีโอแทน') } finally { b.disabled = false } };
const pclip = async d => { const c = await api('PATCH', '/clips/' + cur.id, d); clips = clips.map(x => x.id === c.id ? c : x); cur = c; draw() };
chg.posted = i => pclip({ posted: i.checked }); chg.stat = i => pclip({ [i.dataset.k]: i.value }).then(() => toast('บันทึกแล้ว'));
act.remake = async () => { const s = $('#r-speed').value; await api('POST', `/clips/${cur.id}/remake`, { theme: $('#r-theme').value, closing: $('#r-closing').value, ...(s ? { speed: +s } : {}) }); act.close(); page = 'jobs'; await refresh(); draw() };
act.reline = async () => { const j = await api('POST', `/clips/${cur.id}/remake`, { theme: $('#r-theme').value, closing: $('#r-closing').value, review: true }); await refresh(); rv = await api('GET', '/jobs/' + j.id); vReview(); $('#sheet').scrollTop = 0 };
act.delclip = async b => { if (sure(b)) { await api('DELETE', '/clips/' + cur.id); clips = clips.filter(c => c.id !== cur.id); act.close(); draw() } };

// ---------- ตั้งค่า ----------
let qr;
const has = k => B.settings[k]?.set, ok = (t, s) => h`<span class="st ${s ? 'on' : ''}">${t}</span>`;
function vSet() {
  const s = B.settings, inp = (k, n) => { const sec = s[k]?.set !== undefined; return h`<label class="f" style="margin-top:12px">${n}<input data-s="${k}" ${sec ? new Raw('type="password" autocomplete="off"') : ''} value="${sec ? '' : s[k]}" placeholder="${s[k]?.set ? 'บันทึกไว้แล้ว ' + s[k].hint : ''}"></label>` };
  const gem = has('gemini_key'), shp = has('shopee_secret') && s.shopee_app_id, elv = has('eleven_key') && s.eleven_voice;
  const row = (n, d, need, on) => h`<tr><td>${n}<small>${d}</small></td><td>${need}</td><td>${ok(on ? 'พร้อมใช้' : 'ยังไม่ได้ใส่ key', on)}</td></tr>`;
  const test = (w, on) => h`<div class="row" style="margin-top:14px"><button class="btn sm" data-act="testkey" data-v="${w}">บันทึกแล้วทดสอบ</button>${on ? h`<button class="btn sm del" data-act="clearkey" data-v="${w}">ลบ</button>` : ''}</div>`;
  const link = (u, t) => h`<a href="${u}" target="_blank" rel="noopener noreferrer">${t}</a>`;
  return h`<h1>ตั้งค่า</h1>
  <section><h2>อะไรต้องใช้ API key</h2><p class="m">ไม่ใส่ key เลยก็ตัดคลิปได้ โดยกรอกชื่อ ราคา และจุดเด่นสินค้าเอง</p><div class="scroll"><table class="need"><thead><tr><th>ความสามารถ</th><th>ใช้ key ของ</th><th>สถานะ</th></tr></thead><tbody>
    ${row('ตัดต่อ ซับ ป้าย เพลง ฉากปิดท้าย', 'ทำในเครื่อง ไม่ใช้อินเทอร์เน็ต', 'ไม่ต้องใช้', true)}${row('เสียงพากย์ฟรี', 'ใช้อินเทอร์เน็ต', 'ไม่ต้องใช้', true)}${row('อัดเสียงอ่านหรือพากย์เอง', 'ใช้ไมค์ของ Mac', 'ไม่ต้องใช้', true)}
    ${row('AI เขียนบทและเลือกช็อต', 'รวมอ่านภาพสินค้า หาจุดเด่น ถอดเสียงพูดเป็นซับ', 'Gemini', gem)}${row('เสียง Gemini และเสียงจำลองของฉัน', 'เป็นธรรมชาติกว่าเสียงฟรี', 'Gemini', gem)}${row('ราคา ค่าคอม ยอดขาย ลิงก์ Affiliate', 'ดึงให้เองจากลิงก์ Shopee', 'Shopee Affiliate', shp)}${row('เสียง ElevenLabs', 'ไม่จำเป็นถ้าใช้ Gemini', 'ElevenLabs', elv)}<tr><td>เสียง MaKokTTS ในเครื่อง (ทดลอง)<small>เปิดใช้และเตรียมโมเดลในหน้า Voice Lab</small></td><td>ไม่ต้องใช้</td><td>${(m => ok(m ? m.ready ? 'พร้อมใช้' : 'ยังไม่พร้อม' : 'ปิดอยู่', m?.ready))(B.engines.find(x => x.id === 'makok'))}</td></tr></tbody></table></div></section>
  <section><h2>Gemini ${ok(gem ? 'ใส่แล้ว' : 'ยังไม่ได้ใส่', gem)}</h2><p class="m">แนะนำให้ใส่ตัวนี้ก่อน สร้าง key ได้ที่ ${link('https://aistudio.google.com/apikey', 'Google AI Studio')} ค่าใช้จ่ายคิดตามบัญชี Google ของคุณ</p>${inp('gemini_key', 'API key')}<div class="g2">${inp('gemini_model', 'โมเดลเขียนบท')}${inp('gemini_tts_model', 'โมเดลเสียง')}</div>${test('gemini', gem)}
    <h3>เสียงจำลองของฉัน</h3><p class="m">อัดเสียงตัวเองแล้วให้ Gemini พากย์แทน ใช้ได้เฉพาะเสียงของคุณเอง เสียงที่อัดจะส่งไปเก็บที่ Google</p>${B.voices.map(v => h`<div class="tg"><span>${v.name}</span><button class="btn sm del" data-act="delvoice" data-id="${v.id}">ลบ</button></div>`)}<button class="btn sm" style="margin-top:8px" data-act="clone" ${gem ? '' : 'disabled'}>${gem ? 'สร้างเสียงของฉัน' : 'ใส่ Gemini API key ก่อน'}</button></section>
  <section><h2>Shopee Affiliate ${ok(shp ? 'ใส่แล้ว' : 'ยังไม่ได้ใส่', shp)}</h2><p class="m">ขอ App ID กับ Secret ได้ในเมนู Open API ของ ${link('https://affiliate.shopee.co.th', 'Shopee Affiliate')}</p><div class="g2">${inp('shopee_app_id', 'App ID')}${inp('shopee_secret', 'Secret')}</div>${test('shopee', shp)}</section>
  <section><h2>ElevenLabs ${ok(elv ? 'ใส่แล้ว' : 'ไม่บังคับ', elv)}</h2><p class="m">ใช้เมื่ออยากได้เสียงจากคลัง ${link('https://elevenlabs.io', 'ElevenLabs')}</p><div class="g2">${inp('eleven_key', 'API key')}${inp('eleven_voice', 'Voice ID')}</div>${inp('eleven_model', 'โมเดล')}${test('eleven', elv)}</section>
  <section><h2>การตัดคลิป</h2><label class="tg"><span>ถามก่อนตัดทุกครั้ง<small>แสดงสรุปการตั้งค่าก่อนเริ่ม</small></span><input type="checkbox" role="switch" data-chg="ask" ${store.get('noask') ? '' : 'checked'}></label>${tog('review', 'หยุดให้ตรวจบทก่อน')}<label class="f" style="margin-top:10px">คำที่ไม่ให้ใช้ในคลิป คั่นด้วยจุลภาค<textarea rows="2" data-s="extra_banned">${s.extra_banned}</textarea></label></section>
  <button class="btn y" data-act="saveset">บันทึกการตั้งค่า</button>
  <section style="margin-top:28px"><h2>ใช้จากมือถือ Android</h2>${B.local ? h`<p>ต่อ WiFi เดียวกับ Mac แล้วสแกนด้วยกล้อง QR ใช้ได้ครั้งเดียวและหมดอายุใน 10 นาที</p>${qr ? h`<div class="qr">${new Raw(qr.svg)}</div><p class="m">${qr.url}</p>` : h`<button class="btn dark" data-act="pair">สร้าง QR</button>`}` : h`<p class="m">เครื่องนี้เชื่อมกับ Mac อยู่</p>`}
  ${B.devices.map(d => h`<div class="tg"><span>${d.name}<small>เชื่อมเมื่อ ${new Date(d.created * 1000).toLocaleString('th-TH')}</small></span><button class="btn sm del" data-act="unpair" data-id="${d.id}">ยกเลิก</button></div>`)}</section>
  <p class="m">key เก็บไว้ใน Mac เครื่องนี้โดยไม่ได้เข้ารหัส วิดีโอ คลิป และเสียงใช้พื้นที่ ${mb(B.storage)} ลบวิดีโอต้นฉบับได้จาก "ไฟล์ที่เคยใช้" ในหน้าสร้าง</p>${B.local ? h`<button class="btn" data-act="quit">ปิดโปรแกรม</button>` : ''}`;
}
const saveSet = async () => { const d = {}; $$('[data-s]').forEach(i => { if (i.type !== 'password' || i.value) d[i.dataset.s] = i.value }); Object.assign(B, await api('PUT', '/settings', d)) };
act.testkey = async b => { b.disabled = true; b.textContent = 'กำลังทดสอบ'; try { await saveSet(); await api('POST', '/settings/test', { what: b.dataset.v }); toast({ gemini: 'Gemini', shopee: 'Shopee Affiliate', eleven: 'ElevenLabs' }[b.dataset.v] + ' ใช้ได้') } finally { draw() } };
act.clearkey = async b => { if (!sure(b)) return; const k = { gemini: ['gemini_key'], shopee: ['shopee_app_id', 'shopee_secret'], eleven: ['eleven_key', 'eleven_voice'] }[b.dataset.v]; Object.assign(B, await api('PUT', '/settings', Object.fromEntries(k.map(x => [x, ''])))); draw(); toast('ลบ key แล้ว') };
act.delvoice = async b => { if (sure(b)) { Object.assign(B, await api('DELETE', '/voices/' + b.dataset.id)); if (cfg.engine === 'gemini' && !B.engines.find(x => x.id === 'gemini').voices.some(v => v.id === cfg.voice_name)) { cfg.voice_name = B.engines.find(x => x.id === 'gemini').voices[0].id; save() } draw() } };
// เสียงจำลอง
let cl;
act.clone = () => { cl = { name: 'เสียงของฉัน', done: {}, on: '' }; vClone() };
function vClone() {
  const live = isSecureContext && navigator.mediaDevices, part = (k, t, x) => h`<h3>${t}${cl.done[k] ? h` ${ok('อัดแล้ว ' + cl.done[k] + ' วิ', 1)}` : ''}</h3><p class="prompt" style="font-size:19px;padding:18px">${x}</p>${live ? h`<button class="btn ${cl.on === k ? 'rec' : 'dark'}" data-act="clrec" data-v="${k}" ${cl.on && cl.on !== k ? 'disabled' : ''}>${cl.on === k ? 'หยุดอัด' : cl.done[k] ? 'อัดใหม่' : 'เริ่มอัด'}</button>` : h`<label class="btn dark">เลือกไฟล์เสียง<input type="file" hidden accept="audio/*" data-chg="clfile" data-k="${k}"></label>`}`;
  sheet('สร้างเสียงของฉัน', h`<p class="m">อัดในห้องเงียบ ใช้ไมค์และที่เดิมทั้งสองช่วง ต้องเป็นเจ้าของเสียงและอายุ 18 ปีขึ้นไป</p>${part('sample', 'ตัวอย่างเสียง 10 ถึง 30 วินาที', 'สวัสดี วันนี้มีของน่าใช้มาให้ดูกันอีกแล้ว ชิ้นนี้หยิบจับถนัดมือ น้ำหนักเบา พกไปไหนก็สะดวก ลองดูรายละเอียดใกล้ๆ กัน แล้วจะรู้ว่าทำไมถึงอยากมีติดบ้านไว้สักชิ้น ใครกำลังหาของขวัญให้คนพิเศษ ชิ้นนี้ก็น่ารักไม่แพ้ใครเลย')}${part('consent', 'คำยินยอมที่ Google กำหนด', B.consent)}<label class="f" style="margin-top:18px">ชื่อเสียง<input id="clname" maxlength="30" value="${cl.name}"></label>`, h`<button class="btn y" data-act="clsend" ${cl.done.sample && cl.done.consent && !cl.on ? '' : 'disabled'}>ส่งให้ Google สร้างเสียง</button>`);
}
const keepName = () => { cl.name = $('#clname')?.value ?? cl.name };
const sendDraft = async (k, blob) => { toast('กำลังตรวจเสียง'); try { cl.done[k] = (await api('PUT', '/voices/draft/' + k, blob)).seconds; toast('อัดแล้ว') } finally { if ($('#clname')) { keepName(); vClone() } } };
chg.clfile = i => sendDraft(i.dataset.k, i.files[0]);
act.clrec = async b => {
  if (mr?.state === 'recording') return mr.stop();
  let s; try { s = await navigator.mediaDevices.getUserMedia({ audio: { echoCancellation: false, noiseSuppression: false } }) } catch { return toast('อนุญาตให้ใช้ไมค์ในเบราว์เซอร์ก่อน') }
  const k = b.dataset.v, parts = []; mr = new MediaRecorder(s); mr.ondataavailable = x => parts.push(x.data);
  mr.onstop = () => { s.getTracks().forEach(t => t.stop()); cl.on = ''; sendDraft(k, new Blob(parts, { type: mr.mimeType })).catch(x => toast(x.message)) };
  mr.start(); cl.on = k; keepName(); vClone();
};
act.clsend = async b => { keepName(); b.disabled = true; b.textContent = 'กำลังสร้างเสียง'; try { const r = await api('POST', '/voices', { name: cl.name }); Object.assign(B, { engines: r.engines, voices: r.voices }); Object.assign(cfg, { engine: 'gemini', voice_name: r.voice.voice }); save(); act.close(); draw(); toast('ใช้เสียงของคุณพากย์ได้แล้ว') } catch (x) { vClone(); throw x } };
act.quit = async () => { const n = jobs.filter(j => j.status === 'running').length; await api('POST', '/quit'); B = null; $('#nav').innerHTML = ''; $('#view').innerHTML = h`<section class="empty"><h2>ปิดโปรแกรมแล้ว</h2><p>${n ? 'งานที่ค้างจะทำต่อเมื่อเปิดครั้งหน้า ' : ''}เปิดใหม่ได้จากไอคอนป้ายคลิป</p></section>` };
act.saveset = async () => { await saveSet(); draw(); toast('บันทึกการตั้งค่าแล้ว') };
act.pair = async () => { qr = await api('POST', '/pair'); draw() };
act.unpair = async b => { await api('DELETE', '/devices/' + b.dataset.id); B.devices = B.devices.filter(d => d.id !== b.dataset.id); draw() };

// ---------- Voice Lab ----------
let L, lab = { engine: 'makok', runtime: 'auto', quant: 'auto', text: '', ref: '', ref_text: '', consent: false, voices: {}, cmp: [], ...store.get('lab', {}) }, labRec = false, labLast = '';
const saveLab = () => store.set('lab', lab);
const QN = { bf16: 'BF16', fp32: 'FP32', int8: 'INT8', int4: 'INT4' }, RN = { auto: 'อัตโนมัติ', mlx: 'MLX', onnx: 'ONNX CPU', online: 'ออนไลน์' };
const lpress = (k, opts) => h`<div class="seg" role="group">${opts.map(([v, n, d, off]) => h`<button data-act="labset" data-k="${k}" data-v="${v}" ${pressed(lab[k] === v)} ${off ? 'disabled' : ''}>${n}${d && h`<small>${d}</small>`}</button>`)}</div>`;
const quants = rt => [...new Set(L.status.variants.filter(v => v.supported && (rt === 'auto' || v.runtime === rt)).map(v => v.quant))];
const variantName = v => `${RN[v.runtime]} ${QN[v.quant]}`;
function vLab() {
  if (!L) { loadLab(); return h`<h1>Voice Lab</h1><section class="empty">กำลังเปิด</section>` }
  const eng = L.engines.find(x => x.id === lab.engine), mk = lab.engine === 'makok', on = L.status.enabled;
  return h`<h1>Voice Lab</h1><p class="m">ลองเสียงพากย์โดยไม่ต้องสร้างคลิป แล้วบันทึกเสียงที่ชอบไปใช้ในหน้าสร้าง</p><div class="make"><div>
  <section><h2>เสียงที่จะลอง</h2><div class="seg" role="group">${(on ? L.engines : [...L.engines, { id: 'makok', name: 'MaKokTTS ในเครื่อง', ready: false }]).map(x => h`<button data-act="labset" data-k="engine" data-v="${x.id}" ${pressed(lab.engine === x.id)}>${x.name}${x.id === 'makok' ? h`<small>${on ? L.status.auto ? 'พร้อมใช้' : 'ยังไม่ได้เตรียมโมเดล' : 'ทดลอง ยังไม่ได้เปิดใช้'}</small>` : x.ready ? '' : h`<small>ใส่ key ในหน้าตั้งค่า</small>`}</button>`)}</div>
  ${mk && !on ? h`<p style="margin:16px 0 0">เปิดใช้ MaKokTTS ได้จากช่อง "โมเดลในเครื่อง"</p>` : ''}
  ${!mk && eng ? h`<label class="f" style="margin-top:14px">เสียง<select data-labv="${eng.id}">${eng.voices.map(v => h`<option value="${v.id}" ${lab.voices[eng.id] === v.id ? 'selected' : ''}>${v.name}</option>`)}</select></label>` : ''}
  ${mk && on ? h`<h3>Runtime</h3>${lpress('runtime', [['auto', 'อัตโนมัติ', 'MLX ก่อน ถ้าไม่ได้ใช้ ONNX'], ['mlx', 'MLX', L.status.mlx ? 'Apple Silicon' : 'ต้องเป็นชิป M, macOS 14 ขึ้นไป', !L.status.mlx], ['onnx', 'ONNX CPU', 'ใช้ได้ทุกเครื่อง']])}
    <h3>Quantization</h3>${lpress('quant', [['auto', 'อัตโนมัติ'], ...quants(lab.runtime).map(q => [q, QN[q]])])}` : ''}</section>
  ${mk && on ? h`<section><h2>เสียงต้นแบบ</h2><p class="m">อัดหรือเลือกไฟล์ที่มีคนพูดคนเดียว 5 ถึง 10 วินาที ไม่มีเพลง ไฟล์อยู่ใน Mac เครื่องนี้เท่านั้น</p>
    ${L.refs.map(r => h`<div class="tg"><label class="pickr"><input type="radio" name="ref" data-chg="labref" value="${r.id}" ${lab.ref === r.id ? 'checked' : ''}> ${r.name} <span class="m">${r.seconds} วิ</span></label><span class="row"><button class="btn sm" data-act="labplayref" data-id="${r.id}">ฟัง</button><button class="btn sm del" data-act="labdelref" data-id="${r.id}">ลบ</button></span></div>`)}
    <div class="row" style="margin-top:12px">${isSecureContext && navigator.mediaDevices ? h`<button class="btn ${labRec ? 'rec' : 'dark'}" data-act="labrec">${labRec ? 'หยุดอัด' : 'อัดเสียง'}</button>` : ''}<label class="btn">เลือกไฟล์<input type="file" hidden accept="audio/*" data-chg="labfile"></label><button class="btn" data-act="labsample">ใช้เสียงตัวอย่าง</button></div>
    <label class="f" style="margin-top:14px">คำพูดในเสียงต้นแบบ (ไม่บังคับ)<textarea rows="2" data-lab="ref_text" maxlength="500" placeholder="พิมพ์ให้ตรงทุกคำ">${lab.ref_text}</textarea></label><p class="m" style="margin-top:6px">ช่วยให้น้ำเสียงใกล้ต้นแบบขึ้นเมื่อใช้ MLX รุ่น ONNX ยังไม่ใช้ข้อความนี้</p>
    <label class="tg"><span>เป็นเสียงของฉัน หรือเจ้าของเสียงอนุญาตแล้ว</span><input type="checkbox" role="switch" data-chg="labok" ${lab.consent ? 'checked' : ''}></label></section>` : ''}
  <section><h2>ข้อความ</h2><textarea id="labtext" rows="5" maxlength="1500" lang="th" data-lab="text" aria-label="ข้อความที่จะให้พูด" placeholder="พิมพ์ข้อความที่จะให้พูด">${lab.text}</textarea>
    <h3>ใส่อารมณ์ตรงที่เคอร์เซอร์อยู่</h3><div class="row emo">${Object.entries(B.emotions).map(([k, n]) => h`<button class="btn sm" data-act="labemo" data-v="${k}" title="[${k}]">${n}</button>`)}</div><p class="m" style="margin-top:8px">อารมณ์มีผลตั้งแต่จุดที่ใส่จนถึงแท็กถัดไป ใช้ได้กับ MaKokTTS เท่านั้น เสียงอื่นจะไม่อ่านแท็ก</p>
    <h3>บทตัวอย่าง</h3><div class="row">${L.scripts.map((s, i) => h`<button class="btn sm" data-act="labscript" data-v="${i}">${s.name}</button>`)}</div>
    <div class="row" style="margin-top:18px"><button class="btn y" data-act="labgo">สร้างเสียง</button><button class="btn" data-act="labcmp">เปรียบเทียบหลายเสียง</button></div></section>
  <div id="labtests">${vTests()}</div></div><aside class="labside"><section id="labmodel">${vModel()}</section>${vProfiles()}</aside></div>`;
}
function vProfiles() {
  return L.profiles.length ? h`<section><h2>เสียงที่บันทึกไว้</h2>${L.profiles.map(p => h`<div class="tg"><span>${p.name}<small>${RN[p.runtime]} ${QN[p.quant] || ''}, ${B.emotions[p.emotion]}</small></span><button class="btn sm del" data-act="labdelprof" data-id="${p.id}">ลบ</button></div>`)}<button class="btn sm" style="margin-top:10px" data-act="labmake">ใช้ในหน้าสร้าง</button></section>` : '';
}
function vModel() {
  const s = L.status, t = s.task, dis = t.busy || !B.local ? 'disabled' : '';
  const src = id => s.sources.find(x => x.id === id);
  return h`<h2>โมเดลในเครื่อง</h2><label class="tg"><span>เปิดใช้ MaKokTTS<small>ทดลอง ไม่กระทบเสียงอื่น</small></span><input type="checkbox" role="switch" data-chg="labon" ${s.enabled ? 'checked' : ''} ${B.local ? '' : 'disabled'}></label>
  ${s.enabled ? h`${t.busy ? h`<p style="margin:12px 0 4px">${t.step}${t.total ? ` ${mb(t.done)} จาก ${mb(t.total)}` : ''}</p><div class="bar" role="progressbar" aria-valuenow="${t.total ? Math.round(t.done / t.total * 100) : 0}" aria-valuemin="0" aria-valuemax="100"><i style="width:${t.total ? t.done / t.total * 100 : 4}%"></i></div><button class="btn sm" style="margin:10px 0" data-act="labstop">หยุด</button>` : ''}${t.error ? h`<p class="err">${t.error}</p>` : ''}
    <p class="m" style="margin:12px 0 0">${s.loaded ? `เปิดอยู่ในหน่วยความจำ: ${variantName(s.loaded)}` : 'ยังไม่ได้เปิดโมเดลในหน่วยความจำ จะเปิดเมื่อสร้างเสียง'} ${s.loaded ? h`<button class="lnk" data-act="labunload">คืนหน่วยความจำ</button>` : ''}</p>
    ${s.variants.map(v => h`<div class="tg"><span>${variantName(v)}<small>${!v.supported ? 'เครื่องนี้ใช้ไม่ได้' : v.ready ? `พร้อมใช้ ${mb(v.size)}` : v.files ? 'ต้องติดตั้งตัวรันใหม่' : src(v.source).ready ? 'มีไฟล์ต้นฉบับแล้ว' : `ดาวน์โหลด ${mb(src(v.source).size)}`}</small></span>${!v.supported ? '' : v.ready ? h`<button class="btn sm del" data-act="labrm" data-v="${v.runtime === 'onnx' && v.quant === 'fp32' ? 'src-onnx' : v.runtime + '-' + v.quant}" ${dis}>ลบ</button>` : h`<button class="btn sm" data-act="labprep" data-v="${v.runtime}.${v.quant}" ${dis}>เตรียม</button>`}</div>`)}
    ${src('torch').ready ? h`<div class="tg"><span>ไฟล์ต้นฉบับของ MLX<small>${mb(src('torch').size)} ลบได้หลังแปลงครบแล้ว</small></span><button class="btn sm del" data-act="labrm" data-v="src-torch" ${dis}>ลบ</button></div>` : ''}
    <button class="btn sm" style="margin-top:12px" data-act="labimport" ${dis}>นำเข้าจากโฟลเดอร์</button>
    <p class="m" style="margin-top:12px">MaKokTTS-v1 โดย PyThaiNLP สัญญาอนุญาต Apache 2.0 หลังเตรียมเสร็จใช้ได้โดยไม่ต่ออินเทอร์เน็ต</p>` : h`<p class="m" style="margin-top:12px">เสียงไทยใส่อารมณ์และเลียนเสียงจากตัวอย่าง ทำงานใน Mac เครื่องนี้ ต้องดาวน์โหลดโมเดลราว 2.5 ถึง 4.1 GB เมื่อคุณกดเตรียมเท่านั้น</p>`}`;
}
const wave = t => h`<button class="wave" data-act="labseek" data-id="${t.id}" aria-label="เลื่อนตำแหน่งเสียง"><svg viewBox="0 0 ${t.peaks.length * 3} 40" preserveAspectRatio="none" aria-hidden="true">${t.peaks.map((p, i) => { const y = Math.max(1, p * 19); return h`<rect x="${i * 3}" y="${20 - y}" width="2" height="${y * 2}"/>` })}</svg><i></i></button>`;
const testName = t => t.engine === 'makok' ? 'MaKokTTS' : L.engines.find(x => x.id === t.engine)?.name || t.engine;
const num = (v, u) => v == null ? 'ไม่ได้วัด' : v + ' ' + u, gb = m => m == null ? 'ไม่ได้วัด' : (m / 1024).toFixed(2) + ' GB';
const METRICS = [['โหลดโมเดล', m => m.runtime === 'online' ? 'ไม่มี' : m.cold ? num(m.load_s, 'วิ') : 'เปิดอยู่แล้ว'], ['เวลาสร้าง', m => num(m.infer_s, 'วิ')], ['ความยาวเสียง', m => num(m.audio_s, 'วิ')], ['RTF', m => m.rtf], ['หน่วยความจำสูงสุด', m => gb(m.peak_mb) + (m.mlx_peak_mb ? `, MLX ${gb(m.mlx_peak_mb)}` : '')], ['Runtime ที่ใช้จริง', m => m.runtime === 'online' ? 'บริการออนไลน์' : `${RN[m.runtime]}${m.runtime === 'mlx' ? ` (${m.device.toUpperCase()})` : ''}`], ['Quantization', m => QN[m.quant] || 'ไม่มี']];
function vPlayer(t) {
  return h`<div class="player"><button class="btn dark" data-act="labplay" data-id="${t.id}">${pl.id === t.id && !pl.a.paused ? 'หยุด' : 'เล่น'}</button>${wave(t)}</div>`;
}
function vTests() {
  const seen = new Set(), out = [];
  for (const t of L.tests) { if (t.group) { if (seen.has(t.group)) continue; seen.add(t.group); out.push(L.tests.filter(x => x.group === t.group).reverse()) } else out.push([t]) }
  const acts = t => ['queued', 'running'].includes(t.status) ? h`<button class="btn sm" data-act="labcancel" data-id="${t.id}">หยุด</button>` : h`${t.status === 'done' ? h`<a class="btn sm" href="/api/lab/tests/${t.id}/audio?download=1" download>WAV</a><a class="btn sm" href="/api/lab/tests/${t.id}/audio?fmt=mp3" download>MP3</a>` : ''}<button class="btn sm" data-act="labagain" data-id="${t.id}">สร้างใหม่</button>${t.engine === 'makok' && t.status === 'done' ? h`<button class="btn sm" data-act="labsave" data-id="${t.id}">บันทึกเป็นเสียง</button>` : ''}<button class="btn sm del" data-act="labdel" data-id="${t.id}">ลบ</button>`;
  const state = t => t.status === 'done' ? vPlayer(t) : h`<p class="${t.status === 'error' ? 'err' : 'm'}">${t.error || t.step || { canceled: 'หยุดแล้ว', queued: 'รอคิว' }[t.status] || 'กำลังทำ'}</p>`;
  const notes = t => (t.metrics?.notes || []).map(n => h`<p class="m">${n}</p>`);
  return h`<h2 style="margin:24px 0 12px">ประวัติการทดสอบ</h2>${out.length ? out.map(g => g.length > 1 ? h`<section><p>${g[0].text}</p>${g.map(t => h`<h3>${testName(t)}${t.metrics ? h` <span class="m">${METRICS[5][1](t.metrics)} ${QN[t.metrics.quant] || ''}</span>` : ''}</h3>${state(t)}${notes(t)}<div class="row">${acts(t)}</div>`)}
    ${g.some(t => t.metrics) ? h`<h3>ตัวเลขที่วัดได้</h3><div class="scroll"><table class="need"><thead><tr><th></th>${g.filter(t => t.metrics).map(t => h`<th>${testName(t)}</th>`)}</tr></thead><tbody>${METRICS.map(([n, f]) => h`<tr><td>${n}</td>${g.filter(t => t.metrics).map(t => h`<td>${f(t.metrics)}</td>`)}</tr>`)}</tbody></table></div>` : ''}</section>`
    : h`<section><div class="row sp"><b>${testName(g[0])}</b><span class="m">${new Date(g[0].created * 1000).toLocaleString('th-TH', { dateStyle: 'short', timeStyle: 'short' })}</span></div><p>${g[0].text}</p>${state(g[0])}${g[0].metrics ? h`<dl class="mx">${METRICS.map(([n, f]) => h`<div><dt>${n}</dt><dd>${f(g[0].metrics)}</dd></div>`)}</dl>` : ''}${notes(g[0])}<div class="row" style="margin-top:10px">${acts(g[0])}</div></section>`)
    : h`<section class="empty"><p>เสียงที่ลองสร้างจะอยู่ที่นี่ พร้อมเวลาและหน่วยความจำที่วัดได้จริง</p></section>`}`;
}
async function loadLab() { const d = await api('GET', '/lab'); setLab(d); if (page === 'lab') draw() }
function setLab(d) { L = { ...L, ...d }; B.engines = L.engines; if (!L.refs.some(r => r.id === lab.ref)) lab.ref = L.refs[0]?.id || ''; if (lab.runtime === 'mlx' && !L.status.mlx) lab.runtime = 'auto'; if (lab.quant !== 'auto' && !quants(lab.runtime).includes(lab.quant)) lab.quant = 'auto'; labLast = labKey() }
const labKey = () => JSON.stringify([L.status, L.tests]);
async function pollLab() { // อัปเดตเฉพาะส่วนที่เปลี่ยน ช่องพิมพ์ไม่ถูกวาดทับ
  if (!L || page !== 'lab' || !(L.status.task.busy || L.status.loaded || L.tests.some(t => ['queued', 'running'].includes(t.status)))) return;
  const was = labLast, ready = L.status.auto; setLab(await api('GET', '/lab'));
  if (was === labLast || page !== 'lab') return;
  if (!$('#labtests [data-sure]')) $('#labtests').innerHTML = vTests();
  if (!$('#labmodel [data-sure]')) $('#labmodel').innerHTML = vModel();
  if (String(ready) !== String(L.status.auto) && !document.activeElement?.matches?.('#view input,#view textarea,#view select')) draw();
}
const labDo = async (m, p, d) => { setLab(await api(m, '/lab' + p, d)); draw() };
act.labset = b => { lab[b.dataset.k] = b.dataset.v; if (!quants(lab.runtime).includes(lab.quant)) lab.quant = 'auto'; saveLab(); keepFocus(draw, `[data-act=labset][data-k="${b.dataset.k}"][data-v="${b.dataset.v}"]`) };
chg.labon = async i => { await labDo('PUT', '/enabled', { on: i.checked }); fixEngine() };
act.labprep = b => {
  const [rt, q] = b.dataset.v.split('.'), v = L.status.variants.find(x => x.runtime === rt && x.quant === q), s = L.status.sources.find(x => x.id === v.source);
  sheet(`เตรียม ${variantName(v)}`, h`<p>จะทำสิ่งเหล่านี้ใน Mac เครื่องนี้</p><ul>${L.status.env ? '' : h`<li>ติดตั้งตัวรันโมเดลแยกจากของแอป (ดาวน์โหลดจาก PyPI)</li>`}${s.ready ? '' : h`<li>ดาวน์โหลด MaKokTTS-v1 จาก Hugging Face ${mb(s.size)}</li>`}${rt === 'onnx' && q === 'fp32' ? '' : h`<li>แปลงเป็น ${QN[q]} ในเครื่อง</li>`}</ul><p class="m">หยุดกลางทางได้ และโหลดต่อจากเดิมได้</p>`, h`<button class="btn" data-act="close">ยังก่อน</button><button class="btn y" data-act="labprepgo" data-v="${b.dataset.v}">เริ่มเตรียม</button>`);
};
act.labprepgo = async b => { const [runtime, quant] = b.dataset.v.split('.'); await labDo('POST', '/setup', { runtime, quant }); act.close() };
act.labstop = () => labDo('POST', '/setup/cancel'); act.labunload = () => labDo('POST', '/unload');
act.labrm = async b => { if (sure(b)) await labDo('DELETE', '/models/' + b.dataset.v) };
act.labimport = () => sheet('นำเข้าโมเดลจากโฟลเดอร์', h`<p class="m">เลือกโฟลเดอร์ที่ดาวน์โหลดจาก pythainlp/MaKokTTS-v1 ไว้แล้ว ระบบจะตรวจทุกไฟล์ก่อนคัดลอก</p><label class="f">ที่อยู่โฟลเดอร์<input id="labpath" placeholder="/Users/ชื่อ/Downloads/MaKokTTS-v1"></label><button class="btn sm" style="margin-top:10px" data-act="labpick">เลือกโฟลเดอร์</button>`, h`<button class="btn y" data-act="labimportgo">นำเข้า</button>`);
act.labpick = async () => { const r = await api('POST', '/lab/pick-folder'); if (r.path) $('#labpath').value = r.path };
act.labimportgo = async () => { const path = $('#labpath').value.trim(); if (!path) return toast('ใส่ที่อยู่โฟลเดอร์ก่อน'); await labDo('POST', '/setup', { path }); act.close() };
// เสียงต้นแบบ
chg.labref = i => { lab.ref = i.value; saveLab() }; chg.labok = i => { lab.consent = i.checked; saveLab() };
const gotRef = async r => { Object.assign(lab, { ref: r.id, consent: false, ref_text: r.ref_text || '' }); if (r.ref_text) lab.consent = true; saveLab(); await loadLab(); toast('เพิ่มเสียงต้นแบบแล้ว') };
chg.labfile = async i => { toast('กำลังตรวจเสียง'); await gotRef(await api('PUT', '/lab/refs?name=' + encodeURIComponent(i.files[0].name.replace(/\.\w+$/, '')), i.files[0])) };
act.labsample = async b => { b.disabled = true; try { await gotRef(await api('POST', '/lab/refs/sample')) } finally { b.disabled = false } };
act.labdelref = async b => { if (sure(b)) await labDo('DELETE', '/refs/' + b.dataset.id) };
act.labplayref = b => new Audio('/api/lab/refs/' + b.dataset.id).play();
act.labrec = async () => {
  if (mr?.state === 'recording') return mr.stop();
  let s; try { s = await navigator.mediaDevices.getUserMedia({ audio: { echoCancellation: false, noiseSuppression: false } }) } catch { return toast('อนุญาตให้ใช้ไมค์ในเบราว์เซอร์ก่อน') }
  const parts = []; mr = new MediaRecorder(s); mr.ondataavailable = x => parts.push(x.data);
  mr.onstop = () => { s.getTracks().forEach(t => t.stop()); labRec = false; if (page === 'lab') draw(); guard(async () => gotRef(await api('PUT', '/lab/refs?name=' + encodeURIComponent('อัดเมื่อ ' + new Date().toLocaleTimeString('th-TH', { timeStyle: 'short' })), new Blob(parts, { type: mr.mimeType })))) };
  mr.start(); labRec = true; draw();
};
// ข้อความ
act.labemo = b => { const t = $('#labtext'), pre = t.value.slice(0, t.selectionStart).replace(/\s*\[\w+\]\s*$/, '').trimEnd(), head = (pre ? pre + ' ' : '') + `[${b.dataset.v}]`; t.value = lab.text = head + t.value.slice(t.selectionEnd).trimStart(); saveLab(); t.focus(); t.setSelectionRange(head.length, head.length) };
act.labscript = b => { lab.text = L.scripts[b.dataset.v].text; $('#labtext').value = lab.text; saveLab() };
// สร้างเสียง
const target = id => id === 'makok' ? { engine: id, runtime: lab.runtime, quant: lab.quant } : { engine: id, voice: lab.voices[id] || L.engines.find(x => x.id === id).voices[0].id };
const labSend = (targets, seed = 1, o = {}) => labDo('POST', '/tests', { text: lab.text, ref: lab.ref, ref_text: lab.ref_text, consent: lab.consent, seed, targets, ...o });
act.labgo = async b => { if (lab.engine === 'makok' && !L.status.enabled) return toast('เปิดใช้ MaKokTTS ก่อน'); b.disabled = true; try { await labSend([target(lab.engine)]); $('#labtests').scrollIntoView({ behavior: 'smooth' }) } finally { b.disabled = false } };
act.labcmp = () => {
  const mk = L.status.variants.filter(v => v.ready).map(v => [`makok.${v.runtime}.${v.quant}`, 'MaKokTTS ' + variantName(v), 'ทำในเครื่อง']), on = L.engines.filter(x => x.id !== 'makok' && x.ready).map(x => [x.id, x.name, 'ส่งข้อความนี้ออกไปที่บริการออนไลน์']);
  sheet('เปรียบเทียบด้วยข้อความเดียวกัน', h`<p>${lab.text || 'ยังไม่ได้ใส่ข้อความ'}</p>${[...mk, ...on].map(([v, n, d]) => h`<label class="tg"><span>${n}<small>${d}</small></span><input type="checkbox" role="switch" name="cmp" value="${v}" ${v.startsWith('makok') ? 'checked' : ''}></label>`)}${mk.length ? '' : h`<p class="m">ยังไม่มีรุ่นของ MaKokTTS ที่พร้อมใช้</p>`}`, h`<button class="btn y" data-act="labcmpgo">เริ่มเปรียบเทียบ</button>`);
};
act.labcmpgo = async () => { const v = $$('[name=cmp]:checked').map(i => i.value); if (v.length < 2) return toast('เลือกอย่างน้อย 2 แบบ'); await labSend(v.map(x => { const [e, runtime, quant] = x.split('.'); return e === 'makok' ? { engine: e, runtime, quant } : target(e) })); act.close(); $('#labtests').scrollIntoView() };
const tst = b => L.tests.find(t => t.id === b.dataset.id);
act.labcancel = b => labDo('POST', `/tests/${b.dataset.id}/cancel`);
act.labdel = async b => { if (sure(b)) { if (pl.id === b.dataset.id) pl.a.pause(); await labDo('DELETE', '/tests/' + b.dataset.id) } };
act.labagain = b => { const t = tst(b); return labDo('POST', '/tests', { text: t.text, ref: t.ref, ref_text: t.ref_text, consent: true, seed: 1 + Math.floor(Math.random() * 1e6), targets: [{ engine: t.engine, voice: t.voice, runtime: t.runtime, quant: t.quant }] }) };
act.labsave = b => { const t = tst(b); sheet('บันทึกเป็นเสียง', h`<p class="m">ใช้เสียงต้นแบบ รุ่นโมเดล และค่าสุ่มเดียวกับที่เพิ่งฟัง เลือกได้ในหน้าสร้าง</p><label class="f">ชื่อเสียง<input id="labpname" maxlength="30" value="เสียงของฉัน"></label><label class="f" style="margin-top:12px">อารมณ์เริ่มต้น<select id="labpemo">${Object.entries(B.emotions).map(([k, n]) => h`<option value="${k}">${n}</option>`)}</select></label>`, h`<button class="btn y" data-act="labsavego" data-id="${t.id}">บันทึกเสียง</button>`) };
act.labsavego = async b => { const t = tst(b); await labDo('POST', '/profiles', { name: $('#labpname').value, emotion: $('#labpemo').value, ref: t.ref, ref_text: t.ref_text, runtime: t.runtime, quant: t.quant, seed: t.seed, consent: true }); act.close(); toast('บันทึกแล้ว เลือกได้ที่ เสียงพูด ในหน้าสร้าง') };
act.labdelprof = async b => { if (sure(b)) { await labDo('DELETE', '/profiles/' + b.dataset.id); fixEngine() } };
act.labmake = () => { cfg.engine = 'makok'; if (!['ai', 'mix'].includes(cfg.voice)) cfg.voice = 'ai'; fixEngine(); tab = 'voice'; page = 'make'; draw(); scrollTo(0, 0) };
// เครื่องเล่น: Audio ตัวเดียว จึงเล่นต่อได้แม้รายการถูกวาดใหม่
const pl = { a: new Audio(), id: '' };
const showPl = () => { for (const w of $$('.wave')) { const me = w.dataset.id === pl.id; w.style.setProperty('--p', me && pl.a.duration ? pl.a.currentTime / pl.a.duration : 0); const b = $(`[data-act=labplay][data-id="${w.dataset.id}"]`); if (b) b.textContent = me && !pl.a.paused ? 'หยุด' : 'เล่น' } };
for (const t of ['play', 'pause', 'ended', 'timeupdate', 'seeked']) pl.a.addEventListener(t, showPl);
const openPl = id => { if (pl.id !== id) { pl.a.src = `/api/lab/tests/${id}/audio`; pl.id = id } };
act.labplay = b => { openPl(b.dataset.id); return pl.a.paused ? pl.a.play() : pl.a.pause() };
document.addEventListener('click', ev => { const w = ev.target.closest('.wave'); if (w && ev.detail) { const r = w.getBoundingClientRect(), q = (ev.clientX - r.left) / r.width, t = L.tests.find(x => x.id === w.dataset.id); openPl(t.id); pl.a.currentTime = q * t.metrics.audio_s; pl.a.play() } });
act.labseek = () => { };
// เสียงที่เลือกไว้อาจหายไป (ปิด MaKokTTS หรือลบเสียง) ให้กลับไปค่าที่ใช้ได้
function fixEngine() { if (!B.engines.some(x => x.id === cfg.engine)) cfg.engine = B.engines[0].id; const v = B.engines.find(x => x.id === cfg.engine).voices; if (!v.some(x => x.id === cfg.voice_name)) cfg.voice_name = v[0].id; save() }

// ---------- แผ่นซ้อน + อีเวนต์ ----------
function sheet(title, body, foot) { const d = $('#sheet'), y = d.open ? d.scrollTop : 0; d.innerHTML = h`<div class="sh"><h2>${title}</h2><button class="btn sm" data-act="close">ปิด</button></div><div class="sb2">${body}</div>${foot ? h`<div class="foot">${foot}</div>` : ''}`; if (!d.open) d.showModal(); d.scrollTop = y }
act.close = () => { if (mr?.state === 'recording') { mr.onstop = null; mr.stop(); mr.stream.getTracks().forEach(t => t.stop()) } $('#sheet').close(); $('#sheet').innerHTML = '' };
$('#sheet').addEventListener('cancel', ev => { ev.preventDefault(); act.close() });
const guard = async f => { try { await f() } catch (x) { toast(x.message); if (x.code === 401) boot() } };
document.addEventListener('click', ev => { const b = ev.target.closest('[data-act]'); if (b && !b.disabled) guard(() => act[b.dataset.act](b)) });
document.addEventListener('change', ev => { const i = ev.target; if (i.dataset.chg && (i.type !== 'file' || i.files.length)) guard(() => chg[i.dataset.chg](i)) });
document.addEventListener('keydown', ev => { if (ev.key === 'Enter' && ev.target.id === 'plink') guard(() => act.link($('[data-act=link]'))) });
let hlT, preT;
document.addEventListener('input', ev => {
  const i = ev.target, k = i.dataset.inp, r = i.dataset.rv;
  if (i.dataset.lab) { lab[i.dataset.lab] = i.value; return saveLab() }
  if (i.dataset.labv) { lab.voices[i.dataset.labv] = i.value; return saveLab() }
  if (r) { const p = r.split('.'); let o = rv.plan; while (p.length > 1) o = o[p.shift()]; o[p[0]] = p[0] === 'hashtags' ? i.value.split(/[\s,]+/).map(t => t.replace(/#/g, '')).filter(Boolean) : i.value; return }
  if (!k) return;
  if (k === 'q') { filter.q = i.value; const p = i.selectionStart; draw(); $('#q').focus(); $('#q').setSelectionRange(p, p); return }
  if (k === 'hl') { prod.highlights = i.value.split('\n').filter(x => x.trim()); clearTimeout(hlT); const p = prod; hlT = setTimeout(() => guard(() => api('PATCH', '/products/' + p.id, { highlights: p.highlights })), 500); return }
  cfg[k] = typeof B.defaults[k] === 'number' ? +i.value : i.value; save();
  const o = $(`[data-out="${k}"]`); if (o) o.textContent = cfg[k];
  if (k === 'length' || k === 'count') { clearTimeout(preT); preT = setTimeout(() => { const c = $('.cut i'); if (c) c.innerHTML = h`${cfg.count > 1 ? cfg.count + '×' : ''}${cfg.length}<small> วิ</small>` }, 0) }
  if (k === 'headline') { const x = $('.phone .hd'); if (x) x.textContent = cfg.headline || short(prod?.name) || 'พาดหัวของคลิป' }
});
for (const t of ['dragover', 'dragleave', 'drop']) document.addEventListener(t, ev => { if (!ev.dataTransfer?.types.includes('Files')) return; ev.preventDefault(); $('#drop')?.classList.toggle('on', t === 'dragover'); if (t === 'drop' && page === 'make') addFiles([...ev.dataTransfer.files]) });

let last = '';
async function refresh() {
  [jobs, clips] = await Promise.all([api('GET', '/jobs'), api('GET', '/clips')]);
  const now = JSON.stringify([jobs.map(j => [j.id, j.status, j.step, j.progress, j.notes]), clips.length]);
  if (now !== last) { last = now; const f = document.activeElement?.matches?.('#view input,#view textarea,#view select'); if (page === 'jobs' || page === 'clips' && !f) { if (!$('[data-sure]')) draw() } else navOnly() }
}
function navOnly() { const live = jobs.filter(j => ['queued', 'running', 'review', 'record'].includes(j.status)).length, un = clips.filter(c => !c.posted).length; for (const [k, c] of [['jobs', live], ['clips', un]]) { const b = $(`#nav [data-v=${k}]`); if (!b) return; b.querySelector('em')?.remove(); if (c) { const m = document.createElement('em'); m.textContent = c; b.append(m) } } }
async function boot() {
  try {
    B = await api('GET', '/boot'); media = await api('GET', '/media');
    cfg = { ...B.defaults, ...store.get('cfg', {}) }; cfg.media = (cfg.media || []).filter(m => media.some(x => x.id === m.id)); fixEngine(); prod = B.products.find(p => p.id === cfg.product_id) || null;
    await refresh(); draw();
  } catch (x) { $('#view').innerHTML = h`<section class="empty"><h2>ยังเข้าไม่ได้</h2><p>${x.message}</p><button class="btn" data-act="again">ลองใหม่</button></section>` }
}
act.again = boot;
boot(); setInterval(() => { if (B && !document.hidden) { refresh().catch(() => { }); pollLab().catch(() => { }) } }, 1500);
