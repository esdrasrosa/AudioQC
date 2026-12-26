import Foundation

/// Página do painel no celular (HTML + CSS + JS num arquivo só, sem nada da internet).
/// Os dados entram sempre via textContent (nunca innerHTML), então nomes de canal não viram código.
public enum DashboardPage {
    public static let locked = #"""
    <!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <title>AudioQC</title><style>body{font:16px -apple-system,system-ui,sans-serif;background:#111418;color:#e8eaed;display:grid;place-items:center;min-height:100vh;margin:0;padding:24px;text-align:center}</style></head>
    <body><div><h2>AudioQC — painel</h2><p>Abra o painel pelo QR code ou link que aparece no AudioQC do computador<br>(Preferências → Celular). O link já leva o código de acesso.</p></div></body></html>
    """#

    public static let html = #"""
    <!doctype html>
    <html lang="pt-BR">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
    <meta name="theme-color" content="#111418">
    <meta name="apple-mobile-web-app-capable" content="yes">
    <title>AudioQC — painel</title>
    <style>
      :root{--bg:#111418;--card:#1b2027;--line:#2a313a;--text:#e8eaed;--dim:#9aa3ad;--ok:#34c759;--warn:#ff9f0a;--crit:#ff453a;--acc:#0a84ff}
      *{box-sizing:border-box}
      body{margin:0;background:var(--bg);color:var(--text);font:16px/1.4 -apple-system,system-ui,"Segoe UI",Roboto,sans-serif;padding:max(12px,env(safe-area-inset-top)) 12px 24px}
      main{max-width:760px;margin:0 auto;display:grid;gap:12px}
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
      .ch{display:grid;grid-template-columns:2.2em 7em 1fr auto;gap:8px;align-items:center;padding:4px 0;border-bottom:1px solid var(--line)}
      .ch:last-child{border:0}
      .cn{font-weight:700;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
      .cs{grid-column:2/5;color:var(--dim);font-size:.8rem}
      .m{height:8px;border-radius:4px;background:var(--line);position:relative;overflow:hidden}
      .m>i{position:absolute;left:0;top:0;bottom:0}
      .m>b{position:absolute;top:0;bottom:0;width:2px}
      .gr{font-size:.8rem;font-variant-numeric:tabular-nums}
      .ch{cursor:pointer}
      .ch.sel{background:#0a84ff26;border-radius:8px}
      .badge{font-size:.65rem;background:var(--acc);color:#fff;border-radius:4px;padding:1px 4px;margin-left:4px;vertical-align:middle}
      .det{grid-column:1/5;background:#ffffff0d;border-radius:8px;padding:8px;margin:4px 0;font-size:.85rem}
      .det h3{font-size:.75rem;color:var(--dim);margin:6px 0 4px;text-transform:uppercase}
      .det .tip{margin:4px 0}
      #offline{display:none;background:var(--crit);color:#fff;border-radius:10px;padding:10px;font-weight:700;text-align:center}
      footer{color:var(--dim);font-size:.8rem;text-align:center}
      .ok{background:var(--ok)}.info{background:var(--ok)}.warning{background:var(--warn)}.critical{background:var(--crit)}
      @media (max-width:420px){.row{grid-template-columns:repeat(3,1fr)}.hide-s{display:none}}
    </style>
    </head>
    <body>
    <main>
      <div id="offline">Sem conexão com o computador do AudioQC</div>
      <section class="card">
        <div id="status"><div id="dot"></div><div><div id="headline">Conectando…</div><div id="volume"></div></div></div>
      </section>
      <section class="card">
        <div class="row">
          <div><div class="k">Agora (S)</div><div class="v" id="s">—</div></div>
          <div><div class="k">Alvo</div><div class="v" id="t">—</div></div>
          <div><div class="k">Integrado</div><div class="v" id="i">—</div></div>
          <div class="hide-s"><div class="k">Pico (TP)</div><div class="v" id="tp">—</div></div>
          <div class="hide-s"><div class="k">LRA</div><div class="v" id="lra">—</div></div>
        </div>
        <div class="bar" id="vbar"><i id="vfill"></i><b id="vtarget"></b></div>
      </section>
      <section class="card" id="stepsCard" hidden><h2>Faça agora</h2><ol id="steps"></ol><div class="now" id="fine"></div></section>
      <section class="card" id="mixCard" hidden><h2 id="mixTitle">Mesa</h2><div id="channels"></div><div class="now" id="main"></div></section>
      <footer id="foot">AudioQC · painel só de leitura</footer>
    </main>
    <script>
    "use strict";
    const key = new URLSearchParams(location.search).get("k") || "";
    const $ = id => document.getElementById(id);
    const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; };
    const fmt = v => (v == null ? "—" : (Math.round(v * 10) / 10).toFixed(1).replace("-", "−"));
    const color = s => ({ok:"var(--ok)",info:"var(--ok)",warning:"var(--warn)",critical:"var(--crit)"})[s] || "var(--dim)";
    let lastOk = 0;
    const open = new Set();      // canais com o resumo aberto (toque)
    let lastSel = null;

    function render(d) {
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
      // barra: −40 … −6 LUFS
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

      $("mixCard").hidden = !d.mixerConnected;
      $("mixTitle").textContent = (d.mixerName || "Mesa") + " — canais";
      const box = $("channels"); box.replaceChildren();
      const mpos = db => Math.max(0, Math.min(100, (db + 60) / 60 * 100));
      // apertaram SEL na mesa: abre esse canal
      if (d.selectedChannel != null && d.selectedChannel !== lastSel) {
        if (lastSel != null) open.delete(lastSel);   // fecha o que tinha aberto sozinho
        open.add(d.selectedChannel); lastSel = d.selectedChannel;
      }
      const emoji = {"Voz":"🎤","Baixo":"🎸","Bateria":"🥁","Teclado":"🎹","Violão":"🪕","Guitarra":"🎸","Playback/PC":"💻"};
      const list = [...d.channels].sort((a, b) => (b.selected - a.selected));
      for (const c of list) {
        const row = el("div", "ch" + (c.selected ? " sel" : ""));
        row.append(el("div", "k", (emoji[c.role] || "") + " " + c.number));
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
    tick();
    setInterval(tick, 1000);
    </script>
    </body>
    </html>
    """#
}
