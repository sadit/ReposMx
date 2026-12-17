"""
Search demo of ReposMx (docs/plan-rag-web.md, phase 2): a single Julia process with ReposMx's embedded index, the
queries encoded by Ollama, the answer written by a model (the Qwen API of the RAG Ambiental) and Oxygen for the two
faces. It is AmbientalWeb (~/Projects/Legistlan/RAG-Medio-Ambiente/system/web) with another corpus:

- RAGWebApps (`~/Projects/RAGWebApps`): what every RAG demo shares: the server (`server.toml`: port, encoder, generators, the
  systems it serves; the keys in a secrets file), everything the visitor reads and every instruction sent to
  the model, per language (`ui/<lang>/`), the project file (`rag.toml`: one RAG system, the data's names, the disclaimer, the limits),
  the usage log and the common files of the pages (htmx, Alpine, d3, the themes, the map, the conversation's JS), served at /static/kit.
- `project.jl`: what is particular to ReposMx in `rag.toml`: its settings and the mapping of its data to the code's names.
- `corpus_store.jl`: opens the index and searches documents, authors and references; it knows nothing of HTTP.
- the generator (the answer written with the fragments found) is RAGWebApps's; here only `fragment_hook`.
- the profiles of whoever asks (reading, the wording of the model's instructions) are RAGWebApps's, read from `rag.toml`
  `[profiles]` (`setup_profiles!`); each conversation keeps a copy. One profile, `general`, so the page shows no selector.
- the conversations and what each step records (times, cost, versions, the model's request) are RAGWebApps's;
  `conversation.jl` has this demo's `Step`. No saved sessions here.
- `api.jl`: JSON face (`/api/...`).
- `pages.jl`: HTML face (htmx, Alpine.js, Tailwind).

Its state is all in its RAGWebApps `App` (the settings of its rag.toml and the running `Service`), none in the module: one
process can serve it next to other systems (RAG-Legistlan, for instance). Started with `web/serve.sh [server.toml]`
(`RAGWebApps.serve`, which runs `RAGWEBAPPS_APP`'s `start`, `routes` and `warm_up`). It listens only on 127.0.0.1; the gateway
(portero) publishes it outward. It never serves the files of our copy: it cites the sources with their metadata and
the link to their record.
"""
module ReposMxWeb

using ReposMx, SimilaritySearchEngine, JSON, HTTP, URIs, Dates, Unicode
using RAGWebApps
import Oxygen
import TOML

include("project.jl")
include("corpus_store.jl")
include("conversation.jl")

struct Service
    store::CorpusStore
    generator::Union{Nothing,Generator}  # `nothing`: search only
    conversations::Conversations{Step}
    prefix::String                       # "" or "/reposmx": under which path the demo lives (its mount)
    slots::Base.Semaphore                # simultaneous searches: the process's (server.toml), shared with its other systems
    show_text::Bool                      # show the text of the parts of the full text (no: the user's decision)
    started::DateTime
end
"The running service of the current system (RAGWebApps's App)."
service() = app_service()::Service

"""
What the model reads of each result, for RAGWebApps's generator: the fields of the prompt `answer_fragment` (id, title, citation,
section, text). The kit cuts `text` to the generator's `max_chars`.
"""
fragment_hook(r, id) = (id=id, title=r.title, citation=r.citation, section=section_name(r.section), text=r.text)

"""
The collection of each result for RAGWebApps's generator, which gives the model the fragments grouped by collection: here
there is one, `documents`, with its name and what kind of source it is (ui/<lang>/collections.toml). One rule for all.
"""
collection_hook(r) = (c = documents_collection(); (key=c, name=collection_display_name(c), description=collection_description(c)))

include("api.jl")
include("pages.jl")

"Reads the factory profiles (RAGWebApps, rag.toml `[profiles]`). After `load_ui!` and `load_project!`."
setup_profiles!() = load_profiles!(; collections=collection_keys())

"The routes of a system served by this app, under its mount (RAGWebApps's `route!`)."
function routes(app)
    route!(app, "GET", "/api/search", guarded(api_search))
    route!(app, "GET", "/api/answer", guarded(api_answer))
    route!(app, "GET", "/api/conversation", guarded(api_conversation))
    route!(app, "GET", "/api/authors", guarded(api_authors))
    route!(app, "GET", "/api/references", guarded(api_references))
    route!(app, "GET", "/api/collections", guarded(api_collections))
    route!(app, "GET", "/api/metadisciplines", guarded(api_metadisciplines))
    route!(app, "GET", "/map", guarded(page_map, fail_html))
    route!(app, "GET", "/api/health", guarded(api_health))
    route!(app, "GET", "/", guarded(page_home, fail_html))
    route!(app, "GET", "/alternative", guarded(page_alternative, fail_html))
    route!(app, "GET", "/list", guarded(page_list, fail_html))
    route!(app, "GET", "/search", guarded(page_search, fail_html))
    route!(app, "GET", "/authors", guarded(page_authors, fail_html))
    route!(app, "GET", "/references", guarded(page_references, fail_html))
    route!(app, "STREAM", "/answer-stream", stream_answer)
    static_routes(app)                           # RAGWebApps: ui/common at <mount>/static and the kit's at <mount>/static/kit
end

"""
    start(app)

Opens a system of this app (RAGWebApps runs it, inside `with_app(app)`, once it read the rag.toml, loaded its UI language,
checked its strings and opened its usage log) and leaves its `Service` in the App.

What is the system's is in its `rag.toml` (settings, profiles, the data's names, the language, limits, the
`reading_quota` of each user level: how many fragments the model reads per question; and, optionally, `[generator] use`:
another generator of the server's). What is the process's is in `server.toml` (RAGWebApps's server.jl): the port, the
simultaneous searches, Ollama's URL for the query vectors, the generators (API, model, answers at once, queue) and,
in this system's `[[systems]]` entry, its mount and folders:

- `usage_log`: the usage log folder (`data/web/usage_log`; `""` to not keep it; a second test instance must use another
  folder or `""`);
- `corpus`: the documents in CorpusStore (`data/store/corpus`, store/build.jl), with the files of the
  meta-disciplines (store/build.jl files); without it, search by words only;
- `index` and `database`: ReposMx's index by words of documents, authors and references (`data/store/index`) and its
  RocksDB (`data/store/rocksdb`), built with the engine 0.4 by store/index.jl;
- `repos`: the corpus records (`data/repos`): the list of repositories and the full texts;
- `show_text` (option, `false`): `true` to show the text of the parts of the full text; by default only that of the
  record is shown.

No saved sessions here (docs/plan-rag-web.md, phase 5). The generator's key is in the secrets file server.toml names
(outside git, mode 600).

The vectors are not checked at startup (the user's decision, 2026-11-26): the encoder is compared once with Colab
before encoding (colab/codifica_cli.sh) and the quality is measured in the evaluation (phase 3).
"""
function start(app)
    check_data_names(@__DIR__; required=required_data_keys(), patterns=DATA_PATTERNS)
    check_collection_strings()                   # its collection has its name and its description (what the model reads of the group)
    lim = limits()
    load_static!()                               # RAGWebApps: the fingerprints of ui/common and of the kit's files, at its mount
    println("project: ", project_name(), " (", project_file(), "); users ",
            lim.users_enabled ? "on" : "off (the limits of [users] are not enforced yet)")

    setup_profiles!()
    println("profiles: ", join(("$(profile_name(p.key)) ($(join(p.collections, "+")), reading $(p.reading))" for p in profiles()), ", "),
            "; the guest's reading_quota: ", reading_quota())
    steps = lim.max_steps
    conversations = Conversations{Step}(accounts_tree(); app=project_name(), max_steps=steps, step_dict, step_from)   # a guest's, kept 48 hours

    # The generator (RAGWebApps): the server's default, or the one rag.toml picks; `nothing` serves only the search.
    generator = app_generator(; max_steps=steps)

    println("opening the corpus:")
    encoder = Encoder()                          # RAGWebApps: rag.toml [encoder] at server.toml's [encoder] url
    secs = @elapsed store = open_store(; data_dir=system_path("repos"), index_dir=system_path("index"),
                                       database=system_path("database"), corpus=system_path("corpus"), encoder)
    atexit(() -> (x = app.service; x === nothing || close_store(x.store)))      # the one in service at exit, after any reopen
    println("corpus opened in ", round(secs; digits=1), " s")
    # what every step names as the versions it ran with (RAGWebApps): the kit, this app, the engine, the models, the prompts
    record_versions!(; app_dir=dirname(@__DIR__), encoder, generator)
    println("versions: ", versions_key(), " (app ", get(versions()["app"], "commit", versions()["app"]), get(versions()["app"], "dirty", false) ? ", with changes" : "", ")")

    app_service!(Service(store, generator, conversations, mount(), search_slots(), system_option("show_text"), now()))
    nothing
end

"""
    warm_up(app, base)

As soon as the server listens (RAGWebApps calls it with the system's base URL, its usage log off), one request to each
route: the compilation is paid here and not at the first visit. It is not a check: if Ollama is not there, the dense
search fails here silently and is reported in the query. The warm-up's conversations are forgotten.
"""
function warm_up(app, base)
    s = service()
    warmup = escapeuri(t("api.warmup_query"))                    # a query in the corpus language, so BM25 finds something
    warmup_author = escapeuri(t("api.warmup_author"))
    warmup_references = escapeuri(t("api.warmup_references"))
    get_status(route; h=Pair{String,String}[]) = HTTP.get(base * route, h; connect_timeout=1, request_timeout=120, status_exception=false).status
    try
        get_status("/"); get_status("/api/collections"); get_status("/alternative"); get_status("/map"); get_status("/api/metadisciplines")
        get_status("/api/health")
        get_status("/authors?q=$warmup_author"); get_status("/api/authors?q=$warmup_author&list_size=3")
        get_status("/references?q=$warmup_references"); get_status("/api/references?q=$warmup_references&list_size=3")
        for m in modes(s.store)
            get_status("/api/search?q=$warmup&reading=3&mode=$m")
            get_status("/search?q=$warmup&reading=3&mode=$m"; h=["HX-Request" => "true"])
        end
    finally
        lock(() -> empty!(s.conversations.live), s.conversations.lock)       # the warm-up's do not count
    end
    nothing
end

"What `Store.info` says of the corpus in service (RAGWebApps's `GET /api/admin/store`)."
store_info(app) = (c = service().store.corpus; c === nothing ? Dict{String,Any}() : Store.info(c))

"""
    reopen(app) -> Dict

Opens the corpus again, read-only, so that the demo serves what an updater wrote since (RAGWebApps's
`POST /api/admin/store/reopen`; store/update.sh): the documents added each week (docs/plan-rag-web.md). The index by
words, the authors, the references and the database stay: they are rebuilt apart, with a restart. The new corpus is
opened beside the one in service and then put in its place; the old one is closed a minute later, when the searches
that had taken it are done. Returns the new corpus's `Store.info`.
"""
function reopen(app)
    old = service()
    old.store.corpus === nothing && error("this demo serves no corpus: nothing to reopen")
    println("reopening the corpus:")
    secs = @elapsed store = reopen_store(old.store, system_path("corpus"))
    app_service!(Service(store, old.generator, old.conversations, old.prefix, old.slots, old.show_text, old.started))
    println("corpus reopened in ", round(secs; digits=1), " s; version ", store.corpus.meta["version"])
    Timer(_ -> close_corpus(old.store), 60)
    return store_info(app)
end

"What RAGWebApps needs of this app to serve it (server.toml's `app = \"ReposMxWeb\"`)."
const RAGWEBAPPS_APP = AppDef(; name="ReposMxWeb", dir=dirname(@__DIR__),
                          paths=["repos", "index", "database", "corpus"], options=Dict("show_text" => false),
                          load_settings=load_settings!, start, routes, warm_up, store_info, reopen)

end
