# The steps of a conversation: what this demo keeps of each question. The conversation itself (the live ones, the limit
# of steps, the history, the profile copy, the times, cost and versions of each step) is RAGWebApps's
# (`Conversation{Step}`, `Conversations{Step}`); here are the step's own fields and how they go to JSON (`step_dict`, the
# kit's hooks, and back: `step_from`). Each question is searched alone. There are no registered users here, only guests
# (RAG-Ambiental's PLAN.md 2.38, the user, 2026-12-04): a guest's conversations are kept in the accounts tree 48 hours
# after their last question (rag.toml [users.guest]). What is kept there (`stored=true`, private) has the text of every
# part the model read; what the API gives does not have that of the parts of the full text (`documents.public_section`).

mutable struct Step
    query::String
    profile::String                            # the key of the profile it was made with
    profile_name::String                       # and its name then, in the UI language
    mode::Symbol
    repo::String
    cti::Union{Nothing,Pair{String,String}}
    meta::String
    author::Union{Nothing,Author}
    results::Vector{Result}
    ms::Dict{String,Float64}                   # of the search
    answer::Union{Nothing,Answer}              # `nothing`: not written (in progress, cancelled or without generator)
    trace::Trace                               # times, versions (RAGWebApps)
end
Step(r::SearchResponse, profile::Profile, trace::Trace) = Step(r.query, profile.key, profile_name(profile.key), r.mode, r.repo, r.cti, r.meta, r.author, r.results, r.ms, nothing, trace)

"""
The step's own fields as JSON (the kit adds `times`, `cost`, `versions`, `answer` and `rewrite_request`). `stored`: the
JSON kept in the tree, with the text of every result and the author's documents, so that `step_from` gives the step back.
"""
function step_dict(p::Step; stored::Bool=false)
    s = service()
    d = Dict{String,Any}(
        "query" => p.query, "profile" => p.profile, "profile_name" => p.profile_name, "mode" => String(p.mode), "repo" => p.repo, "cti" => cti_dict(p.cti),
        "metadiscipline" => metadiscipline_dict(s, p.meta), "author" => as_dict(s, p.author), "results" => [as_dict(s, x) for x in p.results])
    if stored
        foreach(((x, r),) -> x["text"] = r.text, zip(d["results"], p.results))
        p.author === nothing || (d["author"]["document_ids"] = p.author.documents)
    end
    d
end

"A field that must be there, of the type it must have."
function need(d, k, T)
    haskey(d, k) || error("the step lacks `$k`")
    v = d[k]
    v isa T || error("`$k` is not a $T")
    v
end

f32(x) = x === nothing ? nothing : Float32(x)

result_from(d) = Result(need(d, "repo", AbstractString), need(d, "part", AbstractString), need(d, "document", AbstractString),
                        Float32(need(d, "score", Real)), f32(need(d, "similarity", Union{Nothing,Real})), f32(need(d, "bm25", Union{Nothing,Real})),
                        need(d, "section", AbstractString), need(d, "title", AbstractString), need(d, "citation", AbstractString),
                        need(d, "link", AbstractString), need(d, "abstract", AbstractString), need(d, "text", AbstractString))

author_from(d) = d === nothing ? nothing :
    Author(need(d, "id", AbstractString), need(d, "name", AbstractString), String[x for x in need(d, "document_ids", AbstractVector)])

cti_from(d) = d === nothing ? nothing : String(need(d, "level", AbstractString)) => String(need(d, "value", AbstractString))

"A step from the JSON kept in the tree (`step_dict(p; stored=true)`) and what the kit read of it (`trace_from`)."
function step_from(d, trace::Trace, ms::Dict{String,Float64}, answer)
    meta = need(d, "metadiscipline", Union{Nothing,AbstractDict})
    Step(need(d, "query", AbstractString), need(d, "profile", AbstractString), need(d, "profile_name", AbstractString), Symbol(need(d, "mode", AbstractString)),
         need(d, "repo", AbstractString), cti_from(need(d, "cti", Union{Nothing,AbstractDict})), meta === nothing ? "" : String(need(meta, "key", AbstractString)),
         author_from(need(d, "author", Union{Nothing,AbstractDict})), Result[result_from(x) for x in need(d, "results", AbstractVector)], ms, answer, trace)
end
