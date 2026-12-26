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
      #tabs{position:sticky;top:0;z-index:5;display:grid;grid-template-columns:repeat(3,1fr);gap:6px;background:var(--bg);padding:4px 0}
      #tabs button{background:var(--card);color:var(--text);border:1px solid var(--line);border-radius:10px;padding:10px 4px;font:600 .95rem system-ui;cursor:pointer}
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
      [data-tab]{display:none}
      [hidden]{display:none!important}
      body[data-on="resumo"] [data-tab~="resumo"],body[data-on="problemas"] [data-tab~="problemas"],body[data-on="canais"] [data-tab~="canais"]{display:block}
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
      </nav>
      <section class="card" data-tab="resumo problemas canais">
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
      <section id="issuesBox" data-tab="problemas"></section>
      <section class="card" id="stepsCard" data-tab="resumo" hidden><h2>Faça agora</h2><ol id="steps"></ol><div class="now" id="fine"></div></section>
      <section class="card" id="mixCard" data-tab="canais" hidden><h2 id="mixTitle">Mesa</h2><div id="channels"></div><div class="now" id="main"></div></section>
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
    // abas: #resumo, #problemas, #canais (dá para salvar o link já na aba certa)
    const tabs = ["resumo", "problemas", "canais"];
    function setTab(t) {
      if (!tabs.includes(t)) t = "resumo";
      document.body.dataset.on = t;
      for (const b of document.querySelectorAll("#tabs button")) b.classList.toggle("on", b.dataset.t === t);
      try { localStorage.setItem("aqc-tab", t); } catch (e) {}
      if (location.hash !== "#" + t) history.replaceState(null, "", location.pathname + location.search + "#" + t);
    }
    for (const b of document.querySelectorAll("#tabs button")) b.onclick = () => setTab(b.dataset.t);
    setTab(location.hash.slice(1) || (() => { try { return localStorage.getItem("aqc-tab"); } catch (e) { return null; } })() || "resumo");
    window.addEventListener("hashchange", () => setTab(location.hash.slice(1)));
    const seenIssues = new Set();
    let firstIssues = true;
    const ago = s => s == null ? "" : s < 60 ? "há " + Math.round(s) + " s" : "há " + Math.round(s / 60) + " min";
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

      // aba Problemas: só canais com anomalia, letra grande (para ler de longe)
      const iss = d.issues || [];
      const nCrit = iss.filter(i => i.severity === "critical").length;
      const cnt = $("nIss");
      cnt.textContent = String(iss.length);
      cnt.className = "cnt" + (nCrit ? " crit" : iss.length ? " warn" : "");
      const ib = $("issuesBox"); ib.replaceChildren();
      if (!d.mixerConnected) {
        ib.append(el("div", "card now", "A mesa não está conectada no AudioQC (aba Mesa no computador)."));
      } else if (iss.length === 0) {
        ib.append(el("div", "card allok", "✓ Nenhum canal com problema"));
      }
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
