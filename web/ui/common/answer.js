// The conversation in the page: the answer.js of RAG-Ambiental (the written answer, its citations and the folded sources).
//
// 1. `answer`: an Alpine component per step. If the answer already comes in the page (no URL), it only puts the links
//    on the citations; if not, it listens to the stream of /answer-stream (server-sent events) and puts the text
//    as it comes. A single connection per answer, no retries; if the box is removed or the page is closed, the
//    connection is closed and the server cancels the generation. While writing it tells the form (event "answering")
//    so that no other question is sent. At the end questions to follow up may arrive, proposed by the model: each is
//    a button that puts it in the form and sends it. Only the last answer offers them.
//    The events of the stream: wait, reading, busy, text, done, fail (see answer_stream in pages.jl).
//    The phrases come from the page (JSON in <script id="ui-strings">, filled from pages.toml).
// 2. The sources of each question go in a <details>: when a new step arrives the earlier ones are folded, and
//    a citation [13] opens the sources of its question before jumping to its fragment (#p2f13).

// without accents and in lower case, for the filters of the selectors (pages.jl, cti_selector and metadiscipline_selector)
window.stripAccents = x => (x || '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();

(() => {
  const ESC = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' };
  let S = {};
  try { S = JSON.parse(document.getElementById('ui-strings').textContent); } catch (_) { S = {}; }
  const fmt = (tpl, v) => String(tpl ?? '').replace(/\{(\w+)\}/g, (_, k) => v[k]);
  const announce = busy => window.dispatchEvent(new CustomEvent('answering', { detail: busy }));
  const list = x => (Array.isArray(x) ? x : []).filter(q => typeof q === 'string' && q.trim()).slice(0, 5);

  document.addEventListener('alpine:init', () => {
    Alpine.data('answer', (url, upTo) => ({
      state: url ? 'waiting' : 'ready',     // waiting | reading | writing | ready | failed
      text: '',
      notice: '',
      note: '',
      others: 0,
      busyAttempt: 0,           // attempt in progress when the service that writes answered that it is busy
      suggestions: [],      // questions to follow up
      source: null,
      init() {
        // the children do not go through Alpine yet: the text the server put is still there
        if (!url) {
          this.text = this.$el.querySelector('[data-text]').textContent;
          try { this.suggestions = list(JSON.parse(this.$el.dataset.suggestions || '[]')); } catch (_) { /* no questions */ }
          return;
        }
        this.connect();
      },
      // A proposed question: goes to the question row and is sent, unless there is another answer in progress.
      ask(q) {
        const field = document.getElementById('q');
        if (!field) return;             // the conversation reached its limit
        field.value = q;
        const button = field.form.querySelector('button[type=submit]');
        if (button && button.disabled) { field.focus(); return; }
        field.form.requestSubmit(button || undefined);
      },
      // What is said while waiting for the turn: it is a demo, it writes one at a time and it is slow.
      get waitMessage() {
        if (this.busyAttempt > 0) return fmt(S.busy_wait, { n: this.busyAttempt });
        if (!(this.others > 0)) return S.preparing;
        return (this.$el.dataset.slow || S.slow_default) + ' ' +
          (this.others === 1 ? S.others_one : fmt(S.others_many, { n: this.others })) + S.queue_tail;
      },
      retry() { this.close(); this.state = 'waiting'; this.text = ''; this.notice = ''; this.others = 0; this.busyAttempt = 0; this.suggestions = []; this.connect(); },
      connect() {
        announce(true);
        const f = this.source = new EventSource(url);
        f.addEventListener('wait', e => { this.state = 'waiting'; this.others = Number(JSON.parse(e.data)) || 0; });
        f.addEventListener('reading', () => { this.state = 'reading'; this.busyAttempt = 0; });
        f.addEventListener('busy', e => { this.state = 'waiting'; this.busyAttempt = Number(JSON.parse(e.data)) || 1; });
        f.addEventListener('text', e => { this.state = 'writing'; this.text += JSON.parse(e.data); });
        f.addEventListener('done', e => {
          const d = JSON.parse(e.data);
          this.close(); this.state = 'ready'; this.note = d.note || ''; this.suggestions = list(d.suggestions);
        });
        f.addEventListener('fail', e => { this.close(); this.state = 'failed'; this.notice = JSON.parse(e.data); });
        f.onerror = () => {
          if (!this.source) return;     // it already finished: this is the normal close
          this.close();                 // without this EventSource retries and it would be written again
          this.state = 'failed';
          this.notice = S.connection_lost;
        };
      },
      // The escaped text, with the citations linked to their fragment. The fragments are numbered continuously through the
      // conversation and each card says its number (data-cite): [13] goes to card 13, and [13, 15] to both.
      get html() {
        return this.text.replace(/[&<>"']/g, c => ESC[c]).replace(/\[([^\[\]]{1,60})\]/g, (whole, inside) =>
          '[' + inside.replace(/(?<![\d.])\d{1,3}(?![\d.])/g, n => {
            const el = n >= 1 && n <= upTo ? document.querySelector(`[data-cite="${+n}"]`) : null;
            return el ? `<a class="cite" href="#${el.id}">${n}</a>` : n;
          }) + ']');
      },
      close() { if (this.source) { this.source.close(); this.source = null; announce(false); } },
      destroy() { this.close(); },
    }));
  });

  // Opens the folded sources where the fragment being jumped to is.
  const openSources = anchor => {
    if (!/^#p\d+(f\d+)?$/.test(anchor || '')) return;
    const el = document.getElementById(anchor.slice(1));
    const d = el && el.closest('details');
    if (d) d.open = true;
  };
  document.addEventListener('click', e => {
    const a = e.target.closest && e.target.closest('a.cite');
    if (a) openSources(a.getAttribute('href'));
  });
  window.addEventListener('hashchange', () => openSources(location.hash));
  document.addEventListener('DOMContentLoaded', () => {
    openSources(location.hash);
    if (/^#p\d+f\d+$/.test(location.hash)) document.getElementById(location.hash.slice(1))?.scrollIntoView();
  });

  // A new step arrived: the sources of the earlier ones are folded, their questions to follow up are removed and the
  // page scrolls down to the new question.
  document.addEventListener('htmx:afterSwap', e => {
    if (!e.detail.target || e.detail.target.id !== 'steps') return;
    const steps = document.querySelectorAll('#steps [data-step]');
    steps.forEach((p, i) => {
      if (i === steps.length - 1) return;
      p.querySelectorAll('details[data-sources]').forEach(d => { d.open = false; });
      p.querySelectorAll('[data-suggested]').forEach(d => d.remove());      // the questions to follow up belong to the last answer
    });
    if (steps.length) steps[steps.length - 1].scrollIntoView({ behavior: 'smooth', block: 'start' });
  });
})();
