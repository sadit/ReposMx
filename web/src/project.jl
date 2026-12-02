# What is particular to ReposMx, read from rag.toml: its settings, the names its data uses and the limits per user,
# session and service. This is the data handler: the only place that knows how the data names things. The rest of the
# code asks by its own names (`data_name("record.title")`) and never writes a data name; the data keeps the language
# of its source (the user's decision, 2026-12-02). Same API as RAG-Ambiental's system/web/src/project.jl.

const PROJECT = Ref{Dict{String,Any}}(Dict{String,Any}())
const PROJECT_FILE = Ref("")

default_project_file() = get(ENV, "REPOSMX_RAG_CONFIG", joinpath(dirname(@__DIR__), "rag.toml"))

"""
    data_name(key) -> String

The name the data uses for the code's `key`, a path into the `[data]` tables of rag.toml: `data_name("record.link")`
is `"liga"` here. It fails if the file lacks it; `check_data_names` checks at startup every key the code asks for.
"""
function data_name(key::AbstractString)
    node = get(PROJECT[], "data", nothing)
    for part in split(key, '.')
        (node isa AbstractDict && haskey(node, part)) || error("$(PROJECT_FILE[]) has no data.$key")
        node = node[part]
    end
    node isa AbstractString || error("data.$key in $(PROJECT_FILE[]) is not a name")
    String(node)
end

"Like `data_name`, but `nothing` when the file does not name it (fields that only some projects have)."
optional_data_name(key::AbstractString) = try data_name(key) catch; nothing end

"The field of `d` (a record, a profile, a file's item) that the data calls `data_name(key)`; `default` if it is not there."
dget(d::AbstractDict, key::AbstractString, default=nothing) = get(d, data_name(key), default)

"The same for a named tuple (the dense search's hits)."
hit_field(h::NamedTuple, key::AbstractString) = getproperty(h, Symbol(data_name(key)))

"A setting of the project (`[documents]`, `[cti]`), by its path: `setting(\"cti.levels\")`."
function setting(key::AbstractString)
    node = PROJECT[]
    for part in split(key, '.')
        (node isa AbstractDict && haskey(node, part)) || error("$(PROJECT_FILE[]) has no $key")
        node = node[part]
    end
    node
end

"The name of the project (`[project] name`), for /api/health and the startup line."
project_name() = String(get(get(PROJECT[], "project", Dict()), "name", ""))

# ---------------------------------------------------------------------------------------------------------
# Limits

"""
The limits in force and the planned ones. `max_steps` and the service ones are enforced today; `users` (guest,
registered, all the guests together, shared links) is PLAN.md 2.38's design of RAG-Ambiental, checked now and enforced
when the accounts are in. An environment variable overrides the file (the names serve.sh and generator.env use).
"""
struct Limits
    max_steps::Int                             # questions per conversation, for everyone while there are no users
    concurrent_searches::Int
    answer_queue::Int
    writers::Int
    fragments::Int
    suggestions::Int
    users_enabled::Bool
    guest::NamedTuple{(:questions_per_session, :saves_sessions, :ttl_days),Tuple{Int,Bool,Int}}
    registered::NamedTuple{(:questions_per_session, :saves_sessions, :session_ttl_days),Tuple{Int,Bool,Int}}
    guests::NamedTuple{(:new_per_day, :daily_credits, :per_guest_daily_credits),Tuple{Int,Float64,Float64}}
    share_ttl_days::Int
end
const LIMITS = Ref{Limits}()

function read_limits(p::AbstractDict)
    table(path...) = foldl((d, k) -> (haskey(d, k) && d[k] isa AbstractDict) ? d[k] : error("$(PROJECT_FILE[]) has no [$(join(path, '.'))]"), path; init=p)
    function value(d, k, T; env="", min=0)
        haskey(d, k) || error("$(PROJECT_FILE[]): missing $k")
        v = d[k]
        if !isempty(env) && haskey(ENV, env)
            v = T === Bool ? ENV[env] in ("1", "true") : parse(T, ENV[env])
        end
        v isa Real && T !== Bool && (v = T(v))
        v isa T || error("$(PROJECT_FILE[]): $k must be $T")
        T !== Bool && v < min && error("$(PROJECT_FILE[]): $k must be at least $min" * (isempty(env) ? "" : " ($env)"))
        v
    end
    ses, svc = table("limits", "session"), table("limits", "service")
    usr = table("users")
    gst, reg, gsts, shr = table("users", "guest"), table("users", "registered"), table("users", "guests"), table("users", "shares")
    Limits(value(ses, "max_steps", Int; env="REPOSMX_STEPS", min=1),
           value(svc, "concurrent_searches", Int; env="REPOSMX_CONCURRENT", min=1), value(svc, "answer_queue", Int; env="REPOSMX_QUEUE", min=1),
           value(svc, "writers", Int; env="REPOSMX_WRITERS", min=1), value(svc, "fragments", Int; env="REPOSMX_FRAGMENTS", min=1),
           value(svc, "suggestions", Int; env="REPOSMX_SUGGESTIONS"),
           value(usr, "enabled", Bool),
           (questions_per_session=value(gst, "questions_per_session", Int; min=1), saves_sessions=value(gst, "saves_sessions", Bool), ttl_days=value(gst, "ttl_days", Int; min=1)),
           (questions_per_session=value(reg, "questions_per_session", Int; min=1), saves_sessions=value(reg, "saves_sessions", Bool),
            session_ttl_days=value(reg, "session_ttl_days", Int; min=1)),
           (new_per_day=value(gsts, "new_per_day", Int), daily_credits=value(gsts, "daily_credits", Float64), per_guest_daily_credits=value(gsts, "per_guest_daily_credits", Float64)),
           value(shr, "ttl_days", Int; min=1))
end

"The limits as JSON, for /api/health."
function limits_dict(l::Limits=LIMITS[])
    Dict("session" => Dict("max_steps" => l.max_steps),
         "service" => Dict("concurrent_searches" => l.concurrent_searches, "answer_queue" => l.answer_queue, "writers" => l.writers,
                           "fragments" => l.fragments, "suggestions" => l.suggestions),
         "users" => Dict("enabled" => l.users_enabled, "guest" => Dict(pairs(l.guest)), "registered" => Dict(pairs(l.registered)),
                         "guests" => Dict(pairs(l.guests)), "shares" => Dict("ttl_days" => l.share_ttl_days)))
end

# ---------------------------------------------------------------------------------------------------------

"""
    load_project!(file=default_project_file())

Reads rag.toml: the settings, the data's names and the limits. Called when the module loads (`__init__`) and again by
`main()`; another file with `REPOSMX_RAG_CONFIG`.
"""
function load_project!(file::AbstractString=default_project_file())
    p = TOML.parsefile(file)
    PROJECT_FILE[] = file
    PROJECT[] = p
    for key in ("documents.public_section", "cti.levels", "cti.discipline")
        setting(key)
    end
    setting("cti.discipline") in setting("cti.levels") || error("$file: cti.discipline is not among cti.levels")
    LIMITS[] = read_limits(p)
    p
end

# What the browser and the pages read from the metadisciplines files, with the code's names.
const GROUP_FIELDS = ("key", "name", "name_en", "description", "words", "documents")
const NODE_FIELDS = ("id", "name", "name_en", "description", "color", "documents", "words", "position")
const LINK_FIELDS = ("source", "target", "similarity", "shared", "jaccard")
const ASSIGNMENT_FIELDS = ("document", "metadisciplines")
const OPTIONAL_FIELDS = ("name_en", "description", "shared", "jaccard")       # not every file brings them

"""
    disclaimer(key; values...) -> String

A phrase of the project's disclaimer in the UI language (rag.toml, `[disclaimer.<lang>]`); `{name}` is filled by
keyword, as in `t`. It fails if the file lacks it; `check_data_names` checks at startup every key the code asks for.
"""
function disclaimer(key::AbstractString; kwargs...)
    d = get(get(PROJECT[], "disclaimer", Dict{String,Any}()), LANG[], nothing)
    (d isa AbstractDict && haskey(d, key)) || error("$(PROJECT_FILE[]) has no disclaimer.$(LANG[]).$key")
    isempty(kwargs) ? String(d[key]) : fill_template(String(d[key]), kwargs)
end

"""
Fails if the code asks for a data name that rag.toml does not have: every literal `data_name("…")`, `dget(d, "…")`, `rec_str(m, "…")` and
`hit_field(h, "…")` in the .jl files of `dir`, and the fields of the metadisciplines tables (keys built at run time,
`"metadisciplines.node." * f`, are checked here).
"""
function check_data_names(dir::AbstractString)
    missing_keys = String[]
    for f in readdir(dir; join=true)
        endswith(f, ".jl") && basename(f) != "project.jl" || continue
        code = read(f, String)
        for m in eachmatch(r"\b(?:optional_)?data_name\(\s*\"([^\"$]+)\"\s*\)", code)
            startswith(m.match, "optional_") && continue
            try data_name(m.captures[1]) catch; push!(missing_keys, "$(basename(f)): $(m.captures[1])") end
        end
        for m in eachmatch(r"\b(?:dget|hit_field|rec_str)\(\s*[^,\"()]+,\s*\"([^\"$]+)\"", code)
            try data_name(m.captures[1]) catch; push!(missing_keys, "$(basename(f)): $(m.captures[1])") end
        end
        for m in eachmatch(r"\bdisclaimer\(\s*\"([^\"$]+)\"\s*[;),]", code)
            try disclaimer(m.captures[1]) catch; push!(missing_keys, "$(basename(f)): disclaimer.$(LANG[]).$(m.captures[1])") end
        end
    end
    for (t, fields) in (("group", GROUP_FIELDS), ("node", NODE_FIELDS), ("link", LINK_FIELDS), ("assignment", ASSIGNMENT_FIELDS)), f in fields
        f in OPTIONAL_FIELDS && continue
        try data_name("metadisciplines.$t.$f") catch; push!(missing_keys, "metadisciplines: $t.$f") end
    end
    isempty(missing_keys) || error("$(PROJECT_FILE[]) lacks data names the code uses: " * join(missing_keys, "; "))
    nothing
end

# ---------------------------------------------------------------------------------------------------------
# From the data's names to the code's: what the pages read and what /api/metadisciplines and the maps in the browser get.

"The fields of `d` (as the data names them) that table `table` of rag.toml maps, with the code's names."
function from_data(d::AbstractDict, table::AbstractString, fields)
    out = Dict{String,Any}()
    for f in fields
        name = optional_data_name("$table.$f")
        name !== nothing && haskey(d, name) && (out[f] = d[name])
    end
    out
end

metadiscipline_group(g::AbstractDict) = from_data(g, "metadisciplines.group", GROUP_FIELDS)
metadiscipline_node(n::AbstractDict) = from_data(n, "metadisciplines.node", NODE_FIELDS)
metadiscipline_link(e::AbstractDict) = from_data(e, "metadisciplines.link", LINK_FIELDS)

"The graph file as the browser gets it: `nodes` and `links` with the code's names."
metadiscipline_graph(g::AbstractDict) =
    Dict{String,Any}("nodes" => [metadiscipline_node(n) for n in g[data_name("metadisciplines.nodes")]],
                     "links" => [metadiscipline_link(e) for e in g[data_name("metadisciplines.links")]])
