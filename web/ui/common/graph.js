// The graph of the metadisciplines on canvas, shared by the map page (map.js) and the selector of the home page
// (selector.js). Nodes: metadisciplines (area ~ documents), with the false color of their center projected to three
// dimensions (RGB) and seeded in the plane of the first two components (`color` and `plano` of grafo.json,
// experiments/rag_web/colorea_metadisciplinas.py), so that the map looks like a gradient. Edges: those that resemble
// each other (close centers) or share documents. Wheel to zoom, drag to move; the size of the canvas is followed with
// ResizeObserver (the selector grows and gets smaller) and when it changes the whole graph is framed again.
// Lighting: the metadisciplines the results of a search fell in carry a halo of their color and their name, and the
// others are dimmed. The theme colors are read from style.src.css.
// The fields of the nodes and edges (nodos, enlaces, nombre, nombre_en, documentos, plano, palabras, ...) are the data
// file's: they are read as they are.
//
//   const m = metadisciplineMap(canvas, { graph, tooltip, onChoose(n), detail })
//   m.choose(id | node | null, center)   m.highlight(text)   m.light({id: count} | null)   m.node(id)   m.neighbors(id)
window.metadisciplineMap = function (canvas, { graph, tooltip = null, onChoose = null, detail = false } = {}) {
  const ctx = canvas.getContext('2d');
  const S = (() => { try { return JSON.parse(document.getElementById('ui-strings').textContent); } catch (_) { return {}; } })();
  const fmt = (tpl, v) => String(tpl ?? '').replace(/\{(\w+)\}/g, (_, k) => v[k]);
  const ESC = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' };
  const esc = x => String(x ?? '').replace(/[&<>"']/g, c => ESC[c]);
  const thousands = n => Number(n).toLocaleString(S.locale);
  // the theme colors, from the variables of style.src.css
  const themeColor = v => getComputedStyle(document.documentElement).getPropertyValue(v).trim() || '#888';
  const stripAccents = x => (x || '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
  const R = 320;                    // radius of the plane in graph coordinates

  const maxDocuments = Math.max(1, ...graph.nodos.map(n => n.documentos));
  const nodes = graph.nodos.map(n => {
    const [px, py] = Array.isArray(n.plano) ? n.plano : [0, 0];
    return { ...n, r: 4 + 22 * Math.sqrt(n.documentos / maxDocuments), px: px * R, py: py * R, x: px * R, y: py * R };
  });
  const byId = new Map(nodes.map(n => [n.id, n]));
  const links = graph.enlaces.filter(e => byId.has(e.source) && byId.has(e.target)).map(e => ({ ...e }));
  const neighborsOf = new Map(nodes.map(n => [n.id, new Set()]));
  for (const e of links) { neighborsOf.get(e.source).add(e.target); neighborsOf.get(e.target).add(e.source); }

  let chosen = null, hovered = null, highlighted = null, lit = null, t = d3.zoomIdentity, width = 0, height = 0;
  let touched = false;               // the person already moved or zoomed the map: it is not reframed by itself

  // the whole graph in view: the box of the nodes, with a margin for the names at the sides
  function frame() {
    let x0 = Infinity, x1 = -Infinity, y0 = Infinity, y1 = -Infinity;
    for (const n of nodes) {
      x0 = Math.min(x0, n.x - n.r); x1 = Math.max(x1, n.x + n.r);
      y0 = Math.min(y0, n.y - n.r); y1 = Math.max(y1, n.y + n.r);
    }
    if (!isFinite(x0)) return d3.zoomIdentity.translate(width / 2, height / 2);
    const k = Math.max(0.15, Math.min(8, (width - 40) / (x1 - x0 + 160), (height - 40) / (y1 - y0 + 40)));
    return d3.zoomIdentity.translate(width / 2, height / 2).scale(k).translate(-(x0 + x1) / 2, -(y0 + y1) / 2);
  }

  function measure() {
    const r = canvas.getBoundingClientRect(), dpr = window.devicePixelRatio || 1;
    if (!r.width || !r.height || (Math.abs(r.width - width) < 1 && Math.abs(r.height - height) < 1)) return;
    width = r.width; height = r.height;
    canvas.width = Math.round(width * dpr); canvas.height = Math.round(height * dpr);
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    d3.select(canvas).call(zoom.transform, frame());     // on a size change everything is seen again
    draw();
  }

  function draw() {
    if (!width || !height) return;
    const cBorder = themeColor('--t-borde'), cLink = themeColor('--t-liga'), cAccent = themeColor('--t-acento');
    const cText = themeColor('--t-fuerte'), cMuted = themeColor('--t-tenue'), cBack = themeColor('--t-superficie');
    ctx.save();
    ctx.clearRect(0, 0, width, height);
    ctx.translate(t.x, t.y); ctx.scale(t.k, t.k);
    const active = hovered || chosen;
    const near = active ? neighborsOf.get(active.id) : null;
    for (const e of links) {
      const touches = active && (e.source === active || e.target === active);
      ctx.strokeStyle = touches ? cAccent : cBorder;
      ctx.globalAlpha = touches ? 0.9 : (active || highlighted ? 0.12 : 0.45);
      ctx.lineWidth = (touches ? 2 : 1) / t.k;
      ctx.beginPath(); ctx.moveTo(e.source.x, e.source.y); ctx.lineTo(e.target.x, e.target.y); ctx.stroke();
    }
    const glow = n => lit && lit.has(n.id);
    for (const n of nodes) {
      const dim = (active && n !== active && !(near && near.has(n.id))) || (highlighted && !highlighted.has(n.id)) ||
        (!active && !highlighted && lit && !glow(n) && n !== chosen);
      ctx.globalAlpha = dim ? 0.22 : 1;
      ctx.fillStyle = n.color || cLink;
      if (glow(n)) {                     // halo of its color, stronger with more results
        ctx.save();
        ctx.shadowColor = n.color || cAccent; ctx.shadowBlur = 10 + 6 * Math.min(4, lit.get(n.id));
        ctx.beginPath(); ctx.arc(n.x, n.y, n.r, 0, 2 * Math.PI); ctx.fill();
        ctx.restore();
      }
      ctx.beginPath(); ctx.arc(n.x, n.y, n.r, 0, 2 * Math.PI); ctx.fill();
      ctx.strokeStyle = cBack; ctx.lineWidth = 1.5 / t.k; ctx.stroke();
      if (glow(n) && !dim) {
        ctx.strokeStyle = cAccent; ctx.lineWidth = 2 / t.k;
        ctx.beginPath(); ctx.arc(n.x, n.y, n.r + 2.5 / t.k, 0, 2 * Math.PI); ctx.stroke();
      }
      if (n === chosen) {
        ctx.strokeStyle = cText; ctx.lineWidth = 3 / t.k;
        ctx.beginPath(); ctx.arc(n.x, n.y, n.r + 4 / t.k, 0, 2 * Math.PI); ctx.stroke();
      }
    }
    // names: the large ones, the active one and its neighbors, and the highlighted ones; at a constant size on screen
    ctx.globalAlpha = 1;
    ctx.font = `${12 / t.k}px system-ui, sans-serif`; ctx.textAlign = 'center'; ctx.textBaseline = 'top';
    // without overlapping: first the forced ones (active, chosen), then by size; the one that collides is skipped
    const placed = [], h = 14 / t.k;
    const forced = n => n === active || n === chosen;
    const priority = n => forced(n) ? 2 : glow(n) && !active && !highlighted ? 1 : 0;
    const candidates = nodes.filter(n => forced(n) || (near && near.has(n.id)) || (highlighted && highlighted.has(n.id)) ||
      (!active && !highlighted && (lit ? glow(n) : n.r * t.k > 9)));
    candidates.sort((a, b) => (priority(b) - priority(a)) || ((lit?.get(b.id) || 0) - (lit?.get(a.id) || 0)) || (b.r - a.r));
    for (const n of candidates) {
      // inside the canvas: if the name would go out at a side, it is shifted inwards
      const w = ctx.measureText(n.nombre).width, ws = w * t.k;
      const sx = Math.min(Math.max(t.x + n.x * t.k, ws / 2 + 4), width - ws / 2 - 4);
      const lx = (sx - t.x) / t.k, x0 = lx - w / 2, y0 = n.y + n.r + 3 / t.k;
      if (!forced(n) && placed.some(c => x0 < c.x1 && c.x0 < x0 + w && y0 < c.y1 && c.y0 < y0 + h)) continue;
      placed.push({ x0, x1: x0 + w, y0, y1: y0 + h });
      ctx.lineWidth = 3 / t.k; ctx.strokeStyle = cBack; ctx.fillStyle = priority(n) ? cText : cMuted;
      ctx.strokeText(n.nombre, lx, y0); ctx.fillText(n.nombre, lx, y0);
    }
    ctx.restore();
  }

  // the node under the pointer, in graph coordinates
  function under(ev) {
    const r = canvas.getBoundingClientRect();
    const [x, y] = t.invert([ev.clientX - r.left, ev.clientY - r.top]);
    let best = null, d = Infinity;
    for (const n of nodes) {
      const dd = Math.hypot(n.x - x, n.y - y);
      if (dd < Math.max(n.r, 7 / t.k) && dd < d) { best = n; d = dd; }
    }
    return best;
  }

  function node(x) { return x == null ? null : typeof x === 'string' ? byId.get(x) || null : x; }

  function choose(x, center) {
    chosen = node(x);
    if (chosen && center && width) {
      touched = true;
      d3.select(canvas).transition().duration(600)
        .call(zoom.transform, d3.zoomIdentity.translate(width / 2, height / 2).scale(Math.max(t.k, 1.2)).translate(-chosen.x, -chosen.y));
    }
    draw();
  }

  function light(tally) {
    const xs = Object.entries(tally || {}).filter(([id, c]) => byId.has(id) && c > 0);
    lit = xs.length ? new Map(xs) : null;
    draw();
  }

  function highlight(text) {
    const q = stripAccents((text || '').trim());
    highlighted = q ? new Set(nodes.filter(n => stripAccents([n.nombre, n.nombre_en, ...(n.palabras || [])].join(' ')).includes(q)).map(n => n.id)) : null;
    draw();
  }

  const zoom = d3.zoom().scaleExtent([0.15, 8]).on('zoom', ev => { t = ev.transform; if (ev.sourceEvent) touched = true; draw(); });
  d3.select(canvas).call(zoom).on('dblclick.zoom', null);

  // the simulation starts from the plane and stays close to it: the color and the position tell the same story
  d3.forceSimulation(nodes)
    .force('link', d3.forceLink(links).id(n => n.id).distance(e => 30 + 120 * (1 - e.similitud)).strength(e => 0.05 + 0.25 * Math.min(1, e.jaccard * 20)))
    .force('charge', d3.forceManyBody().strength(-40))
    .force('collide', d3.forceCollide(n => n.r + 3))
    .force('x', d3.forceX(n => n.px).strength(0.18)).force('y', d3.forceY(n => n.py).strength(0.18))
    .on('tick', draw)
    .on('end', () => { if (!touched && width) d3.select(canvas).transition().duration(400).call(zoom.transform, frame()); });

  canvas.addEventListener('mousemove', ev => {
    const n = under(ev);
    if (n !== hovered) { hovered = n; canvas.style.cursor = n ? 'pointer' : 'grab'; draw(); }
    if (!tooltip) return;
    if (n) {
      const r = canvas.getBoundingClientRect();
      const k = lit?.get(n.id);
      tooltip.innerHTML = `<strong>${esc(n.nombre)}</strong> · ${fmt(S.docs_count, { n: thousands(n.documentos) })}` +
        (k ? `<br>${fmt(k === 1 ? S.result_docs_one : S.result_docs_many, { k })}` : '') +
        (detail && n.palabras ? `<br><span style="opacity:.8">${esc(n.palabras.slice(0, 6).join(' · '))}</span>` : '');
      const x = ev.clientX - r.left + 14, y = ev.clientY - r.top + 14;
      tooltip.style.left = `${Math.min(x, width - 260)}px`; tooltip.style.top = `${y}px`;
      tooltip.classList.remove('hidden');
    } else tooltip.classList.add('hidden');
  });
  canvas.addEventListener('mouseleave', () => { hovered = null; tooltip?.classList.add('hidden'); draw(); });
  canvas.addEventListener('click', ev => { const n = under(ev); if (onChoose) onChoose(n); });
  new ResizeObserver(measure).observe(canvas);
  // the theme changes the colors: it is drawn again
  new MutationObserver(draw).observe(document.documentElement, { attributes: true, attributeFilter: ['data-theme'] });
  measure();

  return { choose, highlight, light, lit: () => lit, highlighted: () => highlighted, node, neighbors: id => [...(neighborsOf.get(id) || [])].map(v => byId.get(v)), nodes, esc, thousands };
};
