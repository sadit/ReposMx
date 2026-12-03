"""
Search demo of ReposMx (docs/plan-rag-web.md, phase 2): a single Julia process with ReposMx's embedded index, the
queries encoded by Ollama, the answer written by a model (the Qwen API of the RAG Ambiental) and Oxygen for the two
faces. It is AmbientalWeb (~/Projects/Legistlan/RAG-Medio-Ambiente/system/web) with another corpus:

- RAGKit (`~/Projects/RAGKit`): what every RAG demo shares: everything the visitor reads and every instruction sent to
  the model, per language (`ui/<lang>/`), the project file (`rag.toml`: the data's names, the disclaimer, the limits),
  the usage log and the common files of the pages (htmx, Alpine, d3, the themes, the map, the conversation's JS), served at /static/kit.
- `project.jl`: what is particular to ReposMx in `rag.toml`: its settings and the mapping of its data to the code's names.
- `corpus_store.jl`: opens the index and searches documents, authors and references; it knows nothing of HTTP.
- the generator (the answer written with the fragments found) is RAGKit's; here only `fragment_hook`.
- the profiles of whoever asks (reading, the wording of the model's instructions) are RAGKit's, read from `rag.toml`
  `[profiles]` (`setup_profiles!`); each conversation keeps a copy. One profile, `general`, so the page shows no selector.
- the conversations and what each step records (times, cost, versions, the model's request) are RAGKit's;
  `conversation.jl` has this demo's `Step`. No saved sessions here.
- `api.jl`: JSON face (`/api/...`).
- `pages.jl`: HTML face (htmx, Alpine.js, Tailwind).

Started with `web/serve.sh`. It listens only on 127.0.0.1; the gateway (portero) publishes it outward. It never serves
the files of our copy: it cites the sources with their metadata and the link to their record.
"""
module ReposMxWeb

using ReposMx, SimilaritySearchEngine, JSON, HTTP, URIs, Dates, Unicode
using RAGKit
import Oxygen
import TOML

include("project.jl")
include("corpus_store.jl")
include("conversation.jl")

struct Service
    store::CorpusStore
    generator::Union{Nothing,Generator}  # `nothing`: search only
    conversations::Conversations{Step}
    prefix::String                       # "" or "/reposmx": under which path the demo lives
    slots::Base.Semaphore                # simultaneous searches
    show_text::Bool                      # show the text of the parts of the full text (no: the user's decision)
    started::DateTime
end
const SERVICE = Ref{Service}()

function __init__()
    RAGKit.setup!("REPOSMX"; ui_root=joinpath(dirname(@__DIR__), "ui"), config=joinpath(dirname(@__DIR__), "rag.toml"))
    on_project_load(load_settings!)
    load_project!()                  # the settings and data names are needed by anything that opens the store
end

"""
What the model reads of each result, for RAGKit's generator: the fields of the prompt `answer_fragment` (id, title, citation,
section, text). The kit cuts `text` to the generator's `max_chars`.
"""
fragment_hook(r, id) = (id=id, title=r.title, citation=r.citation, section=section_name(r.section), text=r.text)

"""
The collection of each result for RAGKit's generator, which gives the model the fragments grouped by collection: here
there is one, `documents`, with its name and what kind of source it is (ui/<lang>/collections.toml). One rule for all.
"""
collection_hook(r) = (c = documents_collection(); (key=c, name=collection_display_name(c), description=collection_description(c)))

include("api.jl")
include("pages.jl")

"Reads the factory profiles (RAGKit, rag.toml `[profiles]`). After `load_ui!` and `load_project!`."
setup_profiles!() = load_profiles!(; collections=collection_keys())

function routes()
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
    static_routes()                              # RAGKit: ui/common at /static and the kit's at /static/kit
end

"""
    main()

The project's particulars (settings, profiles, the data's names, limits, the `reading_quota` of each user level: how many
fragments the model reads per question) are in `web/rag.toml` (another file: `REPOSMX_CONFIG`); the environment variables
below that set a limit override the file.

Configuration by environment variables: `REPOSMX_LANG` (the language of the UI, `web/ui/<lang>/`; `es`),
`REPOSMX_PORT` (8790), `REPOSMX_PREFIX` (`/reposmx`; empty to serve at the root), `REPOSMX_ROOT` (the root of the
repository), `REPOSMX_DATA` (`data/repos`), `REPOSMX_INDEX` (`data/index`), `REPOSMX_CONCURRENT` (simultaneous
searches, 16), `OLLAMA_URL` (`http://127.0.0.1:11434`), `OLLAMA_MODEL` (`qwen3-embedding:0.6b-fp16`),
`REPOSMX_STEPS` (questions per conversation, 6),
`REPOSMX_QUEUE` (answers being written or waiting, 8), `REPOSMX_SUGGESTIONS` (follow-up questions, 3),
`REPOSMX_USAGE_LOG` (the usage log folder, `data/web/usage_log`; `0` to not keep it; a second test instance must use
another folder or `0`) and `REPOSMX_SHOW_TEXT` (`1` to show the text of the parts of the full text; by default only that of the record is shown).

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
    check_data_names(@__DIR__; required=required_data_keys(), patterns=DATA_PATTERNS)
    check_collection_strings()                   # its collection has its name and its description (what the model reads of the group)
    lim = limits()
    root = get(ENV, "REPOSMX_ROOT", dirname(dirname(@__DIR__)))
    port = parse(Int, get(ENV, "REPOSMX_PORT", "8790"))
    prefix = String(rstrip(get(ENV, "REPOSMX_PREFIX", "/reposmx"), '/'))
    (isempty(prefix) || startswith(prefix, "/")) || error("REPOSMX_PREFIX must start with /")
    load_static!(prefix)                         # RAGKit: the fingerprints of ui/common and of the kit's files
    println("ReposMxWeb on Julia ", VERSION, " with ", Threads.nthreads(), " threads, language ", ui_lang())
    println("project: ", project_name(), " (", project_file(), "); users ",
            lim.users_enabled ? "on" : "off (the limits of [users] are not enforced yet)")

    setup_profiles!()
    println("profiles: ", join(("$(profile_name(p.key)) ($(join(p.collections, "+")), reading $(p.reading))" for p in profiles()), ", "),
            "; the guest's reading_quota: ", reading_quota())
    steps = lim.max_steps
    conversations = Conversations{Step}(nothing; max_steps=steps, step_dict)

    # The generator (RAGKit): with REPOSMX_GENERATOR_API, an OpenAI-compatible service; without it, Ollama on this machine.
    generator = generator_from_env(; max_steps=steps)

    println("opening the corpus:")
    encoder = Encoder()                          # RAGKit: rag.toml [encoder], OLLAMA_URL and OLLAMA_MODEL
    secs = @elapsed store = open_store(; data_dir=get(ENV, "REPOSMX_DATA", joinpath(root, data_name("folders.data"), data_name("folders.repos"))),
                                       index_dir=get(ENV, "REPOSMX_INDEX", joinpath(root, data_name("folders.data"), data_name("folders.index"))), encoder,
                                       metadisciplines_dir=joinpath(root, data_name("folders.metadisciplines")))
    println("corpus opened in ", round(secs; digits=1), " s")
    # what every step names as the versions it ran with (RAGKit): the kit, this app, the engine, the models, the prompts
    record_versions!(; app_dir=dirname(@__DIR__), encoder, generator)
    println("versions: ", versions_key(), " (app ", get(versions()["app"], "commit", versions()["app"]), get(versions()["app"], "dirty", false) ? ", with changes" : "", ")")

    open_usage_log(get(ENV, "REPOSMX_USAGE_LOG", joinpath(root, data_name("folders.data"), "web", "usage_log")))
    log_event("start", Dict{String,Any}("versions_key" => versions_key(), "versions" => versions()))
    usage_log().active = false                                  # the warm-up requests are not recorded
    println("usage log: ", has_usage_log() ? usage_log().folder : "off")

    SERVICE[] = Service(store, generator, conversations, prefix, Base.Semaphore(lim.concurrent_searches),
                        get(ENV, "REPOSMX_SHOW_TEXT", "0") == "1", now())
    routes()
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
        secs = @elapsed try
            get_status("/"); get_status("/api/collections"); get_status("/alternative"); get_status("/map"); get_status("/api/metadisciplines")
            get_status("/authors?q=$warmup_author"); get_status("/api/authors?q=$warmup_author&list_size=3")
            get_status("/references?q=$warmup_references"); get_status("/api/references?q=$warmup_references&list_size=3")
            for m in modes(store)
                get_status("/api/search?q=$warmup&reading=3&mode=$m")
                get_status("/search?q=$warmup&reading=3&mode=$m"; h=["HX-Request" => "true"])
            end
            lock(() -> empty!(conversations.live), conversations.lock)       # the warm-up's do not count
        finally
            usage_log().active = true
        end
        println("routes warmed in ", round(secs; digits=1), " s\nready: ", base, "/")
        flush(stdout)
    end
    # No access log (it would carry the query text), no /docs or /metrics, no traces to the client.
    Oxygen.serve(; host="127.0.0.1", port=port, prefix=isempty(prefix) ? nothing : prefix, parallel=true,
                 docs=false, metrics=false, show_errors=false, show_banner=false, access_log=nothing)
end

end
