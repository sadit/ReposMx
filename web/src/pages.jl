# The HTML face: pages and fragments for htmx. Everything is assembled on the server; the browser only loads htmx,
# Alpine.js, the style sheet (Tailwind, generated with web/style.sh from the classes of this file and of the JS files
# of ui/common) and answer.js, which listens to the stream of the written answer. The links carry the service prefix:
# the demo lives under a path of an address shared with other demos (the portero).
#
# Every phrase the visitor reads comes from `ui/<lang>/strings/pages.toml` (looked up with `t`); here lives the structure
# of the pages. The JS files get theirs from a JSON blob in <head> (`js_strings`).
#
# Four tabs: documents (a conversation with a written answer, as in AmbientalWeb; also inside an author's output),
# authors and references (lists) and the map of the metadisciplines.
#
# The colors are tokens (bg-fondo, text-tenue, ...) that style.src.css defines for each theme: light and dark Solarized,
# slate and classic (user's indication, 2026-11-26). With no choice, the theme is slate (user's indication,
# 2026-11-27): it goes in <html data-theme> from the server, so that it does not flicker. "Auto" follows the system
# (light or dark Solarized). The choice is remembered in the browser (ui/common/theme.js).

const TITLE = "ReposMx"
# The project site (site/, on GitHub Pages): methodology and data. The demo links to the site; the site does not link to the demo.
const SITE_URL = "https://sadit.github.io/ReposMx/"
const DEFAULT_THEME = "pizarra"
# The values (and the browser key `tema`) are shared with the other demos of the address: they do not change with the language.
const THEME_KEYS = ["pizarra", "sol-claro", "sol-oscuro", "clasico", "auto"]
themes() = ["pizarra" => t("pages.theme.pizarra"), "sol-claro" => t("pages.theme.sol_claro"), "sol-oscuro" => t("pages.theme.sol_oscuro"),
            "clasico" => t("pages.theme.clasico"), "auto" => t("pages.theme.auto")]
"Before painting: if the browser remembers one of the themes there are, that one is set (`auto` leaves none, to follow the system)."
const THEME_SCRIPT = """<script>try { const t = localStorage.getItem('tema'); if (t === 'auto') delete document.documentElement.dataset.theme; else if ($(JSON.json(THEME_KEYS)).includes(t)) document.documentElement.dataset.theme = t; } catch (_) {}</script>"""

function esc(s::AbstractString)
    io = IOBuffer()
    for c in s
        c == '&' ? print(io, "&amp;") : c == '<' ? print(io, "&lt;") : c == '>' ? print(io, "&gt;") :
        c == '"' ? print(io, "&quot;") : c == '\'' ? print(io, "&#39;") : print(io, c)
    end
    String(take!(io))
end

thousands(n::Integer) = replace(string(n), r"(?<=\d)(?=(\d{3})+$)" => ",")
"The URL of an asset (`file` relative to ui/common, e.g. \"vendor/htmx.min.js\"), versioned by its content."
static_url(s, file) = string(s.prefix, "/static/", file, "?v=", get(s.versions, file, "0"))
safe_link(u) = startswith(u, "https://") || startswith(u, "http://")
qs(ps...) = join(("$k=$(URIs.escapeuri(string(v)))" for (k, v) in ps if !isempty(string(v))), "&amp;")

mode_help(m::Symbol) = m === :dense ? t("pages.mode_help.dense") : t("pages.mode_help.bm25")

const LINK_CLASS = "text-liga underline decoration-dotted underline-offset-4 hover:text-acento"
const FIELD_CLASS = "w-full rounded-lg border border-borde bg-superficie px-4 py-3 text-base text-fuerte shadow-sm placeholder:text-tenue focus:border-liga focus:outline-none focus:ring-2 focus:ring-liga/30"
const BUTTON_CLASS = "shrink-0 rounded-lg bg-boton px-5 py-3 font-medium text-sobre-boton shadow-sm hover:opacity-90 focus:outline-none focus:ring-2 focus:ring-liga/50 disabled:cursor-not-allowed disabled:opacity-50"
const CHIP_CLASS = "rounded-full bg-realce px-2 py-0.5 font-medium text-liga ring-1 ring-inset ring-liga/20"
const SECONDARY_BUTTON_CLASS = "shrink-0 rounded-lg border border-borde bg-superficie px-4 py-3 font-medium text-liga shadow-sm hover:bg-realce focus:outline-none focus:ring-2 focus:ring-liga/50 disabled:cursor-not-allowed disabled:opacity-50"

"""
The phrases the JS files need, as a JSON blob in <head> (`<script type="application/json" id="ui-strings">`). The values with
`{name}` are templates the JS fills in. Only these go to the browser.
"""
function js_strings()
    d = Dict(
        "locale" => t("pages.js.locale"),
        "preparing" => t("pages.answer.preparing"),
        "busy_wait" => t("pages.js.busy_wait"),
        "slow_default" => t("pages.js.slow_default"),
        "others_one" => t("pages.js.others_one"),
        "others_many" => t("pages.js.others_many"),
        "queue_tail" => t("pages.js.queue_tail"),
        "connection_lost" => t("pages.js.connection_lost"),
        "docs_count" => t("pages.js.docs_count"),
        "result_docs_one" => t("pages.js.result_docs_one"),
        "result_docs_many" => t("pages.js.result_docs_many"),
        "neighbors" => t("pages.js.neighbors"),
        "lit" => t("pages.js.lit"),
        "lit_one" => t("pages.js.lit_one"),
        "lit_many" => t("pages.js.lit_many"),
        "lit_off" => t("pages.js.lit_off"),
        "where_list" => t("pages.js.where_list"),
        "where_last" => t("pages.js.where_last"),
        "map_failed" => t("pages.js.map_failed"),
        "pick" => t("pages.js.pick"),
        "ask_placeholder" => t("pages.js.ask_placeholder"),
        "ask_aria" => t("pages.js.ask_aria"),
        "ask_button" => t("pages.js.ask_button"),
        "open_home" => t("pages.js.open_home"))
    replace(JSON.json(d), "<" => "\\u003c")
end

# Two faces of Documents (user's indication, 2026-11-27): the home page (`/`), with the map of metadisciplines as a
# selector, and the alternative interface (`/alternative`), the traditional one, with the drop-down lists and the
# search inside an author's output.
home_path(s, view::Symbol) = view == :alternative ? "$(s.prefix)/alternative" : "$(s.prefix)/"
# the parameter is `view` (the old `vista` is mapped by `query_pairs`); its value is `alternative` or, in old links, `alternativa`
view_of(req::HTTP.Request) = any(((k, v),) -> k == "view" && (v == "alternative" || v == "alternativa"), query_pairs(req)) ? :alternative : :home

"The dot with the color of a metadiscipline (experiments/rag_web/colorea_metadisciplinas.py)."
function color_dot(s, m; size="size-2.5")
    c = metadiscipline_color(s.store, m)
    occursin(r"^#[0-9a-fA-F]{6}$", c) || return ""
    """<span aria-hidden="true" class="inline-block $size shrink-0 rounded-full" style="background:$c"></span>"""
end
meta_chip(s, m) = """<span class="inline-flex items-center gap-1.5 $CHIP_CLASS">$(color_dot(s, m; size="size-2"))$(esc(metadiscipline_name(s.store, m)))</span>"""

function navbar(s, current::Symbol)
    tab(key, text, path) = key == current ?
        """<a href="$(s.prefix)$path" aria-current="page" class="rounded bg-sobre-barra/15 px-2 py-1 font-medium text-sobre-barra">$text</a>""" :
        """<a href="$(s.prefix)$path" class="rounded px-2 py-1 text-sobre-barra/75 hover:text-sobre-barra">$text</a>"""
    options = join(("""<option value="$k"$(k == DEFAULT_THEME ? " selected" : "")>$(esc(n))</option>""" for (k, n) in themes()), "")
    """
    <nav aria-label="$(t("pages.nav.aria"))" class="bg-barra text-sobre-barra">
      <div class="mx-auto flex max-w-5xl flex-wrap items-center gap-x-1 gap-y-1 px-4 py-2.5 text-sm">
        <a href="$(s.prefix)/" class="mr-4 py-1 font-mono text-lg font-semibold tracking-tight text-sobre-barra">$TITLE</a>
        $(tab(:documents, t("pages.nav.documents"), "/"))
        $(tab(:authors, t("pages.nav.authors"), "/authors"))
        $(tab(:references, t("pages.nav.references"), "/references"))
        $(has_metadisciplines(s.store) ? tab(:map, t("pages.nav.map"), "/map") : "")
        <a href="$SITE_URL" target="_blank" rel="noopener" class="rounded px-2 py-1 text-sobre-barra/75 hover:text-sobre-barra">$(t("pages.nav.how_made"))</a>
        <label class="ml-auto inline-flex items-center gap-2 text-xs text-sobre-barra/75">
          <span>$(t("pages.nav.theme"))</span>
          <select id="theme" autocomplete="off" class="rounded border border-sobre-barra/30 bg-barra px-1.5 py-1 text-xs text-sobre-barra">$options</select>
        </label>
      </div>
    </nav>
    """
end

notice(msg) = """<p role="alert" class="rounded-lg border border-aviso-borde bg-aviso-fondo px-4 py-3 text-sm text-aviso-texto">$(esc(msg))</p>"""

function repo_selector(s, repo::AbstractString)
    ops = join(("""<option value="$r"$(r == repo ? " selected" : "")>$r</option>""" for r in s.store.repos), "")
    """
    <label class="inline-flex items-center gap-2">
      <span class="text-tenue">$(t("pages.repo.label"))</span>
      <select name="repo" class="rounded border border-borde bg-superficie px-2 py-1 text-sm text-fuerte"><option value="">$(t("pages.repo.all"; n=length(s.store.repos)))</option>$ops</select>
    </label>
    """
end

"""
The selector of metadiscipline (groups of keywords by meaning, named by Qwen): the complete list and a search box in
the browser by name or by its words. One is chosen.
"""
function metadiscipline_selector(s, meta::AbstractString)
    has_metadisciplines(s.store) || return ""
    chosen = isempty(meta) ? "" : metadiscipline_name(s.store, meta)
    all_label = t("pages.meta.all")
    io = IOBuffer()
    print(io, """
    <div x-data="{ q: '', open: false, chosen: '$(esc(replace(chosen, "'" => "\\'")))',
                   matches(el) { const t = stripAccents(this.q.trim()); return !t || el.dataset.t.includes(t) } }" class="w-full">
      <button type="button" @click="open = !open; if (open) \$nextTick(() => \$refs.filterBox.focus())" :aria-expanded="open"
              title="$(esc(t("pages.meta.title")))"
              class="inline-flex max-w-full items-center gap-2 rounded border border-borde bg-superficie px-2 py-1 text-left text-sm text-fuerte">
        <span class="text-tenue">$(t("pages.meta.label"))</span><span class="truncate" x-text="chosen || '$all_label'">$(isempty(chosen) ? all_label : esc(chosen))</span>
        <span aria-hidden="true" class="text-tenue" x-text="open ? '▴' : '▾'">▾</span>
      </button>
      <a href="$(s.prefix)/map" class="ml-2 text-xs $LINK_CLASS">$(t("pages.meta.see_map"))</a>
      <div x-show="open" x-cloak class="mt-2 rounded-lg border border-borde bg-superficie p-2">
        <input type="search" x-ref="filterBox" x-model="q" placeholder="$(esc(t("pages.meta.filter_placeholder")))" aria-label="$(esc(t("pages.meta.filter_aria")))"
               class="w-full rounded border border-borde bg-fondo px-2 py-1 text-sm text-fuerte placeholder:text-tenue">
        <ul class="mt-2 max-h-72 space-y-0.5 overflow-y-auto text-sm">
          <li><label class="flex cursor-pointer items-baseline gap-2 rounded px-1 py-0.5 hover:bg-realce">
            <input type="radio" name="meta" value="" $(isempty(meta) ? "checked" : "") @change="chosen = ''; open = false" class="accent-liga">
            <span>$all_label</span></label></li>
    """)
    for g in s.store.metadisciplines
        name = string(g["name"])
        words = join(first(String.(g["words"]), 6), " · ")
        print(io, """
          <li x-show="matches(\$el)" data-t="$(esc(strip_accents(join([name, string(get(g, "name_en", "")), join(String.(g["words"]), " ")], " "))))">
            <label class="flex cursor-pointer items-baseline gap-2 rounded px-1 py-0.5 hover:bg-realce">
              <input type="radio" name="meta" value="$(esc(string(g["key"])))" $(g["key"] == meta ? "checked" : "")
                     @change="chosen = '$(esc(replace(name, "'" => "\\'")))'; open = false" class="accent-liga">
              <span><span class="inline-flex items-center gap-1.5 text-fuerte">$(color_dot(s, string(g["key"])))$(esc(name))</span>
                <span class="block text-xs text-tenue">$(thousands(Int(g["documents"]))) · $(esc(words))</span></span>
            </label>
          </li>
        """)
    end
    print(io, "        </ul>\n      </div>\n    </div>\n")
    String(take!(io))
end

"""
The metadiscipline on the home page: the chosen one (with its color) and the links to open the map or remove it. The state
lives in the page component (home_view); the map on the right changes it (selector.js).
"""
function metadiscipline_on_map(s, meta::AbstractString)
    has_metadisciplines(s.store) || return ""
    """
    <span class="flex w-full flex-wrap items-center gap-x-3 gap-y-1">
      <input type="hidden" name="meta" :value="meta" value="$(esc(meta))">
      <span class="text-tenue">$(t("pages.meta.label"))</span>
      <span x-show="meta" x-cloak class="inline-flex items-center gap-1.5 $CHIP_CLASS"><span aria-hidden="true" class="inline-block size-2.5 rounded-full" :style="'background:' + color"></span><span x-text="name"></span></span>
      <span x-show="!meta" class="text-fuerte">$(t("pages.meta.all"))</span>
      <button type="button" @click="large = true" class="text-xs $LINK_CLASS" x-text="meta ? '$(t("pages.meta.change_on_map"))' : '$(t("pages.meta.choose_on_map"))'">$(t("pages.meta.choose_on_map"))</button>
      <button type="button" x-show="meta" x-cloak @click="remove()" class="text-xs $LINK_CLASS">$(t("pages.meta.remove"))</button>
    </span>
    """
end

"""
The selector of discipline: only one is chosen, reaching it by its area and its field (the CTI tree). The complete list
goes in the page and a search box in the browser (Alpine) narrows it by any part of the path, regardless of accents. The
classification is the one each repository declares (SECIHTI catalogs).
"""
function cti_selector(s, cti::Union{Nothing,Pair{String,String}})
    isempty(s.store.disciplines) && return ""
    chosen = cti !== nothing && first(cti) == "disciplina" ? last(cti) : ""
    all_label = t("pages.cti.all")
    io = IOBuffer()
    print(io, """
    <div x-data="{ q: '', open: false, chosen: '$(esc(prettify(chosen)))',
                   matches(el) { const t = stripAccents(this.q.trim()); return !t || el.dataset.t.includes(t) } }" class="w-full">
      <button type="button" @click="open = !open; if (open) \$nextTick(() => \$refs.filterBox.focus())" :aria-expanded="open"
              title="$(esc(t("pages.cti.title")))"
              class="inline-flex max-w-full items-center gap-2 rounded border border-borde bg-superficie px-2 py-1 text-left text-sm text-fuerte">
        <span class="text-tenue">$(t("pages.cti.label"))</span><span class="truncate" x-text="chosen || '$all_label'">$(isempty(chosen) ? all_label : esc(prettify(chosen)))</span>
        <span aria-hidden="true" class="text-tenue" x-text="open ? '▴' : '▾'">▾</span>
      </button>
      <div x-show="open" x-cloak class="mt-2 rounded-lg border border-borde bg-superficie p-2">
        <input type="search" x-ref="filterBox" x-model="q" placeholder="$(esc(t("pages.cti.filter_placeholder")))" aria-label="$(esc(t("pages.cti.filter_aria")))"
               class="w-full rounded border border-borde bg-fondo px-2 py-1 text-sm text-fuerte placeholder:text-tenue">
        <ul class="mt-2 max-h-72 space-y-0.5 overflow-y-auto text-sm">
          <li><label class="flex cursor-pointer items-baseline gap-2 rounded px-1 py-0.5 hover:bg-realce">
            <input type="radio" name="cti" value="" $(isempty(chosen) ? "checked" : "") @change="chosen = ''; open = false" class="accent-liga">
            <span>$all_label</span></label></li>
    """)
    for d in s.store.disciplines
        path = join(filter(!isempty, [prettify(d.area), prettify(d.field)]), " › ")
        print(io, """
          <li x-show="matches(\$el)" data-t="$(esc(strip_accents(join([d.area, d.field, d.name], " "))))">
            <label class="flex cursor-pointer items-baseline gap-2 rounded px-1 py-0.5 hover:bg-realce">
              <input type="radio" name="cti" value="$(esc("disciplina:" * d.name))" $(d.name == chosen ? "checked" : "")
                     @change="chosen = '$(esc(replace(prettify(d.name), "'" => "\\'")))'; open = false" class="accent-liga">
              <span><span class="text-fuerte">$(esc(prettify(d.name)))</span>
                <span class="block text-xs text-tenue">$(esc(path)) · $(thousands(d.items))</span></span>
            </label>
          </li>
        """)
    end
    print(io, """
        </ul>
      </div>
    </div>
    """)
    String(take!(io))
end

function page(s, current::Symbol, title::AbstractString, body::AbstractString; heading::AbstractString="",
              scripts::Vector{String}=String[], width::String="max-w-3xl")
    """
    <!doctype html>
    <html lang="$(LANG[])" data-theme="$DEFAULT_THEME" data-theme-default="$DEFAULT_THEME">
    <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1">
      <meta name="referrer" content="no-referrer">
      <meta name="robots" content="noindex">
      <title>$(isempty(title) ? "" : esc(first(title, 60)) * " · ")$TITLE</title>
      $THEME_SCRIPT
      <script type="application/json" id="ui-strings">$(js_strings())</script>
      <link rel="stylesheet" href="$(static_url(s, "style.css"))">
      <script defer src="$(static_url(s, "theme.js"))"></script>
      <script defer src="$(static_url(s, "vendor/htmx.min.js"))"></script>
      <script defer src="$(static_url(s, "answer.js"))"></script>
      <script defer src="$(static_url(s, "vendor/alpine.min.js"))"></script>
      $(join(("""<script defer src="$(static_url(s, x))"></script>""" for x in scripts), "\n  "))
    </head>
    <body class="min-h-screen bg-fondo text-texto antialiased">
      $(navbar(s, current))
      <div class="mx-auto $width px-4 py-8 sm:py-10">
        $heading
        $body
        <footer class="mt-10 border-t border-borde pt-4 text-xs leading-relaxed text-tenue">
          $(t("pages.footer.demo"))$(s.generator === nothing ? "" : t("pages.footer.generated"))
          $(t("pages.footer.not_saved"))
          $(t("pages.footer.data_before")) <a href="$SITE_URL" target="_blank" rel="noopener" class="$LINK_CLASS">$(t("pages.footer.site_link"))</a>.
        </footer>
      </div>
    </body>
    </html>
    """
end

is_htmx(req::HTTP.Request) = HTTP.header(req.headers, "HX-Request", "") == "true"
const HTML_HEADERS = ["Cache-Control" => "no-store", "Referrer-Policy" => "no-referrer", "X-Content-Type-Options" => "nosniff"]
fail_html(msg, status) = Oxygen.html(notice(msg); status, headers=HTML_HEADERS)

# ---------------------------------------------------------------------------------------------------------
# Documents: a conversation

slow_notice(g::Generator) = t("pages.slow.notice"; amount=g.concurrent == 1 ? t("pages.slow.one_answer") : t("pages.slow.n_answers"; n=g.concurrent))

"The row where the question is typed; it is sent again with every step (question count, limit)."
function question_box(s, steps::Int; oob::Bool=false, view::Symbol=:home, can_list::Bool=true)
    limit = s.conversations.max_steps
    attr = oob ? " hx-swap-oob=\"true\"" : ""
    steps >= limit && return """
    <div id="question-box"$attr class="rounded-lg border border-borde bg-superficie px-4 py-3 text-sm text-texto">
      $(t("pages.question.limit_reached"; n=limit)) <a href="$(home_path(s, view))" class="$LINK_CLASS">$(t("pages.start_new_conversation"))</a>
    </div>
    """
    hint = steps == 0 ? t("pages.question.placeholder_first") : t("pages.question.placeholder_next")
    """
    <div id="question-box"$attr>
      <div class="flex gap-2">
        <label for="q" class="sr-only">$(t("pages.question.label"))</label>
        <input id="q" name="q" type="search" required maxlength="$MAX_QUERY" autocomplete="off" placeholder="$(esc(hint))" class="$FIELD_CLASS">
        <button type="submit" :disabled="busy" class="$BUTTON_CLASS">$(steps == 0 ? t("pages.question.ask") : t("pages.question.follow"))</button>
        $(can_list ? """<button type="button" hx-get="$(s.prefix)/list" hx-include="closest form" hx-target="#list" hx-swap="innerHTML" hx-indicator="#waiting" hx-disabled-elt="this"
                title="$(esc(t("pages.question.list_title"; max=LIST_MAX)))"
                class="$SECONDARY_BUTTON_CLASS">$(t("pages.question.list"))</button>""" : "")
      </div>
      $(steps == 0 ? "" : """<p class="mt-2 flex flex-wrap gap-x-4 gap-y-1 text-xs text-tenue">
        <span>$(t("pages.question.counter"; n=steps + 1, max=limit))</span>
        <span x-show="busy" x-cloak>$(t("pages.question.wait_finish"))</span>
        <a href="$(home_path(s, view))" class="ml-auto $LINK_CLASS">$(t("pages.new_conversation"))</a>
      </p>""")
    </div>
    """
end

hidden_input(id, value; oob::Bool=false) = """<input type="hidden" id="$id" name="$id" value="$(esc(value))"$(oob ? " hx-swap-oob=\"true\"" : "")>"""

function search_form(s, c::Union{Nothing,Conversation}, author::Union{Nothing,Author}; initial_meta::AbstractString="", view::Symbol=:alternative)
    steps = c === nothing ? Step[] : c.steps
    last_step = isempty(steps) ? nothing : last(steps)
    mode = last_step === nothing ? first(modes(s.store)) : last_step.mode
    repo = last_step === nothing ? "" : last_step.repo
    cti = last_step === nothing ? nothing : last_step.cti
    meta = last_step === nothing ? String(initial_meta) : last_step.meta
    io = IOBuffer()
    print(io, """
    <form action="$(s.prefix)/search" method="get" hx-get="$(s.prefix)/search" hx-target="#steps" hx-swap="beforeend"
          hx-indicator="#waiting" hx-disabled-elt="find button[type=submit]"
          x-data="{ busy: false }" @answering.window="busy = \$event.detail" class="mt-6 space-y-4">
      $(hidden_input("conv", c === nothing ? "" : c.id))
      $(hidden_input("author", author === nothing ? "" : author.id))
      $(view == :alternative ? hidden_input("view", "alternative") : "")
      $(question_box(s, length(steps); view, can_list=author === nothing))
      <div class="flex flex-wrap items-center gap-x-4 gap-y-2 text-sm">
        <span class="text-tenue">$(t("pages.form.how"))</span>
    """)
    for m in modes(s.store)
        print(io, """
            <label class="inline-flex cursor-pointer items-center gap-1.5" title="$(esc(mode_help(m)))">
              <input type="radio" name="mode" value="$m" $(m == mode ? "checked" : "") class="accent-liga">
              <span>$(mode_display_name(m))</span>
            </label>
        """)
    end
    author === nothing && print(io, """<span class="ml-auto flex flex-wrap gap-x-4 gap-y-2">$(repo_selector(s, repo))</span><span class="w-full">$(view == :home ? metadiscipline_on_map(s, meta) : metadiscipline_selector(s, meta))</span><span class="w-full">$(cti_selector(s, cti))</span>""")
    has_dense(s.store) || print(io, """<span class="w-full text-xs text-tenue">$(t("pages.form.dense_pending"))</span>""")
    print(io, """
      </div>
    </form>
    """)
    String(take!(io))
end

"""
The metadisciplines of the document, each with two exits: the same question inside it (a new conversation) and the map
centered on it, to move to the similar ones.
"""
function result_metadisciplines(s, r::Result, p::Step)
    ms = get(s.store.doc_metas, r.document, String[])
    isempty(ms) && return ""
    items = join(("""<span class="inline-flex flex-wrap items-baseline gap-x-2">
          $(meta_chip(s, m))
          <a href="$(s.prefix)/search?$(qs("q" => p.query, "mode" => p.mode, "meta" => m))" class="$LINK_CLASS" title="$(esc(t("pages.card.search_here_title")))">$(t("pages.card.search_here"))</a>
          <a href="$(s.prefix)/map?$(qs("m" => m))" class="$LINK_CLASS" title="$(esc(t("pages.card.neighbors_title")))">$(t("pages.card.neighbors"))</a>
        </span>""" for m in ms), "\n")
    """<div class="mt-2 flex flex-wrap items-baseline gap-x-4 gap-y-1 text-xs"><span class="text-tenue">$(t("pages.meta.label"))</span>$items</div>"""
end

"A document of question `n`, number `num` of the conversation: the anchor `p{n}f{num}` is where the citation [num] leads."
function result_card(s, r::Result, n::Int, num::Int, p::Step)
    measures = String[]
    r.similarity === nothing || push!(measures, t("pages.card.similarity") * " " * string(round(r.similarity; digits=3)))
    r.bm25 === nothing || push!(measures, "BM25 " * string(round(r.bm25; digits=1)))
    shown = is_public(r) || s.show_text
    body = shown && !is_public(r) ? r.text : r.abstract
    long = length(body) > 420
    note = shown || is_public(r) ? "" :
        """<p class="mt-2 text-xs italic text-tenue">$(t("pages.card.matches_in"; section=section_name(r.section)))</p>"""
    # the two phrases of the toggle go inside a JS string of x-text, so they cannot carry a single quote (the TOML keeps them without)
    """
    <li>
      <article id="p$(n)f$num" data-cite="$num" x-data="{ open: false }" class="scroll-mt-4 rounded-xl border border-borde bg-superficie p-4 shadow-sm target:ring-2 target:ring-liga">
        <div class="flex flex-wrap items-center gap-x-3 gap-y-1 text-xs text-tenue">
          <span class="font-mono">$num</span>
          <span class="$CHIP_CLASS">$(esc(r.repo))</span>
          <span>$(esc(section_name(r.section)))</span>
          <span class="ml-auto font-mono tabular-nums">$(esc(join(measures, " · ")))</span>
        </div>
        <h3 class="mt-2 font-medium leading-snug text-fuerte">$(esc(isempty(r.title) ? r.document : r.title))</h3>
        $(isempty(r.citation) ? "" : "<p class=\"mt-0.5 text-xs text-tenue\">$(esc(r.citation))</p>")
        $(isempty(body) ? "" : """<p class="$(long ? "line-clamp-4 " : "")mt-2 whitespace-pre-line text-sm leading-relaxed text-texto" $(long ? ":class=\"{ 'line-clamp-4': !open }\"" : "")>$(esc(body))</p>""")
        $note
        $(result_metadisciplines(s, r, p))
        <div class="mt-3 flex flex-wrap gap-x-5 gap-y-1 text-sm">
          $(long ? "<button type=\"button\" @click=\"open = !open\" class=\"$LINK_CLASS\" x-text=\"open ? '$(t("pages.card.see_less"))' : '$(t("pages.card.see_more"))'\">$(t("pages.card.see_more"))</button>" : "")
          $(safe_link(r.link) ? "<a href=\"$(esc(r.link))\" target=\"_blank\" rel=\"noopener noreferrer\" class=\"text-liga underline underline-offset-4 hover:text-acento\">$(t("pages.card.open_record"))</a>" : "")
        </div>
      </article>
    </li>
    """
end

"""
The box of the answer of step `n`. With `done` the text already comes in the page and answer.js only puts the links on
the citations; without it, it opens the stream of `/answer-stream` and puts the text as it comes.
"""
function answer_box(s, conv::AbstractString, n::Int, base::Int, read::Int, done::Union{Nothing,Answer}; suggestions=String[])
    what = read == 1 ? t("pages.answer.fragment_one"; n=base + 1) : t("pages.answer.fragments_range"; from=base + 1, to=base + read)
    url = done === nothing ? "$(s.prefix)/answer-stream?conv=$conv&amp;step=$n" : ""
    """
    <section x-data="answer('$url', $(base + read))" data-slow="$(esc(slow_notice(s.generator)))" data-suggestions="$(esc(JSON.json(suggestions)))" class="mt-3 rounded-xl border border-liga/30 bg-realce p-4">
      <h3 class="text-xs font-medium uppercase tracking-wide text-acento">$(t("pages.answer.title"))</h3>
      $(done !== nothing ? "" : """<p x-show="state === 'waiting'" class="mt-2 text-sm text-tenue" x-text="waitMessage">$(t("pages.answer.preparing"))</p>
      <p x-show="state === 'reading'" x-cloak class="mt-2 text-sm text-tenue">$(t("pages.answer.reading"; what=what, conversation=n > 1 ? t("pages.answer.and_conversation") : ""))</p>""")
      <div data-text x-show="text" $(done === nothing ? "x-cloak " : "")x-html="html" class="mt-2 whitespace-pre-line text-sm leading-relaxed text-fuerte">$(done === nothing ? "" : esc(done.text))</div>
      <p x-show="state === 'failed'" x-cloak class="mt-2 text-sm text-aviso-texto"><span x-text="notice"></span>
        <button type="button" @click="retry()" class="ml-1 underline underline-offset-4">$(t("pages.answer.retry"))</button></p>
      <div data-suggested x-show="suggestions.length" x-cloak class="mt-4">
        <p class="text-xs font-medium uppercase tracking-wide text-tenue">$(t("pages.answer.follow_up"))</p>
        <ul class="mt-2 space-y-2">
          <template x-for="q in suggestions" :key="q">
            <li><button type="button" @click="ask(q)" x-text="q" class="rounded-lg border border-liga/30 bg-superficie px-3 py-2 text-left text-sm leading-snug text-liga shadow-sm hover:border-liga hover:text-acento"></button></li>
          </template>
        </ul>
        <p class="mt-2 text-xs leading-relaxed text-tenue">$(t("pages.answer.suggested_note"))</p>
      </div>
      $(done !== nothing ? "" : """<noscript><p class="mt-2 text-sm text-tenue">$(t("pages.answer.noscript"))</p></noscript>""")
      <p class="mt-3 text-xs leading-relaxed text-tenue">$(t("pages.answer.generated_by"; name=esc(s.generator.name), what=what, and_previous=n > 1 ? t("pages.answer.and_previous") : "")) <span x-show="note" x-cloak x-text="note"></span></p>
    </section>
    """
end

"How many documents of `rs` fall in each metadiscipline (JSON), to light them on the map (selector.js)."
function count_metadisciplines(s, rs::Vector{Result})
    c = Dict{String,Int}()
    for d in unique(r.document for r in rs), m in get(s.store.doc_metas, d, String[])
        c[m] = get(c, m, 0) + 1
    end
    JSON.json(c)
end

filters_in_words(s, meta, cti, repo) =
    string(isempty(meta) ? "" : " · " * t("pages.filters.meta"; name=esc(metadiscipline_name(s.store, meta))),
           cti === nothing ? "" : " · " * t("pages.filters.cti"; level=esc(lowercase(cti_level_name(first(cti)))), value=esc(prettify(last(cti)))),
           isempty(repo) ? "" : " · " * t("pages.filters.repo"; repo=esc(repo)))

"A step of the conversation: the question, the answer and its foldable sources (open only in the last)."
function step_html(s, conv::AbstractString, n::Int, p::Step; last_one::Bool, base::Int)
    io = IOBuffer()
    print(io, """
    <section id="p$n" data-step data-metadisciplines="$(esc(count_metadisciplines(s, p.results)))" class="scroll-mt-4">
      <h2 class="flex items-baseline gap-3 border-b border-borde pb-2">
        <span class="shrink-0 font-mono text-xs font-medium uppercase tracking-wide text-tenue">$(t("pages.step.question")) $n</span>
        <span class="text-lg font-medium leading-snug text-fuerte">$(esc(p.query))</span>
      </h2>
    """)
    if isempty(p.results)
        print(io, "<div class=\"mt-3\">", notice(t("pages.step.no_results")), "</div>\n</section>\n")
        return String(take!(io))
    end
    if s.generator !== nothing
        read = min(length(p.results), s.generator.fragments)
        if p.answer !== nothing
            print(io, answer_box(s, conv, n, base, p.answer.read > 0 ? p.answer.read : read, p.answer;
                                 suggestions=last_one && n < s.conversations.max_steps ? p.answer.suggestions : String[]))
        elseif last_one
            print(io, answer_box(s, conv, n, base, read, nothing))
        else
            print(io, """<p class="mt-3 text-sm text-tenue">$(t("pages.step.no_answer"))</p>\n""")
        end
    end
    where_ = p.author !== nothing ? " · " * t("pages.step.in_author_output"; name=esc(p.author.name)) : filters_in_words(s, p.meta, p.cti, p.repo)
    timings = String[]
    haskey(p.ms, "encode") && push!(timings, t("pages.timing.encode"; ms=round(Int, p.ms["encode"])))
    haskey(p.ms, "search") && push!(timings, t("pages.timing.search"; ms=round(Int, p.ms["search"])))
    print(io, """
      <details data-sources $(last_one ? "open" : "") class="group mt-3">
        <summary class="cursor-pointer text-sm text-tenue hover:text-acento">
          <span class="font-medium text-acento">$(t("pages.step.sources"; n=n))</span>
          <span class="text-xs"> · $(length(p.results)) · $(esc(lowercase(mode_display_name(p.mode))))$where_$(isempty(timings) ? "" : " · " * join(timings, ", "))</span>
        </summary>
        <ol class="mt-3 space-y-3">
        $(join((result_card(s, x, n, base + i, p) for (i, x) in enumerate(p.results)), "\n"))
        </ol>
      </details>
    </section>
    """)
    String(take!(io))
end

function documents_heading(s, author::Union{Nothing,Author}; view::Symbol=:alternative)
    st = s.store
    total = st.documents > 0 ? " " * t("pages.heading.total"; n=thousands(st.documents), repos=length(st.repos)) : " " * t("pages.heading.total_unknown"; repos=length(st.repos))
    production = author === nothing ? "" : """
      <p class="mt-3 rounded-lg border border-liga/30 bg-realce px-4 py-2 text-sm text-texto">$(t_html("pages.heading.author_scope"; name="""<span class="font-medium text-acento">$(esc(author.name))</span>""",
        count=t(length(author.documents) == 1 ? "pages.heading.document_one" : "pages.heading.document_many"; n=thousands(length(author.documents)))))
        <a href="$(s.prefix)/alternative" class="ml-1 $LINK_CLASS">$(t("pages.heading.search_all"))</a></p>"""
    """
    <header class="mb-6">
      <h1 class="text-2xl font-semibold tracking-tight text-acento sm:text-3xl"><a href="$(home_path(s, view))">$(t("pages.nav.documents"))</a></h1>
      <p class="mt-2 text-sm leading-relaxed text-texto">$(t("pages.heading.intro"))$total$(view == :home && has_metadisciplines(st) ?
        " " * t("pages.heading.map_hint") : "")$(s.generator === nothing ? "" :
        " " * t("pages.heading.answers"; max=s.conversations.max_steps))</p>
      $(s.generator === nothing ? "" : """<p class="mt-2 text-xs leading-relaxed text-tenue">$(t("pages.heading.queue_note"; slow=slow_notice(s.generator)))</p>""")
      $production
      <p class="mt-2 flex flex-wrap gap-x-4 gap-y-1 text-xs">$(view == :home ?
        """<a href="$(s.prefix)/alternative" class="$LINK_CLASS">$(t("pages.heading.alternative"))</a>""" :
        author === nothing && has_metadisciplines(st) ? """<a href="$(s.prefix)/" class="$LINK_CLASS">$(t("pages.heading.back_to_home"))</a>""" : "")</p>
    </header>
    """
end

function documents_view(s, c::Union{Nothing,Conversation}, author::Union{Nothing,Author}, notices::AbstractString=""; meta::AbstractString="")
    steps = c === nothing ? Step[] : c.steps
    conv = c === nothing ? "" : c.id
    title = isempty(steps) ? (author === nothing ? "" : author.name) : first(steps).query
    body = """
    <main id="steps" class="space-y-8">
    $(join((step_html(s, conv, i, p; last_one=i == length(steps), base=fragments_before(c, i)) for (i, p) in enumerate(steps)), "\n"))
    </main>
    <div id="notices" class="mt-4">$notices</div>
    $(search_form(s, c, author; initial_meta=meta))
    <p id="waiting" class="htmx-indicator mt-4 text-sm text-tenue">$(t("pages.searching"))</p>
    <div id="list" class="mt-8"></div>
    """
    page(s, :documents, title, body; heading=documents_heading(s, author))
end

"""
The home page: the conversation on the left and, on the right, the map of metadisciplines (selector.js, on graph.js).
Always in two columns: the map is large to choose and, on choosing, asking or listing, it gets small (without hiding) and
leaves the width to the results; "enlarge the map" or "change on the map" make it large again. Below the map, the card of
the chosen one: description, keywords and neighbors (to change to one of them). After each question or list the
metadisciplines their documents fell in are lit (`data-metadisciplines` of the step or of the list). It starts small if
there is already a metadiscipline or a conversation.
"""
function home_view(s, c::Union{Nothing,Conversation}, notices::AbstractString=""; meta::AbstractString="")
    steps = c === nothing ? Step[] : c.steps
    conv = c === nothing ? "" : c.id
    title = isempty(steps) ? "" : first(steps).query
    m = isempty(steps) ? String(meta) : last(steps).meta
    large = isempty(steps) && isempty(m)
    state = JSON.json(Dict("large" => large, "meta" => m, "name" => isempty(m) ? "" : metadiscipline_name(s.store, m),
                           "color" => metadiscipline_color(s.store, m)))
    data = string(chop(state), ", choose(d) { this.meta = d.id; this.name = d.name; this.color = d.color; this.large = false; ",
                  "this.\$nextTick(() => document.getElementById('q')?.focus()) }, ",
                  "remove() { this.meta = ''; this.name = ''; this.color = ''; window.dispatchEvent(new CustomEvent('meta-cleared')) } }")
    # the classes of the two sizes go complete here so that Tailwind finds them, and only in :class: Alpine
    # adds and removes those of :class but always leaves those of the attribute class
    width_l, width_s = "lg:w-[56%]", "lg:w-1/3"
    height_l, height_s = "h-[60vh] lg:h-[calc(100vh-9rem)]", "h-[34vh] lg:h-[58vh]"
    if !has_metadisciplines(s.store)
        body = """
        $(documents_heading(s, nothing; view=:home))
        <main id="steps" class="space-y-8">
        $(join((step_html(s, conv, i, p; last_one=i == length(steps), base=fragments_before(c, i)) for (i, p) in enumerate(steps)), "\n"))
        </main>
        <div id="notices" class="mt-4">$notices</div>
        $(search_form(s, c, nothing; initial_meta=m, view=:alternative))
        <p id="waiting" class="htmx-indicator mt-4 text-sm text-tenue">$(t("pages.searching"))</p>
        <div id="list" class="mt-8"></div>
        """
        return page(s, :documents, title, body)
    end
    map_html = """
      <aside id="selector-map" data-prefix="$(s.prefix)" data-meta="$(esc(m))" aria-label="$(t("pages.selector.aria"))"
             class="order-1 w-full shrink-0 transition-[width] duration-300 lg:sticky lg:top-4 lg:order-2"
             :class="large ? '$width_l' : '$width_s'">
        <div class="flex items-center gap-3">
          <input type="search" id="selector-filter" placeholder="$(esc(t("pages.selector.filter_placeholder")))" aria-label="$(esc(t("pages.selector.filter_aria")))"
                 class="min-w-0 flex-1 rounded-lg border border-borde bg-superficie px-3 py-2 text-sm text-fuerte placeholder:text-tenue focus:border-liga focus:outline-none focus:ring-2 focus:ring-liga/30">
          <button type="button" @click="large = !large" class="shrink-0 text-sm $LINK_CLASS" x-text="large ? '$(t("pages.selector.smaller"))' : '$(t("pages.selector.larger"))'">$(large ? t("pages.selector.smaller") : t("pages.selector.larger"))</button>
        </div>
        <div class="relative mt-2">
          <canvas id="selector-canvas" class="w-full rounded-xl border border-borde bg-superficie" :class="large ? '$height_l' : '$height_s'"
                  aria-label="$(esc(t("pages.selector.canvas_aria")))"></canvas>
          <div id="selector-tooltip" class="pointer-events-none absolute hidden max-w-xs rounded bg-barra px-2 py-1 text-xs leading-snug text-sobre-barra"></div>
        </div>
        <p id="selector-legend" class="mt-1 hidden text-xs leading-relaxed text-texto"></p>
        <div id="selector-card" class="mt-3 hidden rounded-xl border border-borde bg-superficie p-4 text-sm"></div>
        <p x-show="large" $(large ? "" : "x-cloak") class="mt-1 text-xs leading-relaxed text-tenue">$(t("pages.selector.help"))
          <a href="$(SITE_URL)metodo.html#meta-disciplinas" target="_blank" rel="noopener" class="$LINK_CLASS">$(t("pages.selector.how_made"))</a>.</p>
      </aside>"""
    body = """
    <div x-data="$(esc(data))" @meta-chosen.window="choose(\$event.detail)" @map-smaller.window="large = false"
         class="flex flex-col gap-6 lg:flex-row lg:items-start">
      <div class="order-2 min-w-0 flex-1 lg:order-1">
        $(documents_heading(s, nothing; view=:home))
        <main id="steps" class="space-y-8">
        $(join((step_html(s, conv, i, p; last_one=i == length(steps), base=fragments_before(c, i)) for (i, p) in enumerate(steps)), "\n"))
        </main>
        <div id="notices" class="mt-4">$notices</div>
        $(search_form(s, c, nothing; initial_meta=m, view=:home))
        <p id="waiting" class="htmx-indicator mt-4 text-sm text-tenue">$(t("pages.searching"))</p>
        <div id="list" class="mt-8"></div>
      </div>
      $map_html
    </div>
    """
    page(s, :documents, title, body; width="max-w-[96rem]", scripts=["vendor/d3.min.js", "graph.js", "selector.js"])
end

"""
Only list (`/list`): up to LIST_MAX documents with the filters of the form, without a written answer or a conversation
(`list_documents` in corpus_store.jl). With htmx it returns the list for `#list`; without htmx, the page with it.
"""
function page_list(req::HTTP.Request)
    s = SERVICE[]
    view = view_of(req)
    html = try
        p = parse_request(req, s; no_query=true)
        isempty(p.author) || throw(RequestError(t("pages.list.not_in_author")))
        secs = @elapsed rs, order = Base.acquire(s.slots) do
            list_documents(s.store, p.q; mode=p.mode, repo=p.repo, cti=p.cti, meta=p.meta)
        end
        log_line("list mode=", p.mode, isempty(p.q) ? " no query" : "", " results=", length(rs), " ms=", round(Int, 1000secs))
        list_html(s, rs, order, filters_in_words(s, p.meta, p.cti, p.repo))
    catch e
        e isa ListError || e isa RequestError || e isa EncoderError || rethrow()
        notice(e isa EncoderError ? t("pages.notice.encoder_down") : e.msg)
    end
    is_htmx(req) && return Oxygen.html(html; headers=HTML_HEADERS)
    d = Dict(query_pairs(req))
    meta = get(d, "meta", "")
    haskey(s.store.meta_docs, meta) || (meta = "")
    pag = view == :alternative ? documents_view(s, nothing, nothing; meta) : home_view(s, nothing; meta)
    Oxygen.html(replace(pag, """<div id="list" class="mt-8"></div>""" => """<div id="list" class="mt-8">$html</div>"""; count=1); headers=HTML_HEADERS)
end

"The list: a row per document, with its link to the repository of origin and its metadisciplines."
function list_html(s, rs::Vector{Result}, order::AbstractString, filters::AbstractString)
    isempty(rs) && return notice(t("pages.list.empty"))
    io = IOBuffer()
    print(io, """
    <section aria-label="$(esc(t("pages.list.aria")))" data-metadisciplines="$(esc(count_metadisciplines(s, rs)))" class="rounded-xl border border-borde bg-superficie p-4 shadow-sm">
      <div class="flex flex-wrap items-baseline gap-x-3 gap-y-1 border-b border-borde pb-2">
        <h2 class="font-medium text-acento">$(t("pages.list.title"; n=length(rs)))</h2>
        <span class="text-xs text-tenue">$(esc(order))$filters</span>
        <button type="button" onclick="this.closest('#list').innerHTML = ''" class="ml-auto text-xs $LINK_CLASS">$(t("pages.list.close"))</button>
      </div>
      <p class="mt-2 text-xs text-tenue">$(t("pages.list.note"; max=LIST_MAX))</p>
      <ol class="mt-2 divide-y divide-borde">
    """)
    for (i, r) in enumerate(rs)
        title = esc(isempty(r.title) ? r.document : r.title)
        link = safe_link(r.link) ? """<a href="$(esc(r.link))" target="_blank" rel="noopener noreferrer" class="font-medium text-fuerte hover:text-acento hover:underline">$title</a>""" :
            """<span class="font-medium text-fuerte">$title</span>"""
        chips = join((meta_chip(s, m) for m in get(s.store.doc_metas, r.document, String[])), " ")
        print(io, """
        <li class="flex gap-3 py-2 text-sm">
          <span class="w-7 shrink-0 pt-0.5 text-right font-mono text-xs text-tenue">$i</span>
          <div class="min-w-0">
            <p class="leading-snug">$link</p>
            <p class="mt-0.5 text-xs text-tenue">$(esc(r.repo))$(isempty(r.citation) ? "" : " · " * esc(r.citation))</p>
            $(isempty(chips) ? "" : """<p class="mt-1 flex flex-wrap gap-1 text-xs">$chips</p>""")
          </div>
        </li>
        """)
    end
    print(io, "  </ol>\n</section>\n")
    String(take!(io))
end

no_conversation_notice(s) = """<p role="alert" class="rounded-lg border border-aviso-borde bg-aviso-fondo px-4 py-3 text-sm text-aviso-texto">$(esc(t("pages.no_conversation"))) <a href="$(s.prefix)/" class="underline underline-offset-4">$(t("pages.start_new_conversation"))</a></p>"""

"""
Documents in the `view` (:home or :alternative): the cover page, a live conversation (`?conv=`) or, only in the
alternative, an author's output (`?author=`; on the home page it also leads to the alternative).
"""
function documents_page(req::HTTP.Request, view::Symbol)
    s = SERVICE[]
    d = Dict(query_pairs(req))
    c, notice_, status = nothing, "", 200
    if haskey(d, "conv")
        c = live_conversation(s.conversations, d["conv"])
        c === nothing && (notice_ = no_conversation_notice(s))
    end
    au = c !== nothing && !isempty(c.steps) ? last(c.steps).author : nothing
    if au === nothing && !isempty(get(d, "author", ""))
        au = author(s.store, d["author"])
        au === nothing && ((notice_, status) = (notice(t("pages.notice.author_not_found")), 404))
    end
    meta = String(strip(get(d, "meta", "")))
    haskey(s.store.meta_docs, meta) || (meta = "")
    pag = view == :home && au === nothing ? home_view(s, c, notice_; meta) : documents_view(s, c, au, notice_; meta)
    Oxygen.html(pag; status, headers=HTML_HEADERS)
end
page_home(req::HTTP.Request) = documents_page(req, :home)
page_alternative(req::HTTP.Request) = documents_page(req, :alternative)

"""
A question: adds the step to the conversation (`conv`) or to a new one. With htmx it returns only the step, plus what
changes outside it; without htmx it sends to the page of the conversation, so that reloading it does not repeat the question.
"""
function page_search(req::HTTP.Request)
    s = SERVICE[]
    htmx = is_htmx(req)
    view = view_of(req)
    msg, status = "", 200
    try
        p = parse_request(req, s)
        c, n = new_step!(s, p)             # writing does not start here: the page asks for it on opening the stream
        where_to = "$(home_path(s, view))?conv=$(c.id)"
        htmx || return HTTP.Response(303, ["Location" => where_to * "#p$n", HTML_HEADERS...])
        body = string(step_html(s, c.id, n, c.steps[n]; last_one=true, base=fragments_before(c, n)),
                      question_box(s, n; oob=true, view, can_list=isempty(p.author)), hidden_input("conv", c.id; oob=true),
                      """<div id="notices" hx-swap-oob="true" class="mt-4"></div>""")
        return Oxygen.html(body; headers=[HTML_HEADERS..., (isempty(p.conv) ? "HX-Push-Url" : "HX-Replace-Url") => where_to])
    catch e
        if e isa RequestError
            msg, status = notice(e.msg), 400
        elseif e isa EncoderError
            msg, status = notice(t("pages.notice.encoder_down")), 503
        elseif e isa StepLimit
            msg, status = notice(t("pages.notice.step_limit"; n=e.max)), 409
        elseif e isa NoConversation
            msg, status = no_conversation_notice(s), 404
        else
            rethrow()
        end
    end
    # htmx does not change the page with 4xx or 5xx responses: the notices go with 200 and to their place
    htmx ? Oxygen.html(msg; headers=[HTML_HEADERS..., "HX-Retarget" => "#notices", "HX-Reswap" => "innerHTML"]) :
           Oxygen.html(view == :alternative ? documents_view(s, nothing, nothing, msg) : home_view(s, nothing, msg); status, headers=HTML_HEADERS)
end

# ---------------------------------------------------------------------------------------------------------
# Authors and references: a form and a list

function list_form(s, route, q, repo, example, button)
    """
    <form action="$(s.prefix)$route" method="get" class="space-y-3">
      <div class="flex gap-2">
        <label for="q" class="sr-only">$(t("pages.list_form.label"))</label>
        <input id="q" name="q" type="search" required maxlength="$MAX_QUERY" autocomplete="off" value="$(esc(q))" placeholder="$(esc(example))" class="$FIELD_CLASS">
        <button type="submit" class="$BUTTON_CLASS">$button</button>
      </div>
      <div class="text-sm">$(repo_selector(s, repo))</div>
    </form>
    """
end

function list_params(req, s)
    d = Dict(query_pairs(req))
    q = String(strip(get(d, "q", "")))
    repo = String(strip(get(d, "repo", "")))
    (isempty(repo) || repo in s.store.repos) || (repo = "")
    first(q, MAX_QUERY), repo
end

chips(xs; n=8) = join(("""<span class="$CHIP_CLASS">$(esc(string(x)))</span>""" for x in first(xs, n)), " ")

function page_authors(req::HTTP.Request)
    s = SERVICE[]
    q, repo = list_params(req, s)
    io = IOBuffer()
    print(io, list_form(s, "/authors", q, repo, t("pages.authors.example"), t("pages.list_form.search")))
    if !isempty(q)
        authors, ms = Base.acquire(() -> search_authors(s.store, q; repo, k=20), s.slots)
        print(io, """<p class="mt-6 text-xs text-tenue">$(t("pages.authors.summary"; n=length(authors), ms=round(Int, ms)))</p><ol class="mt-3 space-y-3">""")
        isempty(authors) && print(io, "<li>", notice(t("pages.authors.none")), "</li>")
        for a in authors
            n = Int(dget(a, "author.documents", 0))
            print(io, """
            <li class="rounded-xl border border-borde bg-superficie p-4 shadow-sm">
              <div class="flex flex-wrap items-baseline gap-x-3 gap-y-1">
                <h3 class="font-medium text-fuerte">$(esc(string(dget(a, "author.name"))))</h3>
                <span class="text-xs text-tenue">$(thousands(n)) $(t(n == 1 ? "pages.authors.document_one" : "pages.authors.document_many")) · $(esc(string(dget(a, "author.role", ""))))</span>
                <span class="ml-auto font-mono text-xs text-tenue">BM25 $(round(dget(a, "author.score"); digits=1))</span>
              </div>
              <p class="mt-2 flex flex-wrap gap-1 text-xs">$(chips(dget(a, "author.repos")))</p>
              $(isempty(dget(a, "author.keywords")) ? "" : """<p class="mt-2 text-xs leading-relaxed text-texto"><span class="text-tenue">$(t("pages.authors.topics"))</span> $(esc(join(first(dget(a, "author.keywords"), 10), " · ")))</p>""")
              $(isempty(dget(a, "author.coauthors")) ? "" : """<p class="mt-1 text-xs leading-relaxed text-texto"><span class="text-tenue">$(t("pages.authors.coauthors"))</span> $(esc(join(first(dget(a, "author.coauthors"), 8), " · ")))</p>""")
              <p class="mt-3 text-sm"><a href="$(s.prefix)/alternative?$(qs("author" => dget(a, "author.id")))" class="$LINK_CLASS">$(t("pages.authors.search_output"))</a></p>
            </li>
            """)
        end
        print(io, "</ol>")
    end
    heading = """
    <header class="mb-6">
      <h1 class="text-2xl font-semibold tracking-tight text-acento sm:text-3xl"><a href="$(s.prefix)/authors">$(t("pages.nav.authors"))</a></h1>
      <p class="mt-2 text-sm leading-relaxed text-texto">$(t("pages.authors.intro"))</p>
    </header>
    """
    Oxygen.html(page(s, :authors, q, String(take!(io)); heading); headers=HTML_HEADERS)
end

function page_references(req::HTTP.Request)
    s = SERVICE[]
    q, repo = list_params(req, s)
    io = IOBuffer()
    print(io, list_form(s, "/references", q, repo, t("pages.references.example"), t("pages.list_form.search")))
    if !isempty(q)
        docs, ms = Base.acquire(() -> search_references(s.store, q; repo, k=20), s.slots)
        print(io, """<p class="mt-6 text-xs text-tenue">$(t("pages.references.summary"; n=length(docs), ms=round(Int, ms)))</p><ol class="mt-3 space-y-3">""")
        isempty(docs) && print(io, "<li>", notice(t("pages.references.none")), "</li>")
        for d in docs
            print(io, """
            <li class="rounded-xl border border-borde bg-superficie p-4 shadow-sm">
              <div class="flex flex-wrap items-center gap-x-3 gap-y-1 text-xs text-tenue">
                <span class="$CHIP_CLASS">$(esc(first(split(d.document, ':'))))</span>
                <span>$(t("pages.references.count"; n=thousands(d.total)))</span>
                <span class="ml-auto font-mono">BM25 $(round(d.bm25; digits=1))</span>
              </div>
              <h3 class="mt-2 font-medium leading-snug text-fuerte">$(esc(isempty(d.title) ? d.document : d.title))</h3>
              $(isempty(d.citation) ? "" : "<p class=\"mt-0.5 text-xs text-tenue\">$(esc(d.citation))</p>")
              $(isempty(d.matching) ? "" : """<ul class="mt-3 space-y-1.5 border-l-2 border-liga/30 pl-3 text-sm leading-snug text-texto">$(join(("<li>$(esc(first(r, 400)))</li>" for r in d.matching), ""))</ul>""")
              $(safe_link(d.link) ? """<p class="mt-3 text-sm"><a href="$(esc(d.link))" target="_blank" rel="noopener noreferrer" class="text-liga underline underline-offset-4 hover:text-acento">$(t("pages.card.open_record"))</a></p>""" : "")
            </li>
            """)
        end
        print(io, "</ol>")
    end
    heading = """
    <header class="mb-6">
      <h1 class="text-2xl font-semibold tracking-tight text-acento sm:text-3xl"><a href="$(s.prefix)/references">$(t("pages.nav.references"))</a></h1>
      <p class="mt-2 text-sm leading-relaxed text-texto">$(t("pages.references.intro"))</p>
    </header>
    """
    Oxygen.html(page(s, :references, q, String(take!(io)); heading); headers=HTML_HEADERS)
end

# ---------------------------------------------------------------------------------------------------------
# The map of the metadisciplines: the graph (ui/common/map.js, D3 on canvas) to see them and navigate.

function page_map(req::HTTP.Request)
    s = SERVICE[]
    has_metadisciplines(s.store) || return Oxygen.html(page(s, :map, t("pages.map.title"), notice(t("pages.map.none"))); status=404, headers=HTML_HEADERS)
    heading = """
    <header class="mb-4">
      <h1 class="text-2xl font-semibold tracking-tight text-acento sm:text-3xl">$(t("pages.map.heading"))</h1>
      <p class="mt-2 text-sm leading-relaxed text-texto">$(t("pages.map.intro"))
        <a href="$(SITE_URL)metodo.html#meta-disciplinas" target="_blank" rel="noopener" class="$LINK_CLASS">$(t("pages.map.how_made"))</a>.</p>
    </header>
    """
    body = """
    <div class="lg:grid lg:grid-cols-[minmax(0,1fr)_20rem] lg:gap-6" data-prefix="$(s.prefix)" id="map-root">
      <div class="relative">
        <input type="search" id="map-filter" placeholder="$(esc(t("pages.selector.filter_placeholder")))" aria-label="$(esc(t("pages.selector.filter_aria")))"
               class="mb-2 $FIELD_CLASS">
        <canvas id="map" class="h-[70vh] w-full rounded-xl border border-borde bg-superficie" aria-label="$(esc(t("pages.map.canvas_aria")))"></canvas>
        <p id="map-tooltip" class="pointer-events-none absolute hidden rounded bg-barra px-2 py-1 text-xs text-sobre-barra"></p>
      </div>
      <aside id="map-panel" class="mt-4 rounded-xl border border-borde bg-superficie p-4 text-sm lg:mt-0">
        <p class="text-tenue">$(t("pages.js.pick"))</p>
      </aside>
    </div>
    <noscript>$(notice(t("pages.map.noscript")))</noscript>
    """
    Oxygen.html(page(s, :map, t("pages.map.title"), body; heading, scripts=["vendor/d3.min.js", "graph.js", "map.js"], width="max-w-6xl"); headers=HTML_HEADERS)
end

# ---------------------------------------------------------------------------------------------------------
# The stream of the written answer of a step (server-sent events), that of AmbientalWeb:
#   wait, reading, busy, text, done {note, cited, suggestions}, fail; the lines that start with ":" are heartbeats.
# (Until the translation these were espera, leyendo, saturado, texto, fin and falla.)

sse_event(name, data) = string("event: ", name, "\ndata: ", JSON.json(data), "\n\n")

# The generator reports its state with a symbol; the page names the event (answer.js listens to these names).
const SSE_STATE_EVENTS = Dict(:waiting => "wait", :reading => "reading", :saturated => "busy")

function answer_stream(stream::HTTP.Stream)
    s = SERVICE[]
    HTTP.setheader(stream, "Content-Type" => "text/event-stream; charset=utf-8")
    HTTP.setheader(stream, "Cache-Control" => "no-store")
    HTTP.setheader(stream, "X-Accel-Buffering" => "no")
    HTTP.startwrite(stream)
    function send(text)
        try
            write(stream, text)
        catch
            throw(ClientGone())
        end
        nothing
    end
    t0 = time()
    try
        g = s.generator
        d = Dict(query_pairs(stream.message))
        c = g === nothing ? nothing : live_conversation(s.conversations, get(d, "conv", ""))
        n = something(tryparse(Int, get(d, "step", "")), 0)
        if c === nothing || !(1 <= n <= length(c.steps)) || isempty(c.steps[n].results)
            send(sse_event("fail", t("pages.stream.gone")))
        elseif c.steps[n].answer !== nothing                  # it was already written (the page was reloaded)
            send(sse_event("text", c.steps[n].answer.text))
            send(sse_event("done", Dict("note" => "", "cited" => c.steps[n].answer.cited,
                                        "suggestions" => n < s.conversations.max_steps ? c.steps[n].answer.suggestions : String[])))
        else
            p = c.steps[n]
            r = write_answer(g, p.query, p.results; base=fragments_before(c, n), history=history(s.conversations, c, n),
                             suggest=n < s.conversations.max_steps,
                             on_chunk=x -> send(sse_event("text", x)),
                             on_state=(e, k) -> send(e === :heartbeat ? ": heartbeat\n\n" : sse_event(get(SSE_STATE_EVENTS, e, String(e)), k)))
            set_answer!(s.conversations, p, r)
            log_line(r, time() - t0, n)
            send(sse_event("done", Dict("note" => r.cached ? "" : t("pages.stream.written_in"; s=round(Int, time() - t0)),
                                        "cited" => r.cited, "suggestions" => r.suggestions)))
        end
    catch e
        if e isa ClientGone
            log_line("answer cancelled: the visitor left after ", round(Int, time() - t0), " s")
        else
            e isa GeneratorBusy && log_line("answer rejected: the queue is full (", s.generator.max_queue, ")")
            msg = e isa GeneratorBusy ? t("pages.stream.busy"; slow=slow_notice(s.generator)) : t("pages.stream.unavailable")
            (e isa GeneratorBusy || e isa GeneratorError) || @error "error while writing the answer" exception = (e, catch_backtrace())
            e isa GeneratorError && @warn "generator" reason = e.msg
            try
                send(sse_event("fail", msg))
            catch
            end
        end
    end
    flush(stdout)
    HTTP.Response(200)        # no body: Oxygen would write "null" at the end of the stream if `nothing` is returned
end
