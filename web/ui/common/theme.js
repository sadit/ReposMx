// The theme selector of the top bar (pages.jl, `navbar`): puts the theme in <html data-theme> and remembers it in the
// browser. The themes are those of style.src.css; with no choice, or with one that no longer exists, the one in
// <html data-theme-default> (slate) applies; "auto" removes data-theme and follows the system (light or dark Solarized).
// The inline script of the head sets it before painting; this one leaves the selector saying the same and handles the
// changes. The browser key (`tema`) is the same the other demos of the address use, so the choice is seen in all of
// them: it does not change with the language.
document.addEventListener('DOMContentLoaded', () => {
  const sel = document.getElementById('theme');
  if (!sel) return;
  const root = document.documentElement, available = [...sel.options].map(o => o.value);
  const apply = v => { if (v === 'auto') delete root.dataset.theme; else root.dataset.theme = v; };
  let theme = root.dataset.themeDefault || 'auto';
  try { const saved = localStorage.getItem('tema'); if (available.includes(saved)) theme = saved; } catch (_) { /* no storage */ }
  sel.value = theme; apply(theme);
  sel.addEventListener('change', () => {
    apply(sel.value);
    try { localStorage.setItem('tema', sel.value); } catch (_) { /* no storage */ }
  });
});
