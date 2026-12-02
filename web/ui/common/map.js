// The page of the metadisciplines map (pages.jl, page_map): the graph of /api/metadisciplines drawn by graph.js; a click
// on one shows in the panel its description, its keywords and its neighbors, and a search box within it (the home page
// with ?meta=). ?m=M012 in the address chooses it on loading. The drawing is the kit's graph.js (`graphMap`); its filter
// also searches the English name. The fields of the graph nodes (name, name_en, description, size (its documents),
// words) come with the code's names (project.jl maps the data file's).
(() => {
  const root = document.getElementById('map-root');
  const canvas = document.getElementById('map');
  if (!root || !canvas || !window.d3 || !window.graphMap) return;
  const prefix = root.dataset.prefix || '';
  const panel = document.getElementById('map-panel');
  const filterBox = document.getElementById('map-filter');
  let S = {};
  try { S = JSON.parse(document.getElementById('ui-strings').textContent); } catch (_) { S = {}; }
  const fmt = (tpl, v) => String(tpl ?? '').replace(/\{(\w+)\}/g, (_, k) => v[k]);
  let m = null;

  function showPanel(n) {
    const { esc, thousands } = m;
    if (!n) {
      panel.innerHTML = `<p class="text-muted">${esc(S.pick)}</p>`;
      return;
    }
    const ns = m.neighbors(n.id).sort((a, b) => b.size - a.size);
    const dot = c => c ? `<span aria-hidden="true" class="inline-block size-2.5 shrink-0 rounded-full" style="background:${esc(c)}"></span>` : '';
    panel.innerHTML = `
      <h2 class="flex items-center gap-2 text-lg font-semibold leading-snug text-accent">${dot(n.color)}${esc(n.name)}</h2>
      ${n.name_en ? `<p class="text-xs text-muted">${esc(n.name_en)}</p>` : ''}
      <p class="mt-2 leading-relaxed text-ink">${esc(n.description)}</p>
      <p class="mt-2 text-xs text-muted">${fmt(S.map_size, { n: thousands(n.size) })}</p>
      <p class="mt-3 flex flex-wrap gap-1 text-xs">${n.words.map(p => `<span class="rounded-full bg-highlight px-2 py-0.5 text-link ring-1 ring-inset ring-link/20">${esc(p)}</span>`).join(' ')}</p>
      <form action="${esc(prefix)}/search" method="get" class="mt-4 space-y-2">
        <input type="hidden" name="meta" value="${esc(n.id)}">
        <input type="search" name="q" required placeholder="${esc(S.ask_placeholder)}" aria-label="${esc(S.ask_aria)}"
               class="w-full rounded-lg border border-line bg-page px-3 py-2 text-sm text-strong placeholder:text-muted">
        <button type="submit" class="w-full rounded-lg bg-button px-3 py-2 text-sm font-medium text-on-button hover:opacity-90">${esc(S.ask_button)}</button>
      </form>
      <a href="${esc(prefix)}/?meta=${encodeURIComponent(n.id)}" class="mt-2 inline-block text-xs text-link underline decoration-dotted underline-offset-4">${esc(S.open_home)}</a>
      ${ns.length ? `<h3 class="mt-4 text-xs font-medium uppercase tracking-wide text-muted">${esc(S.neighbors)}</h3>
      <ul class="mt-1 space-y-0.5">${ns.map(v => `<li class="flex items-center gap-1.5">${dot(v.color)}<button type="button" data-neighbor="${esc(v.id)}" class="text-left text-link underline decoration-dotted underline-offset-4 hover:text-accent">${esc(v.name)}</button>
        <span class="text-xs text-muted">${thousands(v.size)}</span></li>`).join('')}</ul>` : ''}`;
    panel.querySelectorAll('[data-neighbor]').forEach(b => b.addEventListener('click', () => choose(b.dataset.neighbor, true)));
  }

  function choose(x, center) { m.choose(x, center); showPanel(m.node(x)); }

  fetch(prefix + '/api/metadisciplines').then(r => r.json()).then(g => {
    m = graphMap(canvas, { graph: g, tooltip: document.getElementById('map-tooltip'), onChoose: n => choose(n, false),
                           text: n => [n.name, n.name_en, ...(n.words || [])] });
    filterBox?.addEventListener('input', () => m.highlight(filterBox.value));
    const q = new URLSearchParams(location.search).get('m');
    if (q && m.node(q)) setTimeout(() => choose(q, true), 1200);
  }).catch(() => { panel.innerHTML = ''; const p = document.createElement('p'); p.className = 'text-on-notice'; p.textContent = S.map_failed || ''; panel.append(p); });
})();
