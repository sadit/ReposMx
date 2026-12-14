# HTTP test of the web demo, with the service up (web/serve.sh), without asking the model for anything: what every demo
# checks (RAGWebApps.HTTPChecks: /api/health with the versions record, the language, the limits and the reading quota of
# rag.toml; the footer with the disclaimer; the headers of the pages; that the common files are only the kit's) and this
# demo's own: its pages, a search and a list in each mode, the authors and the references, the parameters it rejects
# (`k`, now `reading` or `list_size`) and that what a visitor types comes out escaped. The written answer is not asked
# for (each answer is a call to the external API): the page only has to bring its box and its stream.
# Usage: julia +1.13 --project=web web/test.jl [http://127.0.0.1:8790/reposmx] [rag.toml]
#   With accounts on, the written answer needs an identity: RAGWEBAPPS_TEST_ACCOUNT=<a TOML with the test account's key,
#   mode 600> (the shared server's: Portero-Demos/servidor/data/test-account.toml). Without it the test creates no guest.
#   rag.toml: the one the instance serves (server.toml [[systems]] config), if not this folder's
using HTTP, JSON, URIs
using RAGWebApps.HTTPChecks

const BASE = rstrip(length(ARGS) > 0 ? ARGS[1] : "http://127.0.0.1:8790/reposmx", '/')
start!(BASE; app_dir=@__DIR__, config=length(ARGS) > 1 ? ARGS[2] : joinpath(@__DIR__, "rag.toml"))
const PROJECT = project_toml()
const LANG = ui_lang_of()

section("health")
s = check_health()
check(PROJECT["users"]["guest"]["reading_quota"] == 6, "a guest reads 6 fragments per question")
home = body(get_("/"))
check_footer(home, s)
D = PROJECT["disclaimer"][LANG]
check(s["generator"] === nothing || occursin(strip(D["external"]), home), "with a generator outside, the footer says the question goes to an external service")
check_html_headers("/")

section("pages")
for (route, what) in (("/", "documents"), ("/alternative", "documents, alternative view"), ("/authors?q=garcia", "authors"),
                      ("/references?q=agua", "references"), ("/map", "the map of the metadisciplines"))
    r = get_(route)
    check(r.status == 200 && occursin("<nav", body(r)) && occursin("aria-current=\"page\"", body(r)), "$route: $what, with the top bar and its tab marked")
end
check(occursin("data-prefix=\"" * replace(BASE, r"^https?://[^/]+" => "") * "\"", home), "the page says its mount in <body data-prefix>")

section("search and lists")
for mode in ("dense", "bm25")
    d = data("/api/search?q=" * escapeuri("calidad del agua potable") * "&mode=$mode")
    check(!isempty(d["results"]) && length(d["results"]) <= PROJECT["users"]["guest"]["reading_quota"] && d["allotment"]["reading"] <= 6,
          "/api/search in $mode: $(length(d["results"])) fragments, at most the guest's quota")
end
r = get_("/search?q=" * escapeuri("agua potable"); redirect=false)
loc = HTTP.header(r.headers, "Location", "")
check(r.status == 303 && occursin("conv=", loc), "a question without htmx sends to the page of its conversation")
if !isempty(loc)
    c = body(HTTP.get(startswith(loc, "http") ? loc : replace(BASE, r"(^https?://[^/]+).*" => s"\1") * loc, auth(); status_exception=false))
    check(occursin("id=\"p1f1\"", c), "the conversation page shows the sources of the question")
    check(s["generator"] === nothing || (occursin("/answer-stream?conv=", c) && occursin(tr("core.answer.title"), c)),
          "and the box of the written answer with its stream (not opened here)")
end
a = data("/api/authors?q=garcia")
check(!isempty(get(a, "authors", [])), "/api/authors finds authors")
check(get_("/api/search?q=agua&k=3").status == 400, "the old parameter k: 400 (it is `reading` now)")
check(get_("/api/authors?q=garcia&k=3").status == 400, "and in the lists too (it is `list_size`)")

section("exporting and sharing (RAGWebApps)")
check_export_and_share("")                     # no example sessions here

section("errors and escaping")
check(get_("/api/search").status == 400, "without a query: 400")
check_escaped("/references?q=" * escapeuri("<script>alert(1)</script>"))
check_gone(("/docs", "/metrics", "/api/buscar?q=agua", "/autores", "/estaticos/htmx.min.js"), "no /docs, no /metrics and no old (Spanish) routes")
check_kit_static()

finish()
