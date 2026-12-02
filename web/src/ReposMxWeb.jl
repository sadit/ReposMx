"""
Search demo of ReposMx (docs/plan-rag-web.md, phase 2): a single Julia process with ReposMx's embedded index, the
queries encoded by Ollama, the answer written by a model (the Qwen API of the RAG Ambiental) and Oxygen for the two
faces. It is AmbientalWeb (~/Projects/Legistlan/RAG-Medio-Ambiente/system/web) with another corpus:

- `i18n.jl`: everything the visitor reads and every instruction sent to the model, per language (`ui/<lang>/`).
- `project.jl`: what is particular to ReposMx (`rag.toml`): its settings, the names its data uses (the data handler) and
  the limits per user, session and service.
- `corpus_store.jl`: opens the index and searches documents, authors and references; it knows nothing of HTTP.
- `generator.jl`: the answer written with the fragments found.
- `conversation.jl`: the conversations (steps of question, search and answer).
- `api.jl`: JSON face (`/api/...`).
- `pages.jl`: HTML face (htmx, Alpine.js, Tailwind).

Started with `web/serve.sh`. It listens only on 127.0.0.1; the gateway (portero) publishes it outward. It never serves
the files of our copy: it cites the sources with their metadata and the link to their record.
"""
module ReposMxWeb

using ReposMx, SimilaritySearchEngine, JSON, HTTP, URIs, SHA, Dates, Unicode
import Oxygen
import TOML

include("i18n.jl")
include("project.jl")
include("corpus_store.jl")
include("generator.jl")
include("conversation.jl")

struct Service
    store::CorpusStore
    generator::Union{Nothing,Generator}  # `nothing`: search only
    conversations::Conversations
    prefix::String                       # "" or "/reposmx": under which path the demo lives
    slots::Base.Semaphore                # simultaneous searches
    show_text::Bool                      # show the text of the parts of the full text (no: the user's decision)
    versions::Dict{String,String}        # static file (path relative to ui/common) -> short fingerprint, so the browser keeps it without expiring
    started::DateTime
end
const SERVICE = Ref{Service}()

__init__() = load_project!()          # the settings and data names are needed by anything that opens the store

include("api.jl")
include("pages.jl")

# The old (Spanish) routes keep answering: a 308 to the new one, with a relative `Location` (the new names live in
# the same folder as the old ones) and the same query string.
const OLD_ROUTES = ["/buscar" => "search", "/autores" => "authors", "/referencias" => "references", "/lista" => "list",
                    "/alternativa" => "alternative", "/mapa" => "map", "/redaccion" => "answer-stream",
                    "/api/buscar" => "search", "/api/responder" => "answer", "/api/conversacion" => "conversation",
                    "/api/autores" => "authors", "/api/referencias" => "references", "/api/colecciones" => "collections",
                    "/api/metadisciplinas" => "metadisciplines", "/api/salud" => "health"]
# the old static files, in their new places (the vendor libraries moved into a folder)
const OLD_STATIC = Dict("htmx.min.js" => "vendor/htmx.min.js", "alpine.min.js" => "vendor/alpine.min.js", "d3.min.js" => "vendor/d3.min.js",
                        "estilo.css" => "style.css", "grafo.js" => "graph.js", "mapa.js" => "map.js", "redaccion.js" => "answer.js",
                        "selector.js" => "selector.js")

query_suffix(req::HTTP.Request) = (q = URI(req.target).query; isempty(q) ? "" : "?" * q)
redirect(location::AbstractString) = HTTP.Response(308, ["Location" => location])

function routes(static_dir::AbstractString)
    Oxygen.get(guarded(api_search), "/api/search")
    Oxygen.get(guarded(api_answer), "/api/answer")
    Oxygen.get(guarded(api_conversation), "/api/conversation")
    Oxygen.get(guarded(api_authors), "/api/authors")
    Oxygen.get(guarded(api_references), "/api/references")
    Oxygen.get(guarded(api_collections), "/api/collections")
    Oxygen.get(guarded(api_metadisciplines), "/api/metadisciplines")
    Oxygen.get(guarded(page_map, fail_html), "/map")
    Oxygen.get(guarded(api_health), "/api/health")
    Oxygen.get(guarded(page_home, fail_html), "/")
    Oxygen.get(guarded(page_alternative, fail_html), "/alternative")
    Oxygen.get(guarded(page_list, fail_html), "/list")
    Oxygen.get(guarded(page_search, fail_html), "/search")
    Oxygen.get(guarded(page_authors, fail_html), "/authors")
    Oxygen.get(guarded(page_references, fail_html), "/references")
    Oxygen.stream(answer_stream, "/answer-stream")
    Oxygen.staticfiles(static_dir, "static"; headers=["Cache-Control" => "public, max-age=31536000, immutable"])
    # the old names
    for (old, new) in OLD_ROUTES
        Oxygen.get(req -> redirect(new * query_suffix(req)), old)
    end
    Oxygen.get("/estaticos/{file}") do req::HTTP.Request, file::String
        redirect("../static/" * get(OLD_STATIC, file, file) * query_suffix(req))
    end
end

"Fingerprint of every file under `dir`, by its path relative to it (with `/`: \"vendor/htmx.min.js\")."
function static_versions(dir::AbstractString)
    out = Dict{String,String}()
    for (root, _, files) in walkdir(dir), f in files
        path = joinpath(root, f)
        out[replace(relpath(path, dir), '\\' => '/')] = bytes2hex(sha1(read(path)))[1:10]
    end
    out
end

"""
    main()

The project's particulars (settings, the data's names, limits) are in `web/rag.toml` (another file: `REPOSMX_RAG_CONFIG`); the
environment variables below that set a limit override the file.

Configuration by environment variables: `REPOSMX_LANG` (the language of the UI, `web/ui/<lang>/`; `es`),
`REPOSMX_PORT` (8790), `REPOSMX_PREFIX` (`/reposmx`; empty to serve at the root), `REPOSMX_ROOT` (the root of the
repository), `REPOSMX_DATA` (`data/repos`), `REPOSMX_INDEX` (`data/index`), `REPOSMX_CONCURRENT` (simultaneous
searches, 16), `OLLAMA_URL` (`http://127.0.0.1:11434`), `OLLAMA_MODEL` (`qwen3-embedding:0.6b-fp16`),
`REPOSMX_FRAGMENTS` (how many the generator reads, 6), `REPOSMX_STEPS` (questions per conversation, 6),
`REPOSMX_QUEUE` (answers being written or waiting, 8), `REPOSMX_SUGGESTIONS` (follow-up questions, 3) and
`REPOSMX_SHOW_TEXT` (`1` to show the text of the parts of the full text; by default only that of the record is shown).

The generator: `REPOSMX_GENERATOR_API` (the base of an OpenAI-compatible API), `REPOSMX_GENERATOR` (the model; `0`
or empty to serve only the search), `REPOSMX_GENERATOR_KEY`, `REPOSMX_GENERATOR_NAME` (what it is called on the page),
`REPOSMX_GENERATOR_EXTRA` (a JSON object with extra fields; by default `{"enable_thinking": false}`) and
`REPOSMX_WRITERS` (answers at once, 1). `serve.sh` takes them from `data/web/generator.env`, outside git.
(The launcher passes the threads: `REPOSMX_THREADS`, 16.)

The vectors are not checked at startup (the user's decision, 2026-11-26): the encoder is compared once with Colab
before encoding (colab/codifica_cli.sh) and the quality is measured in the evaluation (phase 3).
"""
function main()
    load_ui!()                                   # before anything that uses strings
    check_strings(@__DIR__)
    load_project!()                              # again: the environment may have changed since the module loaded
    check_data_names(@__DIR__)
    limits = LIMITS[]
    root = get(ENV, "REPOSMX_ROOT", dirname(dirname(@__DIR__)))
    port = parse(Int, get(ENV, "REPOSMX_PORT", "8790"))
    prefix = String(rstrip(get(ENV, "REPOSMX_PREFIX", "/reposmx"), '/'))
    (isempty(prefix) || startswith(prefix, "/")) || error("REPOSMX_PREFIX must start with /")
    static_dir = common_dir()
    println("ReposMxWeb on Julia ", VERSION, " with ", Threads.nthreads(), " threads, language ", LANG[])
    println("project: ", project_name(), " (", PROJECT_FILE[], "); users ",
            limits.users_enabled ? "on" : "off (the limits of [users] are not enforced yet)")

    steps = limits.max_steps
    conversations = Conversations(; max_steps=steps)

    generator = nothing
    gen_api = String(rstrip(strip(get(ENV, "REPOSMX_GENERATOR_API", "")), '/'))
    gen_model = strip(get(ENV, "REPOSMX_GENERATOR", ""))
    if !isempty(gen_api) && !(gen_model in ("", "0"))
        extra = strip(get(ENV, "REPOSMX_GENERATOR_EXTRA", "{\"enable_thinking\": false}"))
        extra = Dict{String,Any}(String(k) => v for (k, v) in JSON.parse(extra))
        generator = Generator(gen_api, gen_model; api=:openai, name=get(ENV, "REPOSMX_GENERATOR_NAME", gen_model),
                              key=strip(get(ENV, "REPOSMX_GENERATOR_KEY", "")), extra,
                              fragments=limits.fragments, max_queue=limits.answer_queue,
                              suggestions=limits.suggestions, concurrent=limits.writers, max_silence=120)
        try
            secs = @elapsed probe_generator(generator)
            println("generator: ", generator.model, " at ", generator.url, ", reads ", generator.fragments, " fragments, ", generator.concurrent,
                    " at once (", round(secs; digits=1), " s the first answer)")
        catch e
            e isa GeneratorError || rethrow()
            @warn "no generator: serving only the search" reason = e.msg
            generator = nothing
        end
    else
        println("no generator (REPOSMX_GENERATOR_API or REPOSMX_GENERATOR is missing): only the search")
    end

    println("opening the corpus:")
    encoder = Dense.QueryEncoder(get(ENV, "OLLAMA_URL", "http://127.0.0.1:11434"), get(ENV, "OLLAMA_MODEL", "qwen3-embedding:0.6b-fp16"))
    secs = @elapsed store = open_store(; data_dir=get(ENV, "REPOSMX_DATA", joinpath(root, data_name("folders.data"), data_name("folders.repos"))),
                                       index_dir=get(ENV, "REPOSMX_INDEX", joinpath(root, data_name("folders.data"), data_name("folders.index"))), encoder,
                                       metadisciplines_dir=joinpath(root, data_name("folders.metadisciplines")))
    println("corpus opened in ", round(secs; digits=1), " s")

    SERVICE[] = Service(store, generator, conversations, prefix, Base.Semaphore(limits.concurrent_searches),
                        get(ENV, "REPOSMX_SHOW_TEXT", "0") == "1", static_versions(static_dir), now())
    routes(static_dir)
    # As soon as it listens, one request to each route: the compilation is paid here and not at the first visit. It
    # is not a check: if Ollama is not there, the dense search fails here silently and is reported in the query.
    warmup = escapeuri(t("api.warmup_query"))                    # a query in the corpus language, so BM25 finds something
    warmup_author = escapeuri(t("api.warmup_author"))
    warmup_references = escapeuri(t("api.warmup_references"))
    Threads.@spawn begin
        base = "http://127.0.0.1:$port$prefix"
        get_status(route; h=Pair{String,String}[]) = HTTP.get(base * route, h; connect_timeout=1, request_timeout=120, status_exception=false).status
        for _ in 1:300
            try
                get_status("/api/health") == 200 && break
            catch
            end
            sleep(0.1)
        end
        secs = @elapsed begin
            get_status("/"); get_status("/api/collections"); get_status("/alternative"); get_status("/map"); get_status("/api/metadisciplines")
            get_status("/authors?q=$warmup_author"); get_status("/api/authors?q=$warmup_author&k=3")
            get_status("/references?q=$warmup_references"); get_status("/api/references?q=$warmup_references&k=3")
            get_status("/api/buscar?q=$warmup&k=3")                          # an old route: compiles the redirect
            for m in modes(store)
                get_status("/api/search?q=$warmup&k=3&mode=$m")
                get_status("/search?q=$warmup&k=3&mode=$m"; h=["HX-Request" => "true"])
            end
            lock(() -> empty!(conversations.live), conversations.lock)       # the warm-up's do not count
        end
        println("routes warmed in ", round(secs; digits=1), " s\nready: ", base, "/")
        flush(stdout)
    end
    # No access log (it would carry the query text), no /docs or /metrics, no traces to the client.
    Oxygen.serve(; host="127.0.0.1", port=port, prefix=isempty(prefix) ? nothing : prefix, parallel=true,
                 docs=false, metrics=false, show_errors=false, show_banner=false, access_log=nothing)
end

end
