# The steps of a conversation: what this demo keeps of each question. The conversation itself (the live ones, the limit
# of steps, the history, the profile copy, the times, cost and versions of each step) is RAGKit's
# (`Conversation{Step}`, `Conversations{Step}`); here are the step's own fields and how they go to JSON (`step_dict`, the
# kit's hook). Each question is searched alone. There are no saved sessions here (docs/plan-rag-web.md, phase 5): the
# conversations live in the process memory and are lost on restart.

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
    trace::Trace                               # times, versions (RAGKit)
end
Step(r::SearchResponse, profile::Profile, trace::Trace) = Step(r.query, profile.key, profile_name(profile.key), r.mode, r.repo, r.cti, r.meta, r.author, r.results, r.ms, nothing, trace)

"The step's own fields as JSON (the kit adds `times`, `cost`, `versions`, `answer` and `rewrite_request`)."
step_dict(p::Step) = (s = service(); Dict{String,Any}(
    "query" => p.query, "profile" => p.profile, "profile_name" => p.profile_name, "mode" => String(p.mode), "repo" => p.repo, "cti" => cti_dict(p.cti),
    "metadiscipline" => metadiscipline_dict(s, p.meta), "author" => as_dict(s, p.author), "results" => [as_dict(s, x) for x in p.results]))
