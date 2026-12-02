// The map of the home page (pages.jl, home_view) as a selector of metadiscipline: a click on one chooses it (event
// "meta-chosen", which the page component receives and makes the map smaller). On asking or listing, the map gets
// smaller (event "map-smaller") without hiding, and when the results arrive the metadisciplines their documents fell in
// are lit (`data-metadisciplines` of the last step or of the list). "remove" leaves the metadiscipline unchosen (event
// "meta-cleared"). Below the map goes the card of the chosen one (description, keywords and neighbors, as in the map
// page); a neighbor is chosen with a click. The drawing is the kit's graph.js (`graphMap`); its filter also searches the
// English name. The fields of the graph nodes (nodes, name, name_en, size (its documents), words, ...) come with the
// code's names: project.jl maps the data file's.
(() => {
  const root = document.getElementById('selector-map');
  const canvas = document.getElementById('selector-canvas');
  if (!root || !canvas || !window.d3 || !window.graphMap) return;
  const prefix = root.dataset.prefix || '';
  const filterBox = document.getElementById('selector-filter');
  const legend = document.getElementById('selector-legend');
  const card = document.getElementById('selector-card');
  const announce = (name, detail) => window.dispatchEvent(new CustomEvent(name, { detail }));
  let S = {};
  try { S = JSON.parse(document.getElementById('ui-strings').textContent); } catch (_) { S = {}; }
  const fmt = (tpl, v) => String(tpl ?? '').replace(/\{(\w+)\}/g, (_, k) => v[k]);
  let m = null;

  document.body.addEventListener('htmx:beforeRequest', () => announce('map-smaller'));

  function choose(n) {
    if (!n) return;
    m.choose(n, false);
    showCard(n);
    announce('meta-chosen', { id: n.id, name: n.name, color: n.color || '' });
  }

  // the card of the chosen metadiscipline, like the panel of the map page (map.js)
  function showCard(n) {
    if (!card) return;
    if (!n) { card.classList.add('hidden'); card.innerHTML = ''; return; }
    const { esc, thousands } = m;
    const dot = c => c ? `<span aria-hidden="true" class="inline-block size-2.5 shrink-0 rounded-full" style="background:${esc(c)}"></span>` : '';
    const ns = m.neighbors(n.id).sort((a, b) => b.size - a.size);
    card.innerHTML = `
      <h2 class="flex items-center gap-2 font-semibold leading-snug text-accent">${dot(n.color)}${esc(n.name)}</h2>
      ${n.name_en ? `<p class="text-xs text-muted">${esc(n.name_en)} · ${fmt(S.map_size, { n: thousands(n.size) })}</p>` : `<p class="text-xs text-muted">${fmt(S.map_size, { n: thousands(n.size) })}</p>`}
      ${n.description ? `<p class="mt-2 leading-relaxed text-ink">${esc(n.description)}</p>` : ''}
      <p class="mt-3 flex flex-wrap gap-1 text-xs">${(n.words || []).map(p => `<span class="rounded-full bg-highlight px-2 py-0.5 text-link ring-1 ring-inset ring-link/20">${esc(p)}</span>`).join(' ')}</p>
      ${ns.length ? `<h3 class="mt-3 text-xs font-medium uppercase tracking-wide text-muted">${esc(S.neighbors)}</h3>
      <ul class="mt-1 flex flex-wrap gap-x-4 gap-y-1">${ns.map(v => `<li class="flex items-center gap-1.5">${dot(v.color)}<button type="button" data-neighbor="${esc(v.id)}"
        class="text-left text-link underline decoration-dotted underline-offset-4 hover:text-accent">${esc(v.name)}</button></li>`).join('')}</ul>` : ''}`;
    card.querySelectorAll('[data-neighbor]').forEach(b => b.addEventListener('click', () => choose(m.node(b.dataset.neighbor))));
    card.classList.remove('hidden');
  }

  // lights the metadisciplines of an element with data-metadisciplines (a step or the list); null turns it off
  function light(el, where) {
    if (!m) return;
    let counts = null;
    try { counts = el ? JSON.parse(el.dataset.metadisciplines || '{}') : null; } catch (_) { counts = null; }
    m.light(counts);
    const n = counts ? Object.keys(counts).length : 0;
    if (!n) { legend.classList.add('hidden'); legend.textContent = ''; return; }
    legend.innerHTML = fmt(S.lit, { what: n === 1 ? S.lit_one : fmt(S.lit_many, { n }), where: m.esc(where) }) +
      `<button type="button" class="text-link underline decoration-dotted underline-offset-4 hover:text-accent">${m.esc(S.lit_off)}</button>`;
    legend.querySelector('button').addEventListener('click', () => light(null));
    legend.classList.remove('hidden');
  }
  const lastStep = () => { const xs = document.querySelectorAll('#steps [data-step][data-metadisciplines]'); return xs[xs.length - 1] || null; };
  const ofList = () => document.querySelector('#list [data-metadisciplines]');
  function lightInitial() {
    const l = ofList(), p = lastStep();
    if (l) light(l, S.where_list); else if (p) light(p, S.where_last);
  }

  document.body.addEventListener('htmx:afterSwap', ev => {
    const id = ev.detail?.target?.id;
    if (id === 'steps') light(lastStep(), S.where_last);
    else if (id === 'list') light(ofList(), S.where_list);
  });

  fetch(prefix + '/api/metadisciplines').then(r => r.json()).then(g => {
    m = graphMap(canvas, {
      graph: g, tooltip: document.getElementById('selector-tooltip'), detail: true,
      onChoose: choose, text: n => [n.name, n.name_en, ...(n.words || [])],
    });
    if (root.dataset.meta) { m.choose(root.dataset.meta, false); showCard(m.node(root.dataset.meta)); }
    filterBox?.addEventListener('input', () => m.highlight(filterBox.value));
    window.addEventListener('meta-cleared', () => { m.choose(null); showCard(null); });
    lightInitial();
  }).catch(() => {
    const p = document.createElement('p');
    p.className = 'mt-2 text-sm text-on-notice';
    p.textContent = S.map_failed || '';
    canvas.after(p);
  });
})();
