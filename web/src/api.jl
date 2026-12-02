# The JSON face: the contract for any client that is not the web interface. The pages of pages.jl call the same
# functions of corpus_store.jl, not these routes. No answer carries paths of files of our copy; the text of the
# full-text parts comes out only if the service was started with REPOSMX_SHOW_TEXT=1. What a client reads in an error
# comes from ui/<lang>/strings/api.toml.

const MAX_QUERY = 1000       # characters
const MAX_K = 50

struct RequestError <: Exception
    msg::String
end

struct SearchRequest
    q::String
    mode::Symbol
    repo::String
    cti::Union{Nothing,Pair{String,String}}   # level => value of the CTI classification
    meta::String            # key of the metadiscipline ("" = no filter)
    author::String          # consolidated id of the author in whose output to search ("" = in everything)
    k::Int
    per_document::Int
    conv::String            # the conversation being followed ("" = a new one)
end

# Names the query parameters had before the translation: old links and clients keep working. (`vista` is the page
# parameter that chooses between the two forms of the home page; its value `alternativa` is read by pages.jl.)
const QUERY_ALIASES = Dict("modo" => "mode", "autor" => "author", "por_documento" => "per_document", "paso" => "step", "vista" => "view")

query_pairs(req::HTTP.Request) = [get(QUERY_ALIASES, k, k) => v for (k, v) in URIs.queryparampairs(URI(req.target))]

function int_param(v::AbstractString, name, range)
    n = tryparse(Int, strip(v))
    (n === nothing || !(n in range)) && throw(RequestError(t("api.int_range"; name, lo=first(range), hi=last(range))))
    n
end

"Reads and validates `q`, `mode`, `repo`, `cti`, `meta`, `author`, `k`, `per_document` and `conv` (the old Spanish names are accepted too); `no_query` admits an empty `q` (for listing)."
function parse_request(req::HTTP.Request, s; k_def::Int=10, no_query::Bool=false)
    q, repo, author, k, pd, conv = "", "", "", k_def, 2, ""
    cti, meta = nothing, ""
    mode = first(modes(s.store))
    for (key, v) in query_pairs(req)
        if key == "q"
            q = String(strip(v))
        elseif key == "mode"
            v == "densa" && (v = "dense")                # the old name of the mode
            mode = Symbol(v)
            mode in modes(s.store) || throw(RequestError(t("api.mode_must_be"; list=join(modes(s.store), ", "))))
        elseif key == "repo"
            repo = String(strip(v))
        elseif key == "author"
            author = String(strip(v))
        elseif key == "cti" && !isempty(strip(v))
            cti = cti_from(s, v)
        elseif key == "meta" && !isempty(strip(v))
            meta = String(strip(v))
            haskey(s.store.meta_docs, meta) || throw(RequestError(t("api.unknown_metadiscipline"; key=meta)))
        elseif key == "k"
            k = int_param(v, "k", 1:MAX_K)
        elseif key == "per_document"
            pd = int_param(v, "per_document", 0:MAX_K)
        elseif key == "conv"
            conv = String(strip(v))
        end
    end
    isempty(q) && !no_query && throw(RequestError(t("api.missing_query")))
    length(q) > MAX_QUERY && throw(RequestError(t("api.query_too_long"; max=MAX_QUERY)))
    (isempty(repo) || repo in s.store.repos) || throw(RequestError(t("api.unknown_repo"; repo)))
    length(author) > 200 && throw(RequestError(t("api.invalid_author")))
    SearchRequest(q, mode, repo, cti, meta, author, k, pd, conv)
end

"`level:value` (for example `disciplina:CIENCIA DE LOS ORDENADORES`) to `level => value`, validated against the store. (The levels and the values are data.)"
function cti_from(s, v::AbstractString)
    i = findfirst(':', v)
    i === nothing && throw(RequestError(t("api.cti_format")))
    level, value = String(strip(v[1:prevind(v, i)])), String(strip(v[nextind(v, i):end]))
    vals = Dict(s.store.cti)
    haskey(vals, level) || throw(RequestError(t("api.unknown_cti_level"; level)))
    any(x -> x.name == value, vals[level]) || throw(RequestError(t("api.no_documents_with_cti"; level, value)))
    level => value
end

"The request's author, or `nothing`; throws `RequestError` if not found."
function author_of(s, ref::AbstractString)
    isempty(ref) && return nothing
    a = author(s.store, ref)
    a === nothing && throw(RequestError(t("api.author_not_found")))
    isempty(a.documents) && throw(RequestError(t("api.author_without_documents")))
    a
end

"Runs the search with the service's slots and leaves a line in the log, without the query text."
function run_search(s, p::SearchRequest)
    secs = @elapsed r = Base.acquire(s.slots) do
        search(s.store, p.q; mode=p.mode, repo=p.repo, cti=p.cti, meta=p.meta, author=author_of(s, p.author), k=p.k, per_document=p.per_document)
    end
    log_line("search mode=", p.mode, isempty(p.author) ? "" : " author", " k=", p.k, " results=", length(r.results), " ms=", round(Int, 1000secs))
    r
end

"""
The next step of a conversation: follows `p.conv`'s or starts one; searches the question (alone: the previous ones do
not enter the search) and adds the step. Returns the conversation and the number of the step.
"""
function new_step!(s, p::SearchRequest)
    cs = s.conversations
    c = nothing
    if !isempty(p.conv)
        c = live_conversation(cs, p.conv)
        c === nothing && throw(NoConversation())
        length(c.steps) >= cs.max_steps && throw(StepLimit(cs.max_steps))        # before searching
    end
    r = run_search(s, p)
    c === nothing && (c = new_conversation!(cs))
    c, add_step!(cs, c, Step(r))
end

"A line in the server log: the time and what is given. (Also, with an `Answer`, one line per written answer.)"
log_line(xs...) = (println(Dates.format(now(), "yyyy-mm-dd HH:MM:SS"), " ", xs...); flush(stdout))

"One line in the log per written answer, without the query text or the answer's."
function log_line(r::Answer, seconds, step::Int=1)
    log_line("answer step=", step, " read=", r.read, r.cached ? " cached" :
             string(" tokens=", get(r.tokens, "prompt", 0), "+", get(r.tokens, "completion", 0), " cached=", get(r.tokens, "cached", 0),
                    " wait=", round(Int, r.ms["wait"]), " read=", round(Int, r.ms["read"]), " write=", round(Int, r.ms["write"])),
             " ms=", round(Int, 1000 * seconds))
end

round4(x::Nothing) = nothing
round4(x::Real) = round(Float64(x); digits=4)

as_dict(s, r::Result) = Dict{String,Any}(
    "repo" => r.repo, "part" => r.doc_id, "document" => r.document, "section" => r.section,
    "score" => round4(r.score), "similarity" => round4(r.similarity), "bm25" => round4(r.bm25),
    "title" => r.title, "citation" => r.citation, "link" => r.link, "abstract" => r.abstract,
    "text" => (is_public(r) || s.show_text) ? r.text : nothing)

as_dict(s, a::Author) = Dict{String,Any}("id" => a.id, "name" => a.name, "documents" => length(a.documents))
as_dict(s, ::Nothing) = nothing

cti_dict(c) = c === nothing ? nothing : Dict("level" => first(c), "value" => last(c), "source" => t("api.cti_source"))

metadiscipline_dict(s, m) = isempty(m) ? nothing : Dict("key" => m, "name" => metadiscipline_name(s.store, m))

as_dict(s, r::SearchResponse) = Dict{String,Any}(
    "query" => r.query, "mode" => String(r.mode), "repo" => r.repo, "cti" => cti_dict(r.cti), "metadiscipline" => metadiscipline_dict(s, r.meta), "author" => as_dict(s, r.author),
    "ms" => Dict(k => round(v; digits=1) for (k, v) in r.ms), "results" => [as_dict(s, x) for x in r.results])

as_dict(s, r::Answer) = Dict{String,Any}(
    "text" => r.text, "fragments_read" => r.read, "cited" => r.cited, "cached" => r.cached, "suggestions" => r.suggestions,
    "ms" => Dict(k => round(v; digits=1) for (k, v) in r.ms), "tokens" => r.tokens)

as_dict(s, p::Step) = Dict{String,Any}(
    "query" => p.query, "mode" => String(p.mode), "repo" => p.repo, "cti" => cti_dict(p.cti), "metadiscipline" => metadiscipline_dict(s, p.meta), "author" => as_dict(s, p.author),
    "ms" => Dict(k => round(v; digits=1) for (k, v) in p.ms), "results" => [as_dict(s, x) for x in p.results],
    "answer" => as_dict(s, p.answer))

fail(msg, status) = Oxygen.json(Dict("error" => msg); status)

"Wraps a route: request errors are 400, the encoder's 503 and anything else 500 without detail."
function guarded(f, on_error=fail)
    function (req::HTTP.Request)
        try
            f(req)
        catch e
            e isa RequestError && return on_error(e.msg, 400)
            e isa EncoderError && return on_error(t("api.encoder_unavailable"), 503)
            e isa StepLimit && return on_error(t("api.step_limit"; max=e.max), 409)
            e isa NoConversation && return on_error(t("api.no_conversation"), 404)
            e isa GeneratorBusy && return on_error(t("api.generator_busy"), 503)
            e isa GeneratorError && return on_error(t("api.generator_unavailable"), 503)
            @error "error in a route" route = first(split(req.target, '?')) exception = (e, catch_backtrace())
            on_error(t("api.internal_error"), 500)
        end
    end
end

api_search(req::HTTP.Request) = (s = SERVICE[]; Oxygen.json(as_dict(s, run_search(s, parse_request(req, s)))))

"""
A whole conversation step: the search and the written answer (`answer`). Without `conv` it starts a conversation; the
reply carries `conv` and `step` to follow it. It waits for the end. The page does not use this route but the stream of
`/answer-stream`.
"""
function api_answer(req::HTTP.Request)
    s = SERVICE[]
    s.generator === nothing && return fail(t("api.no_generator"), 503)
    c, n = new_step!(s, parse_request(req, s))
    p = c.steps[n]
    d = as_dict(s, p)
    d["conv"], d["step"], d["max_steps"] = c.id, n, s.conversations.max_steps
    d["first_fragment"] = fragments_before(c, n) + 1
    if !isempty(p.results)
        secs = @elapsed ans = write_answer(s.generator, p.query, p.results; base=fragments_before(c, n), history=history(s.conversations, c, n),
                                           suggest=n < s.conversations.max_steps)
        set_answer!(s.conversations, p, ans)
        log_line(ans, secs, n)
        d["answer"] = as_dict(s, ans)
    end
    Oxygen.json(d)
end

function api_conversation(req::HTTP.Request)
    s = SERVICE[]
    c = live_conversation(s.conversations, get(Dict(query_pairs(req)), "id", ""))
    c === nothing && throw(NoConversation())
    Oxygen.json(Dict{String,Any}("max_steps" => s.conversations.max_steps, "steps" => [as_dict(s, p) for p in c.steps]))
end

function list_query(req, s)
    d = Dict(query_pairs(req))
    q = String(strip(get(d, "q", "")))
    isempty(q) && throw(RequestError(t("api.missing_query")))
    length(q) > MAX_QUERY && throw(RequestError(t("api.query_too_long"; max=MAX_QUERY)))
    repo = String(strip(get(d, "repo", "")))
    (isempty(repo) || repo in s.store.repos) || throw(RequestError(t("api.unknown_repo"; repo)))
    q, repo, int_param(get(d, "k", "20"), "k", 1:MAX_K)
end

function api_authors(req::HTTP.Request)
    s = SERVICE[]
    q, repo, k = list_query(req, s)
    authors, ms = Base.acquire(() -> search_authors(s.store, q; repo, k), s.slots)
    Oxygen.json(Dict("query" => q, "repo" => repo, "ms" => round(ms; digits=1), "authors" => [Dict(
        "id" => dget(a, "author.id"), "name" => dget(a, "author.name"), "documents" => dget(a, "author.documents"), "repos" => dget(a, "author.repos"),
        "keywords" => first(dget(a, "author.keywords"), 12), "coauthors" => first(dget(a, "author.coauthors"), 12), "bm25" => round4(dget(a, "author.score"))) for a in authors]))
end

function api_references(req::HTTP.Request)
    s = SERVICE[]
    q, repo, k = list_query(req, s)
    docs, ms = Base.acquire(() -> search_references(s.store, q; repo, k), s.slots)
    Oxygen.json(Dict("query" => q, "repo" => repo, "ms" => round(ms; digits=1), "documents" => [Dict(
        "document" => d.document, "title" => d.title, "citation" => d.citation, "link" => d.link, "references" => d.total,
        "matching" => d.matching, "bm25" => round4(d.bm25)) for d in docs]))
end

api_collections(req::HTTP.Request) = (s = SERVICE[]; Oxygen.json(Dict(
    "collections" => ["documents", "authors", "references"],
    "document_modes" => String.(collect(modes(s.store))),
    "repos" => s.store.repos,
    "cti" => Dict(n => [Dict("value" => x.name, "documents" => x.items) for x in v] for (n, v) in s.store.cti),
    "generator" => s.generator === nothing ? nothing : s.generator.name, "max_steps" => s.conversations.max_steps)))

"The graph of the metadisciplines: `nodes` (id, name, name_en, description, color, documents, words, position) and `links` (source, target, similarity, shared, jaccard), with the code's names (project.jl maps the file's)."
function api_metadisciplines(req::HTTP.Request)
    g = SERVICE[].store.graph
    g === nothing && return fail(t("api.no_metadisciplines"), 404)
    Oxygen.json(g)          # already with the code's names (open_store)
end

function api_health(req::HTTP.Request)
    s = SERVICE[]
    Oxygen.json(Dict("status" => "up", "since" => string(s.started), "julia" => string(VERSION),
                     "dense" => has_dense(s.store), "units" => s.store.units, "dense_documents" => s.store.documents,
                     "generator" => s.generator === nothing ? nothing :
                                    Dict("model" => s.generator.model, "fragments" => s.generator.fragments, "concurrent" => s.generator.concurrent,
                                         "queued" => s.generator.queue[], "suggestions" => s.generator.suggestions),
                     "conversations" => Dict("live" => lock(() -> length(s.conversations.live), s.conversations.lock), "max_steps" => s.conversations.max_steps),
                     "project" => project_name(), "limits" => limits_dict()))
end
