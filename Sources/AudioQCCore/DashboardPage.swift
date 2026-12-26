import Foundation

/// Interface web do AudioQC (painel do celular e telas completas no computador):
/// HTML + CSS + JS num arquivo só, sem nada da internet.
/// Os dados entram sempre via textContent (nunca HTML), então nomes de canal não viram código.
public enum DashboardPage {
    public static let locked = #"""
    <!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <title>AudioQC</title><style>body{font:16px -apple-system,system-ui,sans-serif;background:#111418;color:#e8eaed;display:grid;place-items:center;min-height:100vh;margin:0;padding:24px;text-align:center}</style></head>
    <body><div><h2>AudioQC — painel</h2><p>Abra o painel pelo QR code ou link que aparece no AudioQC do computador<br>(botão 📱 Celular). O link já leva o código de acesso.</p></div></body></html>
    """#

    public static let html = #"""
    <!doctype html>
    <html lang="pt-BR">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
    <meta name="theme-color" content="#111418">
    <meta name="apple-mobile-web-app-capable" content="yes">
    <meta name="mobile-web-app-capable" content="yes">
    <title>AudioQC</title>
    <style>
      :root{--bg:#111418;--card:#1b2027;--line:#2a313a;--text:#e8eaed;--dim:#9aa3ad;--ok:#34c759;--warn:#ff9f0a;--crit:#ff453a;--acc:#0a84ff}
      *{box-sizing:border-box}
      body{margin:0;background:var(--bg);color:var(--text);font:16px/1.4 -apple-system,system-ui,"Segoe UI",Roboto,sans-serif;padding:max(10px,env(safe-area-inset-top)) 12px 24px}
      main{max-width:760px;margin:0 auto;display:grid;gap:12px}
      @media (min-width:1000px){main{max-width:1100px}}
      .card{background:var(--card);border:1px solid var(--line);border-radius:14px;padding:14px}
      #status{display:flex;gap:14px;align-items:center}
      #dot{width:34px;height:34px;border-radius:50%;flex:none;background:var(--dim)}
      #headline{font-size:1.25rem;font-weight:700}
      #volume{color:var(--dim);margin-top:2px}
      .row{display:grid;grid-template-columns:repeat(5,1fr);gap:8px;text-align:center}
      .k{font-size:.72rem;color:var(--dim);text-transform:uppercase;letter-spacing:.04em}
      .v{font-size:1.35rem;font-weight:700;font-variant-numeric:tabular-nums}
      .bar{height:10px;border-radius:6px;background:var(--line);position:relative;overflow:hidden;margin-top:10px}
      .bar>i{position:absolute;left:0;top:0;bottom:0;border-radius:6px}
      .bar>b{position:absolute;top:-2px;bottom:-2px;width:2px;background:var(--text)}
      h2{font-size:.85rem;color:var(--dim);margin:0 0 8px;text-transform:uppercase;letter-spacing:.05em}
      ol{margin:0;padding-left:1.3em;display:grid;gap:12px}
      .p{font-weight:700}
      .check{color:var(--ok);font-size:.9rem}
      .mix{background:#0a84ff1f;border-radius:8px;padding:6px 8px;margin-top:6px;font-size:.92rem}
      .now{color:var(--dim);font-size:.85rem;margin-top:4px}
      .ch{display:grid;grid-template-columns:2.6em 7em 1fr auto;gap:8px;align-items:center;padding:4px 0;border-bottom:1px solid var(--line);cursor:pointer}
      .ch:last-child{border:0}
      .ch.sel{background:#0a84ff26;border-radius:8px}
      .cn{font-weight:700;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
      .cs{grid-column:2/5;color:var(--dim);font-size:.8rem}
      .m{height:8px;border-radius:4px;background:var(--line);position:relative;overflow:hidden}
      .m>i{position:absolute;left:0;top:0;bottom:0}
      .m>b{position:absolute;top:0;bottom:0;width:2px}
      .gr{font-size:.8rem;font-variant-numeric:tabular-nums}
      .badge{font-size:.65rem;background:var(--acc);color:#fff;border-radius:4px;padding:1px 4px;margin-left:4px;vertical-align:middle}
      .det{grid-column:1/5;background:#ffffff0d;border-radius:8px;padding:8px;margin:4px 0;font-size:.85rem}
      .det h3{font-size:.75rem;color:var(--dim);margin:6px 0 4px;text-transform:uppercase}
      .det .tip{margin:4px 0}
      #offline{display:none;background:var(--crit);color:#fff;border-radius:10px;padding:10px;font-weight:700;text-align:center}
      footer{color:var(--dim);font-size:.8rem;text-align:center}
      #tabs{position:sticky;top:0;z-index:5;display:flex;gap:6px;overflow-x:auto;background:var(--bg);padding:4px 0;scrollbar-width:none}
      #tabs::-webkit-scrollbar{display:none}
      #tabs button{flex:1 0 auto;background:var(--card);color:var(--text);border:1px solid var(--line);border-radius:10px;padding:10px 12px;font:600 .95rem system-ui;cursor:pointer;white-space:nowrap}
      #tabs button.on{background:var(--acc);border-color:var(--acc);color:#fff}
      .cnt{display:inline-block;min-width:1.4em;border-radius:9px;padding:0 5px;margin-left:4px;font-size:.8rem;background:var(--line)}
      .cnt.crit{background:var(--crit);color:#fff}.cnt.warn{background:var(--warn);color:#000}
      .issue{border-left:8px solid var(--warn);background:var(--card);border-radius:12px;padding:14px;display:grid;gap:6px;margin-bottom:10px}
      .issue.critical{border-left-color:var(--crit)}
      .issue .ich{font-size:1.45rem;font-weight:800}
      .issue .it{font-size:1.2rem;font-weight:700}
      .issue.critical .it{color:var(--crit)}.issue.warning .it{color:var(--warn)}
      .issue .ia{font-size:1.05rem}
      .issue .im{background:#0a84ff1f;border-radius:8px;padding:6px 8px;font-size:.95rem}
      .issue .is{color:var(--dim);font-size:.85rem}
      .allok{text-align:center;padding:28px 10px;font-size:1.3rem;font-weight:700;color:var(--ok)}
      .flash{animation:flash 1s ease-in-out 4}
      @keyframes flash{50%{background:#ff453a55}}
      canvas{width:100%;display:block;border-radius:10px;background:#0d1014}
      .grid2{display:grid;grid-template-columns:repeat(3,1fr);gap:8px}
      @media (min-width:700px){.grid2{grid-template-columns:repeat(6,1fr)}}
      .stat{background:#ffffff08;border-radius:10px;padding:8px;text-align:center}
      .f{border-left:4px solid var(--line);padding:6px 10px;margin:8px 0}
      .f.critical{border-left-color:var(--crit)}.f.warning{border-left-color:var(--warn)}.f.info{border-left-color:var(--acc)}.f.ok{border-left-color:var(--ok)}
      .ft{font-weight:700}.fd{color:var(--dim);font-size:.88rem}.fs{font-size:.9rem;margin-top:2px}
      .lst div{font-size:.85rem;color:var(--dim);font-variant-numeric:tabular-nums;padding:2px 0}
      .rr{display:grid;grid-template-columns:1fr 4.2em;gap:6px;align-items:center;margin:8px 0}
      .rb{grid-column:1/3;height:8px;background:var(--line);border-radius:4px;position:relative}
      .rb>i{position:absolute;top:0;bottom:0;border-radius:4px}
      .rb>b{position:absolute;top:-3px;bottom:-3px;width:2px;left:50%;background:var(--dim)}
      .rf{grid-column:1/3;color:var(--dim);font-size:.82rem}
      .sb{position:relative;height:12px;background:var(--line);border-radius:6px;margin-top:4px}
      .sb>i{position:absolute;left:0;top:0;bottom:0;border-radius:6px;background:var(--acc)}
      .sb>b{position:absolute;top:-4px;width:10px;height:20px;margin-left:-5px;color:var(--text);font-size:12px;line-height:20px;text-align:center}
      .num{font-variant-numeric:tabular-nums}
      [data-tab]{display:none}
      [hidden]{display:none!important}
      body[data-on="resumo"] [data-tab~="resumo"],body[data-on="problemas"] [data-tab~="problemas"],body[data-on="canais"] [data-tab~="canais"],
      body[data-on="rta"] [data-tab~="rta"],body[data-on="tecnico"] [data-tab~="tecnico"],body[data-on="referencia"] [data-tab~="referencia"],
      body[data-on="instrumentos"] [data-tab~="instrumentos"]{display:block}
      @media (max-width:420px){.row{grid-template-columns:repeat(3,1fr)}.hide-s{display:none}}
    </style>
    </head>
    <body data-on="resumo">
    <main>
      <div id="offline">Sem conexão com o computador do AudioQC</div>
      <nav id="tabs">
        <button data-t="resumo">Resumo</button>
        <button data-t="problemas">Problemas<span class="cnt" id="nIss">0</span></button>
        <button data-t="canais">Canais</button>
        <button data-t="rta">RTA</button>
        <button data-t="tecnico">Técnico</button>
        <button data-t="referencia">Referência</button>
        <button data-t="instrumentos">Instrumentos</button>
      </nav>
      <section class="card" data-tab="resumo problemas canais rta tecnico referencia instrumentos">
        <div id="status"><div id="dot"></div><div><div id="headline">Conectando…</div><div id="volume"></div></div></div>
      </section>

      <section class="card" data-tab="resumo">
        <div class="row">
          <div><div class="k">Agora (S)</div><div class="v" id="s">—</div></div>
          <div><div class="k">Alvo</div><div class="v" id="t">—</div></div>
          <div><div class="k">Integrado</div><div class="v" id="i">—</div></div>
          <div class="hide-s"><div class="k">Pico (TP)</div><div class="v" id="tp">—</div></div>
          <div class="hide-s"><div class="k">LRA</div><div class="v" id="lra">—</div></div>
        </div>
        <div class="bar" id="vbar"><i id="vfill"></i><b id="vtarget"></b></div>
      </section>
      <section class="card" data-tab="resumo"><h2>Volume — últimos 60 s</h2><canvas id="hist" height="140"></canvas></section>
      <section id="issuesBox" data-tab="problemas"></section>
      <section class="card" id="stepsCard" data-tab="resumo" hidden><h2>Faça agora</h2><ol id="steps"></ol><div class="now" id="fine"></div></section>
      <section class="card" id="mixCard" data-tab="canais" hidden><h2 id="mixTitle">Mesa</h2><div id="channels"></div><div class="now" id="main"></div></section>
      <section class="card" id="noMix" data-tab="canais">A mesa não está conectada no AudioQC (aba Mesa no computador).</section>

      <section class="card" data-tab="rta">
        <h2>RTA 1/3 de oitava</h2>
        <canvas id="rta" height="300"></canvas>
        <div class="now" id="rtaInfo"></div>
        <div class="now">Barras = agora · linhas = média (azul L, vermelho R) · ▲▼ = onde a dica pede para subir/cortar · fundo = bandas da sua mesa.</div>
      </section>

      <section class="card" data-tab="tecnico">
        <h2>Medições</h2>
        <div class="grid2" id="stats"></div>
      </section>
      <section class="card" data-tab="tecnico"><h2>Achados</h2><div id="findings"></div></section>
      <section class="card" data-tab="tecnico"><h2>Alertas recentes</h2><div class="lst" id="alerts"></div></section>

      <section class="card" data-tab="referencia"><h2 id="refTitle">Referência</h2><div id="refBox"></div></section>
      <section class="card" data-tab="instrumentos"><h2 id="stTitle">Instrumentos</h2><div id="stBox"></div></section>

      <footer id="foot">AudioQC · painel só de leitura</footer>
    </main>
    <script>
    "use strict";
    const key = new URLSearchParams(location.search).get("k") || "";
    const $ = id => document.getElementById(id);
    const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; };
    const fmt = v => (v == null ? "—" : (Math.round(v * 10) / 10).toFixed(1).replace("-", "−"));
    const sgn = v => (v == null ? "—" : (v > 0 ? "+" : v < 0 ? "−" : "") + Math.abs(Math.round(v * 10) / 10).toFixed(1));
    const color = s => ({ok:"var(--ok)",info:"var(--ok)",warning:"var(--warn)",critical:"var(--crit)"})[s] || "var(--dim)";
    const css = n => getComputedStyle(document.documentElement).getPropertyValue(n).trim();
    let lastOk = 0, last = null;

    // ---------- abas (#resumo, #problemas, … dá para salvar o link já na aba certa) ----------
    const tabs = ["resumo", "problemas", "canais", "rta", "tecnico", "referencia", "instrumentos"];
    function setTab(t) {
      if (!tabs.includes(t)) t = "resumo";
      document.body.dataset.on = t;
      for (const b of document.querySelectorAll("#tabs button")) {
        b.classList.toggle("on", b.dataset.t === t);
        if (b.dataset.t === t) b.scrollIntoView({block: "nearest", inline: "nearest"});
      }
      try { localStorage.setItem("aqc-tab", t); } catch (e) {}
      if (location.hash !== "#" + t) history.replaceState(null, "", location.pathname + location.search + "#" + t);
      if (last) render(last);
    }
    for (const b of document.querySelectorAll("#tabs button")) b.onclick = () => setTab(b.dataset.t);
    window.addEventListener("hashchange", () => setTab(location.hash.slice(1)));
    const open = new Set();
    let lastSel = null;
    const seenIssues = new Set();
    let firstIssues = true;
    const ago = s => s == null ? "" : s < 60 ? "há " + Math.round(s) + " s" : "há " + Math.round(s / 60) + " min";

    // ---------- desenho ----------
    function canvasCtx(c) {
      const dpr = window.devicePixelRatio || 1, w = c.clientWidth, h = c.height / (c._dpr || 1);
      if (!c._h) c._h = c.height;
      const H = c._h;
      if (c.width !== Math.round(w * dpr) || c._dpr !== dpr) { c.width = Math.round(w * dpr); c.height = Math.round(H * dpr); c._dpr = dpr; c.style.height = H + "px"; }
      const g = c.getContext("2d"); g.setTransform(dpr, 0, 0, dpr, 0, 0); g.clearRect(0, 0, w, H);
      return [g, w, H];
    }
    const xHz = (hz, w) => Math.max(0, Math.min(w, (Math.log10(hz) - Math.log10(20)) / (Math.log10(20000) - Math.log10(20)) * w));

    function drawRTA(d) {
      const c = $("rta"); if (!c.offsetParent) return;
      const [g, w, H] = canvasCtx(c);
      const n0 = d.bandsHz.length, bw0 = n0 ? w / n0 : 1;
      const xBand = hz => n0 ? Math.max(0, Math.min(w, (3 * Math.log2(hz / d.bandsHz[0]) + .5) * bw0)) : xHz(hz, w);
      // 1º passo: posição dos rótulos das dicas (linhas diferentes quando ficariam um em cima do outro)
      g.font = "bold 12px system-ui";
      const placed = [];
      const labels = d.hints.map(h => {
        const x0 = xBand(Math.max(20, h.lowHz)), x1 = xBand(Math.min(20000, h.highHz));
        const cx = h.kind === "hpf" ? xBand(h.centerHz) : (x0 + x1) / 2;
        const cut = h.kind !== "boost";
        const txt = h.kind === "hpf" ? "◀ HPF " + Math.round(h.centerHz) + " Hz" : (cut ? "▼ −" : "▲ +") + Math.abs(Math.round(h.gainDB)) + " dB";
        const lx = Math.min(Math.max(cx, 40), w - 40), half = g.measureText(txt).width / 2 + 6;
        let row = 0;
        while (placed.some(p => p.row === row && Math.abs(p.x - lx) < p.half + half)) row++;
        placed.push({x: lx, half, row});
        return {h, x0, x1, cut, txt, lx, row};
      });
      const rows = labels.reduce((m, l) => Math.max(m, l.row + 1), 1);
      const top = 40 + (rows - 1) * 26, bot = H - 18, yDb = db => top + (1 - (Math.max(-90, Math.min(0, db)) + 90) / 90) * (bot - top);
      g.font = "10px system-ui";
      // bandas da mesa ao fundo
      d.zones.forEach((z, k) => {
        const x0 = xBand(Math.max(20, z.lowHz)), x1 = xBand(Math.min(20000, z.highHz));
        if (k % 2 === 0) { g.fillStyle = "#ffffff08"; g.fillRect(x0, 0, x1 - x0, H); }
        g.fillStyle = css("--dim"); g.textAlign = "center"; g.fillText(z.name, (x0 + x1) / 2, 11);
      });
      g.strokeStyle = "#ffffff10"; g.lineWidth = 1;
      for (let db = -80; db < 0; db += 10) { const y = yDb(db); g.beginPath(); g.moveTo(0, y); g.lineTo(w, y); g.stroke(); }
      const n = d.bandsHz.length; if (!n) { g.fillStyle = css("--dim"); g.textAlign = "center"; g.fillText("Sem espectro ainda", w / 2, H / 2); return; }
      const bw = w / n;
      for (let i = 0; i < n; i++) {
        const y = yDb(d.rta[i]); g.fillStyle = "#0a84ff8c"; g.fillRect(i * bw + 1, y, bw - 2, bot - y);
      }
      const line = (vals, col) => { g.strokeStyle = col; g.lineWidth = 1.5; g.beginPath();
        vals.forEach((v, i) => { const x = (i + .5) * bw, y = yDb(v); i ? g.lineTo(x, y) : g.moveTo(x, y); }); g.stroke(); };
      line(d.ltasLeft, "#4ea1ff"); line(d.ltasRight, "#ff6b6b");
      // setas das dicas
      for (const l of labels) {
        const col = l.cut ? css("--crit") : css("--ok");
        g.fillStyle = l.cut ? "#ff453a22" : "#34c75922"; g.fillRect(l.x0, top - 22 - (rows - 1) * 26, Math.max(6, l.x1 - l.x0), bot - top + 22 + (rows - 1) * 26);
        g.fillStyle = col; g.textAlign = "center"; g.font = "bold 12px system-ui";
        const ly = 32 + l.row * 26;
        g.fillText(l.txt, l.lx, ly);
        if (l.h.band) { g.font = "10px system-ui"; g.fillText(l.h.band, l.lx, ly + 12); }
      }
      g.fillStyle = css("--dim"); g.font = "10px system-ui"; g.textAlign = "center";
      for (const [hz, lab] of [[31.5, "31"], [100, "100"], [1000, "1k"], [10000, "10k"]]) {
        const i = d.bandsHz.indexOf(hz); if (i >= 0) g.fillText(lab, (i + .5) * bw, H - 4);
      }
    }

    function drawHistory(d, target) {
      const c = $("hist"); if (!c.offsetParent) return;
      const [g, w, H] = canvasCtx(c);
      const y = v => 6 + (1 - (Math.max(-40, Math.min(-5, v)) + 40) / 35) * (H - 18);
      g.strokeStyle = "#34c75999"; g.setLineDash([5, 4]); g.beginPath(); g.moveTo(0, y(target)); g.lineTo(w, y(target)); g.stroke(); g.setLineDash([]);
      g.fillStyle = css("--dim"); g.font = "10px system-ui"; g.fillText("alvo " + Math.round(target), 4, y(target) - 4);
      const pts = d.history.filter(p => p[2] > -60 && p[1] > -70); if (pts.length < 2) return;
      const x = t => (t + 60) / 60 * w;
      const line = (idx, col, wd) => { g.strokeStyle = col; g.lineWidth = wd; g.beginPath();
        pts.forEach((p, i) => { const X = x(p[0]), Y = y(p[idx]); i ? g.lineTo(X, Y) : g.moveTo(X, Y); }); g.stroke(); };
      line(1, "#4ea1ff66", 1); line(2, "#4ea1ff", 2.2);
      g.fillStyle = css("--dim"); g.fillText("−60 s", 4, H - 4); g.textAlign = "right"; g.fillText("agora", w - 4, H - 4); g.textAlign = "left";
    }

    // ---------- telas ----------
    function renderTech(d, D) {
      const box = $("stats"); box.replaceChildren();
      const add = (k, v, warn) => { const s = el("div", "stat"); s.append(el("div", "k", k)); const vv = el("div", "v num", v); if (warn) vv.style.color = "var(--crit)"; s.append(vv); box.append(s); };
      add("Momentâneo", fmt(d.momentaryLUFS)); add("Agora (S)", fmt(d.shortTermLUFS)); add("Integrado", fmt(d.integratedLUFS));
      add("Pico (TP)", fmt(d.truePeakDBTP), d.truePeakDBTP != null && d.truePeakDBTP > -1); add("LRA", fmt(d.lraLU)); add("PLR", fmt(D.plrDB));
      add("Correlação", D.correlation == null ? "—" : D.correlation.toFixed(2), D.correlation != null && D.correlation < 0);
      add("Balanço L/R", sgn(D.balanceDB)); add("Piso ruído", fmt(D.noiseFloorDBFS)); add("Clipping", String(D.clipEvents), D.clipEvents > 0);
      add("Banda", D.bandwidthKHz == null ? "—" : fmt(D.bandwidthKHz) + " k"); add("Medido", Math.round(D.elapsedSeconds) + " s");
      const fb = $("findings"); fb.replaceChildren();
      if (!D.findings.length) fb.append(el("div", "now", "Nada encontrado ainda."));
      for (const f of D.findings) {
        const x = el("div", "f " + f.severity);
        x.append(el("div", "ft", f.title)); if (f.detail) x.append(el("div", "fd", f.detail)); if (f.suggestion) x.append(el("div", "fs", "→ " + f.suggestion));
        fb.append(x);
      }
      const ab = $("alerts"); ab.replaceChildren();
      if (!D.alerts.length) ab.append(el("div", null, "Nenhum alerta."));
      for (const a of D.alerts) ab.append(el("div", null, a));
    }

    function renderRef(D) {
      const box = $("refBox"); box.replaceChildren();
      if (!D.reference) { $("refTitle").textContent = "Referência"; box.append(el("div", "now", "Sem referência (ou ainda medindo). No computador: Referência → Salvar som atual, carregar arquivo ou link.")); return; }
      $("refTitle").textContent = "Agora × " + D.reference.name;
      for (const r of D.reference.deltas) {
        const row = el("div", "rr");
        row.append(el("div", null, r.label));
        const col = Math.abs(r.deltaDB) < 3 ? "var(--ok)" : Math.abs(r.deltaDB) < 5 ? "var(--warn)" : "var(--crit)";
        const v = el("div", "num", sgn(r.deltaDB) + " dB"); v.style.color = col; v.style.textAlign = "right"; row.append(v);
        const bar = el("div", "rb"), fill = el("i"), mid = el("b");
        const w = Math.min(12, Math.abs(r.deltaDB)) / 12 * 50;
        fill.style.background = col; fill.style.width = w + "%"; fill.style.left = (r.deltaDB >= 0 ? 50 : 50 - w) + "%";
        bar.append(fill, mid); row.append(bar);
        if (r.fix) row.append(el("div", "rf", "→ " + r.fix));
        box.append(row);
      }
      box.append(el("div", "now", "Barra para a direita = mais forte que na referência. Até ±3 dB é normal."));
    }

    function renderStems(D) {
      const box = $("stBox"); box.replaceChildren();
      const st = D.stems;
      if (!st) { $("stTitle").textContent = "Instrumentos"; box.append(el("div", "now", "No computador: aba Instrumentos → Analisar instrumentos (separa voz, bateria, baixo… e mede cada um).")); return; }
      $("stTitle").textContent = "Instrumentos · " + ago(st.ageSeconds) + " · " + Math.round(st.seconds) + " s";
      const pos = v => Math.max(0, Math.min(100, (v + 24) / 24 * 100));
      for (const it of st.items) {
        const row = el("div", "rr");
        row.append(el("div", null, it.label + (it.activity < 0.2 ? " (quase não toca)" : "")));
        const d = it.relativeLU != null && it.refLU != null ? it.relativeLU - it.refLU : null;
        const col = d == null ? "var(--acc)" : Math.abs(d) < 2.5 ? "var(--ok)" : Math.abs(d) < 4 ? "var(--warn)" : "var(--crit)";
        const v = el("div", "num", it.relativeLU == null ? "—" : fmt(it.relativeLU) + " dB"); v.style.textAlign = "right"; row.append(v);
        const bar = el("div", "sb"), fill = el("i");
        fill.style.width = (it.relativeLU == null ? 0 : pos(it.relativeLU)) + "%"; fill.style.background = col; bar.append(fill);
        if (it.refLU != null) { const m = el("b", null, "◆"); m.style.left = pos(it.refLU) + "%"; bar.append(m); }
        row.append(bar);
        const extra = [it.channel ? "→ " + it.channel : null, d != null ? sgn(d) + " dB vs referência" : null].filter(Boolean).join(" · ");
        if (extra) row.append(el("div", "rf", extra));
        box.append(row);
      }
      if (st.vocalToAccompanimentLU != null) box.append(el("div", "now", "Voz em relação à banda: " + sgn(st.vocalToAccompanimentLU) + " dB" + (st.vocalToAccompanimentLU < -3 ? " (voz enterrada)" : "")));
      box.append(el("div", "now", "Barra = quanto o instrumento sozinho soa perto da mix inteira. ◆ = nível na referência."));
    }

    function render(d) {
      last = d;
      $("dot").style.background = d.running ? color(d.status) : "var(--dim)";
      $("dot").style.boxShadow = d.running ? "0 0 16px " + color(d.status) : "none";
      $("headline").textContent = d.headline;
      $("volume").textContent = d.volumeText || (d.running ? "" : "Inicie a medição no AudioQC do computador");
      $("s").textContent = fmt(d.shortTermLUFS);
      $("t").textContent = fmt(d.targetLUFS);
      $("i").textContent = fmt(d.integratedLUFS);
      $("tp").textContent = fmt(d.truePeakDBTP);
      $("tp").style.color = d.truePeakDBTP != null && d.truePeakDBTP > -1 ? "var(--crit)" : "";
      $("lra").textContent = fmt(d.lraLU);
      const pos = v => Math.max(0, Math.min(100, (v + 40) / 34 * 100));
      const s = d.shortTermLUFS;
      $("vfill").style.width = (s == null ? 0 : pos(s)) + "%";
      $("vfill").style.background = s == null ? "var(--line)" : Math.abs(s - d.targetLUFS) <= 2.5 ? "var(--ok)" : "var(--warn)";
      $("vtarget").style.left = pos(d.targetLUFS) + "%";

      const ol = $("steps"); ol.replaceChildren();
      for (const st of d.steps) {
        const li = el("li");
        const p = el("div", "p", st.problem); p.style.color = color(st.severity); li.append(p);
        li.append(el("div", null, st.action));
        for (const m of st.mixer) li.append(el("div", m.startsWith("Na mesa agora") ? "now" : "mix", m));
        if (st.check) li.append(el("div", "check", "✓ " + st.check));
        ol.append(li);
      }
      $("stepsCard").hidden = d.steps.length === 0 && d.fine.length === 0;
      $("fine").textContent = d.fine.length ? "Não mexa: " + d.fine.join(" · ") : "";

      // canais
      $("mixCard").hidden = !d.mixerConnected; $("noMix").hidden = d.mixerConnected;
      $("mixTitle").textContent = (d.mixerName || "Mesa") + " — canais";
      const box = $("channels"); box.replaceChildren();
      const mpos = db => Math.max(0, Math.min(100, (db + 60) / 60 * 100));
      if (d.selectedChannel != null && d.selectedChannel !== lastSel) {
        if (lastSel != null) open.delete(lastSel);
        open.add(d.selectedChannel); lastSel = d.selectedChannel;
      }
      const emoji = {"Voz":"🎤","Baixo":"🎸","Bateria":"🥁","Teclado":"🎹","Violão":"🪕","Guitarra":"🎸","Playback/PC":"💻"};
      for (const c of [...d.channels].sort((a, b) => (b.selected - a.selected))) {
        const row = el("div", "ch" + (c.selected ? " sel" : ""));
        row.append(el("div", "k", (emoji[c.role] || "") + " " + (c.short || c.number)));
        const n = el("div", "cn", c.name + (c.muted ? " (mute)" : "")); if (c.muted) n.style.color = "var(--dim)";
        if (c.selected) n.append(el("span", "badge", "SEL"));
        row.append(n);
        const m = el("div", "m"), fill = el("i"), peak = el("b");
        fill.style.width = mpos(c.meterDB) + "%";
        fill.style.background = c.meterDB > -3 ? "var(--crit)" : c.meterDB > -12 ? "var(--warn)" : "var(--ok)";
        peak.style.left = mpos(c.peakDB) + "%"; peak.style.background = c.peakDB > -1 ? "var(--crit)" : "var(--text)";
        m.append(fill, peak); row.append(m);
        const gr = el("div", "gr", c.compGRDB != null && c.compGRDB >= 0.5 ? "comp −" + Math.round(c.compGRDB) : "");
        if (c.compGRDB > 12) gr.style.color = "var(--crit)";
        row.append(gr);
        row.append(el("div", "cs", c.summary));
        if (open.has(c.number)) {
          const det = el("div", "det");
          det.append(el("h3", null, (c.role || "Canal") + " — o que está ativo"));
          for (const l of c.details) det.append(el("div", null, l));
          det.append(el("h3", null, "Dicas"));
          for (const t of c.tips) det.append(el("div", "tip", "💡 " + t));
          row.append(det);
        }
        row.onclick = () => { open.has(c.number) ? open.delete(c.number) : open.add(c.number); render(d); };
        box.append(row);
      }
      $("main").textContent = d.mainSummary ? "MAIN LR: " + d.mainSummary : "";

      // problemas
      const iss = d.issues || [];
      const nCrit = iss.filter(i => i.severity === "critical").length;
      const cnt = $("nIss");
      cnt.textContent = String(iss.length);
      cnt.className = "cnt" + (nCrit ? " crit" : iss.length ? " warn" : "");
      const ib = $("issuesBox"); ib.replaceChildren();
      if (!d.mixerConnected) ib.append(el("div", "card now", "A mesa não está conectada no AudioQC (aba Mesa no computador)."));
      else if (iss.length === 0) ib.append(el("div", "card allok", "✓ Nenhum canal com problema"));
      let newCritical = false;
      for (const i of iss) {
        const card = el("div", "issue " + i.severity);
        card.append(el("div", "ich", i.emoji + " " + i.channel));
        card.append(el("div", "it", i.title));
        card.append(el("div", "ia", i.action));
        if (i.mixer) card.append(el("div", "im", i.mixer));
        card.append(el("div", "is", (i.severity === "critical" ? "Crítico" : "Atenção") + " · " + ago(i.sinceSeconds)));
        if (!seenIssues.has(i.id)) {
          seenIssues.add(i.id);
          if (!firstIssues) { card.classList.add("flash"); if (i.severity === "critical") newCritical = true; }
        }
        ib.append(card);
      }
      for (const id of [...seenIssues]) if (!iss.some(i => i.id === id)) seenIssues.delete(id);
      if (newCritical && navigator.vibrate) navigator.vibrate([250, 120, 250]);
      firstIssues = false;

      // telas completas (se o computador mandou)
      const D = d.detail;
      for (const t of ["rta", "tecnico", "referencia", "instrumentos"]) document.querySelector('#tabs button[data-t="' + t + '"]').hidden = !D;
      if (D) {
        drawHistory(D, d.targetLUFS);
        drawRTA(D);
        const info = [D.tiltDBPerOctave != null ? "inclinação " + sgn(D.tiltDBPerOctave) + " dB/oit" : null,
                      D.bandwidthKHz != null ? "banda " + fmt(D.bandwidthKHz) + " kHz" : null,
                      D.humHz ? "zumbido " + Math.round(D.humHz) + " Hz" : null].filter(Boolean).join(" · ");
        $("rtaInfo").textContent = info;
        renderTech(d, D); renderRef(D); renderStems(D);
      }
      $("foot").textContent = "AudioQC · " + (d.source || "") + " · painel só de leitura";
    }

    async function tick() {
      try {
        const r = await fetch("/api/status?k=" + encodeURIComponent(key), {cache: "no-store"});
        if (!r.ok) throw new Error(r.status);
        render(await r.json());
        lastOk = Date.now();
      } catch (e) { /* tenta de novo no próximo ciclo */ }
      $("offline").style.display = Date.now() - lastOk > 4000 ? "block" : "none";
    }
    setTab(location.hash.slice(1) || (() => { try { return localStorage.getItem("aqc-tab"); } catch (e) { return null; } })() || "resumo");
    window.addEventListener("resize", () => last && render(last));
    tick();
    setInterval(tick, 1000);
    </script>
    </body>
    </html>
    """#
}
