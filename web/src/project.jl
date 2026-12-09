# What is particular to ReposMx, read from rag.toml: its settings and how its data maps to the code's names. The parts every
# RAG has (the data's names, the disclaimer, the limits, `load_project!`) are RAGWebApps's (RAGWebApps/src/config.jl); this file is
# the app's hook (`load_settings!`, RAGWEBAPPS_APP's `load_settings`) and its own helpers. The code asks by its own names
# (`data_name("record.title")`) and never writes a data name; the data keeps the language of its source.

"The field of `d` (a record, a profile, a file's item) that the data calls `data_name(key)`; `default` if it is not there."
dget(d::AbstractDict, key::AbstractString, default=nothing) = get(d, data_name(key), default)

"The same for a named tuple (the dense search's hits)."
hit_field(h::NamedTuple, key::AbstractString) = getproperty(h, Symbol(data_name(key)))

"A setting of the project (`[documents]`, `[cti]`), by its path: `setting(\"cti.levels\")`."
function setting(key::AbstractString)
    node = project()
    for part in split(key, '.')
        (node isa AbstractDict && haskey(node, part)) || error("$(project_file()) has no $key")
        node = node[part]
    end
    node
end

"The collections a conversation searches (rag.toml `[collections] order`): the profiles name them."
collection_keys() = String.(setting("collections.order"))

"""
This app's settings, kept in the App (RAGWebApps's `app_settings`), not in the module: one process can serve two rag.toml.
Its rag.toml settings are read through `setting` (the project the App holds); here, what is read once from the language
folder: ui/<lang>/collections.toml, by file.
"""
struct Settings
    names::Dict{String,Dict{String,Any}}
    lock::ReentrantLock
end
settings() = app_settings()::Settings

"The app's settings in rag.toml (`[documents]`, `[cti]`, `[collections]`); run by every `load_project!` (RAGWEBAPPS_APP's `load_settings`)."
function load_settings!(p::AbstractDict)
    for key in ("documents.public_section", "cti.levels", "cti.discipline", "collections.order")
        setting(key)
    end
    setting("cti.discipline") in setting("cti.levels") || error("$(project_file()): cti.discipline is not among cti.levels")
    app_settings!(Settings(Dict{String,Dict{String,Any}}(), ReentrantLock()))
    nothing
end

# What the browser and the pages read from the metadisciplines files, with the code's names.
const GROUP_FIELDS = ("key", "name", "name_en", "description", "words", "documents")
const NODE_FIELDS = ("id", "name", "name_en", "description", "color", "size", "words", "position")   # size: its documents, the area on the map
const LINK_FIELDS = ("source", "target", "similarity", "shared", "jaccard")
const ASSIGNMENT_FIELDS = ("document", "metadisciplines")
const OPTIONAL_FIELDS = ("name_en", "description", "shared", "jaccard")       # not every file brings them

"The data keys this app builds at run time (the fields of the metadisciplines tables), which `check_data_names` cannot find by scanning the code."
required_data_keys() = ["metadisciplines.$t.$f" for (t, fields) in (("group", GROUP_FIELDS), ("node", NODE_FIELDS), ("link", LINK_FIELDS), ("assignment", ASSIGNMENT_FIELDS))
                        for f in fields if !(f in OPTIONAL_FIELDS)]

"What `check_data_names` also reads: the app's own helpers that take a data key as their second argument."
const DATA_PATTERNS = [r"\b(?:dget|hit_field|rec_str)\(\s*[^,\"()]+,\s*\"([^\"$]+)\""]

# ---------------------------------------------------------------------------------------------------------
# From the data's names to the code's: what the pages read and what /api/metadisciplines and the maps in the browser get.

metadiscipline_group(g::AbstractDict) = from_data(g, "metadisciplines.group", GROUP_FIELDS)
metadiscipline_node(n::AbstractDict) = from_data(n, "metadisciplines.node", NODE_FIELDS)
metadiscipline_link(e::AbstractDict) = from_data(e, "metadisciplines.link", LINK_FIELDS)

"The graph file as the browser gets it: `nodes` and `links` with the code's names."
metadiscipline_graph(g::AbstractDict) =
    Dict{String,Any}("nodes" => [metadiscipline_node(n) for n in g[data_name("metadisciplines.nodes")]],
                     "links" => [metadiscipline_link(e) for e in g[data_name("metadisciplines.links")]])
