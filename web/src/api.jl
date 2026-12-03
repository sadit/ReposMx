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
    profile::Profile        # the one asked for, or the default (RAGKit's profiles)
    explicit::Bool          # the request named it; if not, following a conversation, its copy applies
    mode::Symbol
    repo::String
    cti::Union{Nothing,Pair{String,String}}   # level => value of the CTI classification
    meta::String            # key of the metadiscipline ("" = no filter)
    author::String          # consolidated id of the author in whose output to search ("" = in everything)
    k::Union{Nothing,Int}   # asked for; `nothing`: the profile's
    per_document::Union{Nothing,Int}
    retrieval::Union{Nothing,String}
    conv::String            # the conversation being followed ("" = a new one)
end

query_pairs(req::HTTP.Request) = [k => v for (k, v) in URIs.queryparampairs(URI(req.target))]

function int_param(v::AbstractString, name, range)
    n = tryparse(Int, strip(v))
    (n === nothing || !(n in range)) && throw(RequestError(t("api.int_range"; name, lo=first(range), hi=last(range))))
    n
end

"""
Reads and validates `q`, `profile` (a key of `/api/collections`; the default one if not given), `mode`, `repo`, `cti`,
`meta`, `author`, `k`, `per_document`, `retrieval` (these three, the profile's if not given: 10, 2 and combined in the
factory one) and `conv`; `no_query` admits an empty `q` (for listing).
"""
function parse_request(req::HTTP.Request, s; no_query::Bool=false)
    q, repo, author, k, pd, conv = "", "", "", nothing, nothing, ""
    cti, meta, profile, retrieval = nothing, "", nothing, nothing
    mode = first(modes(s.store))
    for (key, v) in query_pairs(req)
        if key == "q"
            q = String(strip(v))
        elseif key == "profile"
            profile = factory_profile(strip(v))
            profile === nothing && throw(RequestError(t("api.profile_must_be"; list=join((x.key for x in profiles()), ", "))))
        elseif key == "retrieval"
            retrieval = String(strip(v))
            retrieval in RETRIEVALS || throw(RequestError(t("api.retrieval_must_be"; list=join(RETRIEVALS, ", "))))
        elseif key == "mode"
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
    SearchRequest(q, something(profile, default_profile()), profile !== nothing, mode, repo, cti, meta, author, k, pd, retrieval, conv)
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

"Runs the search with the service's slots and the profile's settings, and leaves a line in the log, without the query text."
function run_search(s, p::SearchRequest, profile::Profile=p.profile)
    k = something(p.k, profile.k)
    secs = @elapsed r = Base.acquire(s.slots) do
        search(s.store, p.q; mode=p.mode, repo=p.repo, cti=p.cti, meta=p.meta, author=author_of(s, p.author), k,
               per_document=something(p.per_document, profile.per_document), retrieval=something(p.retrieval, profile.retrieval))
    end
    log_line("search mode=", p.mode, isempty(p.author) ? "" : " author", " k=", k, " results=", length(r.results), " ms=", round(Int, 1000secs))
    r
end

"""
The next step of a conversation: follows `p.conv`'s or starts one; searches the question (alone: the previous ones do
not enter the search) and adds the step. Returns the conversation and the number of the step.
"""
function new_step!(s, p::SearchRequest)
    tr = Trace()                                               # its times start now
    cs = s.conversations
    c = nothing
    if !isempty(p.conv)
        c = live_conversation(cs, p.conv)
        c === nothing && throw(NoConversation())
        length(c.steps) >= cs.max_steps && throw(StepLimit(cs.max_steps))        # before searching
    end
    profile = !p.explicit && c !== nothing ? c.profile : p.profile          # following without naming one: the conversation's
    r = run_search(s, p, profile)
    stamp!(tr, "searched")
    c === nothing && (c = new_conversation!(cs, nothing, profile))
    c, add_step!(cs, c, Step(r, profile, tr), profile)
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

function api_search(req::HTTP.Request)
    s = SERVICE[]
    p = parse_request(req, s)
    d = as_dict(s, run_search(s, p))
    d["profile"] = profile_dict(p.profile)
    Oxygen.json(d)
end

"""
A whole conversation step: the search and the written answer (`answer`). Without `conv` it starts a conversation; the
reply carries `conv` and `step` to follow it. It waits for the end. The page does not use this route but the stream of
`/answer-stream`. The step comes as in `/api/conversation` (with `requests=1`, with the model's request).
"""
function api_answer(req::HTTP.Request)
    s = SERVICE[]
    s.generator === nothing && return fail(t("api.no_generator"), 503)
    c, n = new_step!(s, parse_request(req, s))
    p = c.steps[n]
    if !isempty(p.results)
        # with the conversation's profile and history; if another question no longer fits, none is proposed (RAGKit, answer_step!)
        secs = @elapsed ans = answer_step!(s.conversations, c, n, s.generator, fragment_hook)
        log_line(ans, secs, n)
    end
    d = step_json(s.conversations, p; requests=asks_requests(req))
    d["conv"], d["step"], d["max_steps"] = c.id, n, s.conversations.max_steps
    d["profile"] = profile_dict(c.profile)
    d["first_fragment"] = fragments_before(c, n) + 1
    Oxygen.json(d)
end

"Whether the request asks for the model requests of each step (`requests=1`): they are long, so they come only when asked."
asks_requests(req::HTTP.Request) = get(Dict(query_pairs(req)), "requests", "0") == "1"

"""
A whole conversation, by `id`, as RAGKit gives it (`conversation_dict`: schema, created and updated, the versions its
steps ran with, the profile copy and the steps with their times, cost and answer) plus `max_steps`. With `requests=1`,
each step brings the model's request too; without it, its SHA-1.
"""
function api_conversation(req::HTTP.Request)
    s = SERVICE[]
    c = live_conversation(s.conversations, get(Dict(query_pairs(req)), "id", ""))
    c === nothing && throw(NoConversation())
    Oxygen.json(merge(conversation_dict(s.conversations, c; requests=asks_requests(req)), Dict{String,Any}("max_steps" => s.conversations.max_steps)))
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
    "generator" => s.generator === nothing ? nothing : s.generator.name, "max_steps" => s.conversations.max_steps,
    "profiles" => [profile_dict(p) for p in profiles()])))

"The graph of the metadisciplines: `nodes` (id, name, name_en, description, color, size (its documents), words, position) and `links` (source, target, similarity, shared, jaccard), with the code's names (project.jl maps the file's)."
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
                     "project" => project_name(), "limits" => limits_dict(), "versions" => versions(), "versions_key" => versions_key()))
end
