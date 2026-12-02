// Without accents and in lower case, for the filters of the selectors (pages.jl, cti_selector and
// metadiscipline_selector, whose items carry the text already stripped in `data-t`). Loaded in every page.
window.stripAccents = x => (x || '').normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase();
