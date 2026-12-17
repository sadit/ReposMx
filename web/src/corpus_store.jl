# The corpus store: the documents in CorpusStore (the common corpus store, phase E: the collection `documentos`,
# each record a document whose units are named by their section, `ficha`, `inicio-1`, `final-2`; with its metadata,
# its CTI classification and its meta-disciplines as fields and facets, and the app's files of the meta-disciplines),
# and ReposMx's own index beside it (BM25 of documents, authors and references, and the RocksDB database; the user,
# 2026-12-12: they stay outside Store), opened read-only, and the search over them. The metadata of a document is the
# corpus's: the index by words reads it through `Search.SearchEngine`'s `document`. This file knows nothing about HTTP:
# the JSON face and the HTML face use it alike.
#
# Three collections searched separately (user's decision, 2026-11-26):
# - documents: by meaning (the dense one: the record and the first and last parts of the full text) or by words
#   (BM25 of the record). Inside an author's output, the same search restricted to their documents.
# - authors: BM25 over the names of the consolidated profiles; precision matters more than meaning.
# - references: BM25 over the bibliography of each document.
#
# The files of our copy never leave here: a result carries metadata, the link of the record in its repository and the
# text the model reads, which the page shows only if it is from the record (see `is_public`).

import SimilaritySearchEngine: search      # `search(store, ...)` below extends the engine's function

const Search = ReposMx.Search
const Dense = ReposMx.Dense
const EngineIndex = ReposMx.EngineIndex
const SSE = SimilaritySearchEngine
import CorpusStore as Store
"The collection of the documents in the corpus."
const DOCUMENTS = "documentos"
"The units a document can have, by their names (store/export.jl: the record, and up to 3 parts of the start and 3 of the end)."
const UNIT_NAMES = ["ficha"; ["inicio-$i" for i in 1:3]; ["final-$i" for i in 1:3]]

const MODES = (:dense, :bm25)

# ui/<lang>/collections.toml, read once per language folder (kept in the app's settings): [modes], [sections] and
# [cti_levels] tables of key => name. The section keys (the record's, the start and the end of the full text) are data
# values of the dense project; only their names are language.
function collections_toml()
    file = ui_dir("collections.toml")
    st = settings()
    lock(() -> get!(() -> TOML.parsefile(file), st.names, file), st.lock)
end

display_name(table::AbstractString, key::AbstractString) = String(get(get(collections_toml(), table, Dict{String,Any}()), String(key), key))

"The display name of a part of a document (the record, the start or the end of the full text); the key itself if the language file does not name it."
section_name(key::AbstractString) = display_name("sections", key)

"The one collection a conversation searches (rag.toml `[collections] order`): the parts of the documents."
documents_collection() = only(collection_keys())
"The display name of a collection (`[collections]` of ui/<lang>/collections.toml)."
collection_display_name(key::AbstractString) = display_name("collections", key)
"""
What kind of source a collection is, in one line (`[collection_descriptions]` of ui/<lang>/collections.toml): the model
reads each group of fragments with it (here there is one group) and the page shows it over the group.
"""
function collection_description(key::AbstractString)
    d = get(collections_toml(), "collection_descriptions", Dict{String,Any}())
    haskey(d, key) || error("ui/$(ui_lang())/collections.toml lacks collection_descriptions.$key")
    String(d[key])
end
"Fails at startup if a collection lacks its name or its description in the UI language."
function check_collection_strings()
    t = collections_toml()
    missing_ = [x for c in collection_keys() for (table, x) in (("collections", "collections.$c"), ("collection_descriptions", "collection_descriptions.$c"))
                if !haskey(get(t, table, Dict{String,Any}()), c)]
    isempty(missing_) || error("ui/$(ui_lang())/collections.toml lacks: " * join(missing_, ", "))
    nothing
end
"The display name of a search mode (`:dense`, `:bm25`)."
mode_display_name(mode::Union{Symbol,AbstractString}) = display_name("modes", string(mode))
"The display name of a CTI level (`area`, `campo`, `disciplina`)."
cti_level_name(level::AbstractString) = display_name("cti_levels", level)

struct CorpusStore
    engine::Search.SearchEngine
    corpus::Union{Nothing,Store.Corpus}         # the documents (CorpusStore); `nothing`: search by words only
    encoder::Encoder                 # RAGWebApps
    repos::Vector{String}
    units::Int                     # of the dense project; 0 if unknown
    documents::Int                 # with a record in the dense one; 0 if unknown
    cti::Vector{Pair{String,Vector{@NamedTuple{name::String, items::Int}}}}   # level => values, from the followers
    disciplines::Vector{@NamedTuple{name::String, items::Int, area::String, field::String}}   # to choose, by their path
    metadisciplines::Vector{Dict{String,Any}}   # the meta-disciplines (the official file), by name, with the code's names (project.jl)
    meta_docs::Dict{String,Set{String}}         # key => documents, to filter the search by words
    doc_metas::Dict{String,Vector{String}}      # document => keys, to show them in each result
    graph::Union{Nothing,Dict{String,Any}}      # the graph file, for the map, with the code's names: `nodes` and `links` (project.jl)
    colors::Dict{String,String}                 # key => "#rrggbb" (the graph, experiments/rag_web/colorea_metadisciplinas.py)
    centers::Dict{String,Vector{Float32}}       # key => center (the centers file), to list the most representative
end
has_metadisciplines(s::CorpusStore) = !isempty(s.metadisciplines)
metadiscipline_name(s::CorpusStore, key) = (i = findfirst(g -> g["key"] == key, s.metadisciplines); i === nothing ? key : string(s.metadisciplines[i]["name"]))
metadiscipline_color(s::CorpusStore, key) = get(s.colors, key, "")

# The CTI classification (SECIHTI catalogs) as the repositories declare it, by level (EngineIndex.CTI_FOLLOWERS): it is
# searched in the partition of a project follower, with the same score as the global search. It is declared metadata;
# it is not inferred for the documents that do not bring it (user's decision, 2026-11-26). The levels are data keys
# (the API and the followers use them); their display names are in collections.toml (`cti_level_name`).
cti_levels() = String.(setting("cti.levels"))          # rag.toml [cti]
prettify(x::AbstractString) = uppercasefirst(lowercase(x))
strip_accents(x) = lowercase(Unicode.normalize(String(x); stripmark=true))

has_dense(s::CorpusStore) = s.corpus !== nothing
modes(s::CorpusStore) = has_dense(s) ? MODES : (:bm25,)

"""
Opens the corpus of `corpus` (CorpusStore, store/build.jl), the index by words of `index_dir` and the database
`database` (store/index.jl), and the corpus records of `data_dir` (the list of repositories). It is opened from the
main thread: reopening a text project parallelizes inside (`@BATCHES`) and that cannot run from a task. The indexes
of authors and references are opened here and not in the first query that asks for them. The meta-disciplines (their
official file, graph and centers, and the assignment of each document) are files of the corpus (store/build.jl files).
`report` receives the startup lines.
"""
function open_store(; data_dir::AbstractString, index_dir::AbstractString, database::AbstractString, corpus::AbstractString,
                    encoder::Encoder, report=println)
    c = nothing
    if isdir(joinpath(corpus, "tree"))
        secs = @elapsed c = Store.open(corpus)
        report("  corpus $(corpus): version $(c.meta["version"]), $(round(secs; digits=1)) s")
    end
    secs = @elapsed begin
        engine = Search.SearchEngine(; index_dir, data_dir, db_dir=database,
                                     document=c === nothing ? (key -> nothing) : (key -> record_of(c, key)))
        engine.docs === nothing && error("no document index in $index_dir (store/index.jl)")
        Search.ensure_authors_loaded!(engine)
        Search.ensure_docs_refs_loaded!(engine)
    end
    report("  BM25 of documents, authors and references: $(round(secs; digits=1)) s")
    p = corpus_parts(c; report)
    CorpusStore(engine, c, encoder, sort!(ReposMx.Storage.list_repo_names(; data_dir)), p.units, p.documents, p.cti, p.disciplines,
                p.metadisciplines, p.meta_docs, p.doc_metas, p.graph, p.colors, p.centers)
end

"""
What the service takes from the corpus `c` (`nothing`: search by words only): the counts of the dense collection, the
CTI classification from its facets, and the meta-disciplines (their official file, graph and centers, and the
assignment of each document), which are files of the corpus.
"""
function corpus_parts(c::Union{Nothing,Store.Corpus}; report=println)
    units, documents = 0, 0
    cti = Pair{String,Vector{@NamedTuple{name::String, items::Int}}}[]
    if c === nothing
        report("  no corpus: search by words only")
    else
        x = Store.info(c)["collections"][DOCUMENTS]
        units, documents = x["rows"] - x["deleted_rows"], x["documents"]
        report("  dense: $(units) parts of $(documents) documents")
        # the values of each level of the CTI classification, from the corpus's facets
        cti = [level => sort!([(name=String(k), items=Int(v)) for (k, v) in Store.facet_counts(c, DOCUMENTS, level)]; by=x -> x.name)
               for level in cti_levels()]
        report("  declared CTI classification: " * join(("$(length(v)) $(n)s" for (n, v) in cti), ", "))
    end
    # to choose a discipline arriving through its area and its field (the CTI tree): each one with its path
    paths = ReposMx.Catalogs.cti_paths()
    disciplines = isempty(cti) ? @NamedTuple{name::String, items::Int, area::String, field::String}[] :
        sort!([(name=x.name, items=x.items, area=first(p), field=last(p))
               for x in Dict(cti)[setting("cti.discipline")] for p in get(paths, x.name, [("", "")])]; by=x -> (x.area, x.field, x.name))
    # the official meta-disciplines and the assignment of each document (a document falls in one or two): files of the
    # corpus, with the data's names (rag.toml); the dense search has their facet, the one by words is filtered here
    metadisciplines, meta_docs, graph = Dict{String,Any}[], Dict{String,Set{String}}(), nothing
    doc_metas = Dict{String,Vector{String}}()
    colors, centers = Dict{String,String}(), Dict{String,Vector{Float32}}()
    mfile(name) = "app/metadisciplines/" * data_name("metadisciplines.$name")
    official = c === nothing ? nothing : app_json(c, mfile("official_file"))
    assignments = c === nothing ? nothing : Store.read_file(c, mfile("assignments_file"))
    if official !== nothing && assignments !== nothing
        metadisciplines = sort!([metadiscipline_group(g) for g in official[data_name("metadisciplines.groups")]];
                                by=g -> strip_accents(string(g["name"])))
        for l in eachline(IOBuffer(assignments))
            r = JSON.parse(l)
            doc, ms = string(dget(r, "metadisciplines.assignment.document")), dget(r, "metadisciplines.assignment.metadisciplines")
            doc_metas[doc] = String[string(m) for m in ms]
            for m in ms; push!(get!(Set{String}, meta_docs, string(m)), doc); end
        end
        g = app_json(c, mfile("graph_file"))
        g === nothing || (graph = metadiscipline_graph(g))
        graph === nothing || for n in graph["nodes"]
            col = get(n, "color", nothing)
            col isa AbstractString && (colors[string(n["id"])] = String(col))
        end
        b = Store.read_file(c, mfile("centers_file"))
        if b !== nothing
            order = String.(official[data_name("metadisciplines.center_order")])
            C = reinterpret(Float32, b)
            dim = length(C) ÷ length(order)
            for (i, k) in enumerate(order)
                v = Vector{Float32}(C[(i - 1) * dim + 1:i * dim])
                centers[k] = v ./ sqrt(sum(abs2, v))
            end
        end
        report("  meta-disciplines: $(length(metadisciplines))$(graph === nothing ? "" : ", with graph")")
    end
    return (; units, documents, cti, disciplines, metadisciplines, meta_docs, doc_metas, graph, colors, centers)
end

"""
    reopen_store(old::CorpusStore, corpus; report=println) -> CorpusStore

The corpus of `corpus` opened again, read-only, with what the service takes from it, beside `old`'s index by words,
database and encoder, which stay (they are rebuilt apart, with a restart: docs/plan-rag-web.md). The index by words
takes the documents' metadata from the new corpus from now on; until it is rebuilt, a new document is found by the
dense search only. `old`'s corpus is left open: [`close_corpus`](@ref) closes it once the searches that use it are done.
"""
function reopen_store(old::CorpusStore, corpus::AbstractString; report=println)
    secs = @elapsed c = Store.open(corpus)
    report("  corpus $(corpus): version $(c.meta["version"]), $(round(secs; digits=1)) s")
    p = corpus_parts(c; report)
    old.engine.document = key -> record_of(c, key)
    CorpusStore(old.engine, c, old.encoder, old.repos, p.units, p.documents, p.cti, p.disciplines,
                p.metadisciplines, p.meta_docs, p.doc_metas, p.graph, p.colors, p.centers)
end

"A file of the app in the corpus, parsed (`Store.read_file`), or `nothing`."
app_json(c::Store.Corpus, path::AbstractString) = (b = Store.read_file(c, path); b === nothing ? nothing : JSON.parse(String(b)))

"""
The metadata of a document of the corpus by its key (`"<repo>:<id>"`), as a corpus record has it (the data's names,
rag.toml `[data.record]`): the document's fields, its id, its title and its link. `nothing` if it is not there.
"""
function record_of(c::Store.Corpus, key::AbstractString)
    h = try
        Store.header(c, DOCUMENTS, key)
    catch e
        e isa Store.StoreError ? nothing : rethrow()
    end
    h === nothing && return nothing
    m = Dict{String,Any}(get(h, "fields", Dict{String,Any}()))
    m[data_name("record.id")] = last(EngineIndex.split_doc_key(String(h["id"])))
    m[data_name("record.title")] = get(h, "title", "")
    m[data_name("record.link")] = get(h, "link", "")
    return m
end

function close_store(s::CorpusStore)
    close_corpus(s)
    close(s.engine)
end
"Closes only the corpus of `s`: after a reopen, the index by words is the new service's too."
close_corpus(s::CorpusStore) = (s.corpus === nothing || close(s.corpus); nothing)

# ---------------------------------------------------------------------------------------------------------
# Documents

struct Result
    repo::String
    doc_id::String                 # the unit's reference in the corpus ("<repo>:<id escaped>/ficha") in the dense one; the document in BM25
    document::String               # "<repo>:<id>"
    score::Float32                 # what it was ordered by (higher is better)
    similarity::Union{Nothing,Float32}
    bm25::Union{Nothing,Float32}
    section::String                # the record's, the start's or the end's (documents.public_section in rag.toml is the record's)
    title::String
    citation::String               # authors · year · type · institution
    link::String                   # the record in its repository
    abstract::String               # the abstract of the record (public metadata)
    text::String                   # what the model reads
end

"The text of the part can be shown: those of the record are public metadata of the entry; those of the full text, no."
is_public(r::Result) = r.section == setting("documents.public_section")

struct Author                      # whose output is searched
    id::String                     # consolidated_id
    name::String
    documents::Vector{String}      # "<repo>:<id>"
end

struct SearchResponse
    query::String
    mode::Symbol
    repo::String                   # "" = all
    cti::Union{Nothing,Pair{String,String}}   # level => value; `nothing` = no filter
    meta::String                   # key of the meta-discipline; "" = no filter
    author::Union{Nothing,Author}
    results::Vector{Result}
    allotment::Allotment           # how the reading was split (RAGWebApps): one collection here, so all of it to `documents`
    ms::Dict{String,Float64}
end

str_field(m, k) = (v = get(m, k, ""); v isa AbstractString ? String(strip(v)) : v === nothing ? "" : string(v))
"A text field of a record, by the code's name (`record.title`): `str_field` with the data's."
rec_str(m, key::AbstractString) = str_field(m, data_name(key))

function citation_of(m)
    cs = dget(m, "record.creators")
    authors = cs isa AbstractVector && !isempty(cs) ? String[strip(string(c)) for c in cs] :
              String[strip(x) for x in split(rec_str(m, "record.creator"), ';') if !isempty(strip(x))]
    a = length(authors) > 4 ? join(first(authors, 3), "; ") * t("core.and_others") : join(authors, "; ")
    year = dget(m, "record.year")
    join(filter(!isempty, [a, year === nothing ? "" : string(year), rec_str(m, "record.type"), rec_str(m, "record.publisher")]), " · ")
end

function make_result(m, doc_id, document, score, sim, bm, section, text)
    Result(rec_str(m, "record.repo"), doc_id, document, score, sim, bm, section, rec_str(m, "record.title"), citation_of(m),
           rec_str(m, "record.link"), rec_str(m, "record.abstract"), text)
end

"An author's output (by their consolidated id, or what best resembles it): their documents."
function author(s::CorpusStore, ref::AbstractString; limit::Int=5000)
    s.engine.db === nothing && return nothing
    p = Search.resolve_consolidated_profile(s.engine, ref)
    p === nothing && return nothing
    docs = ReposMx.DB.get_author_documents_for_group(s.engine.db, dget(p, "author.raw_names"); limit=limit)
    Author(String(dget(p, "author.id")), String(dget(p, "author.name")),
           unique!([EngineIndex.doc_key_of(dget(d, "author_document.repo"), dget(d, "author_document.id")) for d in docs
                    if !isempty(dget(d, "author_document.repo", "")) && !isempty(dget(d, "author_document.id", ""))]))
end


"""
    search(store, query; mode, repo, cti, meta, author, reading, reading_quota, per_document, retrieval) -> SearchResponse

- `:dense`: the query vector against the parts of each document (record, start and end), at most
  `per_document` of the same document. With `author`, the comparison is exact against the parts of their
  documents.
- `:bm25`: words over the record (title, abstract, keywords and conclusions of the entry).

`repo` limits to one repository ("" = all); with `author` it is not used.

`reading` is how many fragments come out (for a conversation, RAGWebApps's `effective_reading`: the least of the profile's,
the user level's `reading_quota` and the one asked). `retrieval` (the profile's, RAGWebApps): `"per_collection"` or
`"combined"`. There is one collection here (`documents`, the parts of every document; rag.toml `[collections]`), so its
share (RAGWebApps's `allot`) is the whole reading either way: the same search.
"""
function search(s::CorpusStore, query::AbstractString; mode::Symbol=:dense, repo::AbstractString="",
                cti::Union{Nothing,Pair{String,String}}=nothing, meta::AbstractString="", author::Union{Nothing,Author}=nothing,
                reading::Int=10, reading_quota::Int=reading, per_document::Int=2, retrieval::AbstractString="per_collection")
    a = allot(reading, retrieval, collection_keys(); reading_quota)            # RAGWebApps: one collection, its share is all of it
    k = a.collection_share
    author === nothing || ((cti, meta) = (nothing, ""))     # inside an author's output it is not filtered by classification
    mode in modes(s) || throw(ArgumentError(t("core.mode_unavailable"; mode=mode)))
    ms = Dict{String,Float64}()
    part = isempty(repo) ? nothing : String(repo)
    results = Result[]
    if mode == :dense
        ms["encode"] = 1000 * @elapsed q = encode(s.encoder, query)
        ms["search"] = 1000 * @elapsed hits = author === nothing ?
            dense_search(s, q, k, part, cti, meta, per_document) :
            among_documents(s, q, author.documents, k, per_document)
        ms["texts"] = 1000 * @elapsed append!(results, dense_results(s, hits))
    else
        # letters, photographs, earthquakes and datasets stay only as metadata (Corpus.NON_TEXT_TYPES): they are in
        # the index by words but not in this collection nor in what the model reads
        # (a filter of the engine is a function of the item's record: its doc_id, the document's key, and its keywords,
        # Indexing.doc_keywords)
        in_meta = isempty(meta) ? nothing : get(s.meta_docs, meta, Set{String}())
        filter0 = author === nothing ? r -> is_text_record(r) :
            let docs = Set(author.documents)
                r -> is_text_record(r) && r.doc_id in docs
            end
        filter_ = in_meta === nothing ? filter0 : r -> filter0(r) && r.doc_id in in_meta
        ms["search"] = 1000 * @elapsed hits = cti === nothing ?
            Search._ftsearch(s.engine.docs, query, k; partition=author === nothing && part !== nothing ? "repo=" * part : nothing,
                             policy=EngineIndex.QUERY_POLICY, filter=filter_) :
            ftsearch_cti(s, query, k, cti, isempty(repo) ? filter_ : r -> filter_(r) && ("repo=" * repo) in r.keywords)
        ms["texts"] = 1000 * @elapsed for h in hits
            m = Search._hit_meta(s.engine, h)
            m === nothing && continue
            d = something(h.doc_id, "")
            push!(results, make_result(m, d, d, -h.distance, nothing, -h.distance, setting("documents.public_section"), ReposMx.Units.record_text(m)))
        end
    end
    SearchResponse(String(query), mode, String(repo), cti, String(meta), author, results, a, ms)
end

const MAX_DOCUMENT_LIST_SIZE = 100      # the most documents a list (`/list`) shows: its `list_size`

struct ListError <: Exception
    msg::String
end

"""
    list_documents(store, query; mode, repo, cti, meta, list_size) -> (results, order)

Only list, without a written answer: up to `list_size` documents (one per document) with the filters.
- With a query: those of the search (`mode`), like `search`.
- Without a query and with a meta-discipline: the closest to its center (the most representative), with the other
  filters.
- Without a query, without a meta-discipline and with a discipline: the closest to the name of the discipline (by
  words if there is no dense one).
- Without a query nor one of those two: `ListError`, because a repository alone gives no meaningful order.
"""
function list_documents(s::CorpusStore, query::AbstractString; mode::Symbol=:dense, repo::AbstractString="",
                        cti::Union{Nothing,Pair{String,String}}=nothing, meta::AbstractString="", list_size::Int=MAX_DOCUMENT_LIST_SIZE)
    list_size = clamp(list_size, 1, MAX_DOCUMENT_LIST_SIZE)
    if !isempty(query)
        r = search(s, query; mode, repo, cti, meta, reading=list_size, per_document=1)          # the list's size (no model reads it)
        return r.results, t("core.list.by_similarity"; query=query, how=t(mode == :dense ? "core.list.how_dense" : "core.list.how_bm25"))
    end
    part = isempty(repo) ? nothing : String(repo)
    if !isempty(meta) && has_dense(s) && haskey(s.centers, meta)
        hits = dense_search(s, s.centers[meta], list_size, part, cti, meta, 1)
        return dense_results(s, hits), t("core.list.nearest_center")
    elseif cti !== nothing
        name = prettify(last(cti))
        r = search(s, name; mode=has_dense(s) ? :dense : :bm25, repo, cti, meta, reading=list_size, per_document=1)
        return r.results, t("core.list.nearest_discipline"; name=name)
    end
    throw(ListError(t("core.list.need_filter")))
end

"""
Whether an item of the index by words is academic work in text (`Corpus.is_text_document`, from its keyword `type=`):
letters, photographs, events and datasets stay only as metadata.
"""
const NON_TEXT = Set("type=" * lowercase(replace(x, "=" => " ")) for x in ReposMx.Corpus.NON_TEXT_TYPES)
is_text_record(r) = !any(in(NON_TEXT), r.keywords)

"The section of a unit by its name (`ficha`, `inicio-2` -> `inicio`): the data's values of `dense_hit.section`."
section_of(name::AbstractString) = String(first(split(name, '-'; limit=2)))

"The results of the dense one with their metadata: the document's from the corpus, the unit's text from its file."
function dense_results(s::CorpusStore, hits)
    out = Result[]
    metas = Dict{String,Any}()
    for h in hits
        m = get!(() -> record_of(s.corpus, h.doc_id), metas, h.doc_id)
        m === nothing && continue
        u = try
            Store.node(s.corpus, DOCUMENTS, h.unit_id)
        catch e
            e isa Store.StoreError ? nothing : rethrow()
        end
        u === nothing && continue
        push!(out, make_result(m, h.unit_id, h.doc_id, h.score, h.score, nothing, section_of(last(h.names)), String(u["text"])))
    end
    out
end

"At most `per_document` of each document (0: no limit), the first `k`."
function per_doc(hits, k, per_document)
    chosen, count = Store.Hit[], Dict{String,Int}()
    for h in hits
        per_document > 0 && get(count, h.doc_id, 0) >= per_document && continue
        count[h.doc_id] = get(count, h.doc_id, 0) + 1
        push!(chosen, h)
        length(chosen) == k && break
    end
    chosen
end

"""
The dense one with the filters, through the corpus's facets: the meta-discipline, or else the CTI value, or else the
repository, is the facet the search runs inside; the others are a filter of the row's keywords (`<facet>=<value>`).
"""
function dense_search(s::CorpusStore, q, k, part, cti, meta, per_document)
    conds = String[]
    isempty(meta) || push!(conds, data_name("metadisciplines.follower") * "=" * meta)
    cti === nothing || push!(conds, first(cti) * "=" * last(cti))
    part === nothing || push!(conds, "repo=" * part)
    facet = isempty(conds) ? nothing : popfirst!(conds)
    n = per_document > 0 ? max(5k, 50) : k
    hits = isempty(conds) ? Store.search(s.corpus, DOCUMENTS, q, n; facet) :
        Store.search(s.corpus, DOCUMENTS, q, n; facet, filter=r -> all(in(r.keywords), conds), candidates=20n)
    per_doc(hits, k, per_document)
end

"""
Exact against the units of some documents (an author's output): their vectors as the corpus keeps them
(`Store.vectors`), compared with the query.
"""
function among_documents(s::CorpusStore, q, documents, k, per_document)
    refs = [Store.ref(d, [n]) for d in documents for n in UNIT_NAMES]
    vs = Store.vectors(s.corpus, DOCUMENTS, refs)
    hits = Store.Hit[]
    for (ref, v) in vs
        doc, names = Store.parse_ref(ref)
        push!(hits, Store.Hit(ref, doc, names, Float32(sum(q .* v)), nothing))
    end
    sort!(hits; by=h -> -h.score)
    per_doc(hits, k, per_document)
end

"BM25 in the partition `cti` (level => value) of the follower of `docs_content`; no results if the value does not exist."
function ftsearch_cti(s::CorpusStore, query, k, cti, filter_)
    try
        v = SSE.open_follower(s.engine.docs, string(first(cti), "=", last(cti)))
        SSE.ftsearch(v, query, k; policy=EngineIndex.QUERY_POLICY, filter=filter_, candidates=max(20k, 200))
    catch e
        e isa SSE.UnknownPartition || rethrow()
        SSE.SearchResult[]
    end
end

# ---------------------------------------------------------------------------------------------------------
# Authors and references: lists, without a written answer.

"Author profiles by name (BM25 over `authors_name`)."
function search_authors(s::CorpusStore, query::AbstractString; repo::AbstractString="", list_size::Int=20)
    secs = @elapsed r = Search.search_authors(s.engine, query; top=list_size, repo=isempty(repo) ? nothing : String(repo))
    r["authors"], 1000secs
end

struct WithReferences
    document::String
    title::String
    citation::String
    link::String
    total::Int                     # references of the document
    matching::Vector{String}       # those that share the most words with the query
    bm25::Float32
end

words_of(x) = Set(w for w in split(lowercase(Unicode.normalize(String(x); stripmark=true)), r"[^\p{L}\p{N}]+") if length(w) > 2)

"Documents whose bibliography matches the query (BM25 over `docs_refs`), with the references that match best."
function search_references(s::CorpusStore, query::AbstractString; repo::AbstractString="", list_size::Int=20, per_document::Int=3)
    secs = @elapsed begin
        hits = Search._ftsearch(s.engine.refs, query, list_size; partition=isempty(repo) ? nothing : "repo=" * repo,
                                policy=EngineIndex.QUERY_POLICY, filter=nothing)
        keys = [something(h.doc_id, "") for h in hits]
        q = words_of(query)
        out = WithReferences[]
        for (h, key) in zip(hits, keys)
            m = Search._hit_meta(s.engine, h)                       # the document's metadata: the corpus's
            m === nothing && continue
            # its references: ReposMx's database (they stay outside the corpus)
            r_repo, r_id = EngineIndex.split_doc_key(key)
            refs = [rec_str(r, "record.reference_text") for r in ReposMx.DB.get_document_references(s.engine.db, r_repo, r_id) if r isa AbstractDict]
            filter!(!isempty, refs)
            points = [length(intersect(q, words_of(r))) for r in refs]
            order = sortperm(points; rev=true)
            matching = [refs[i] for i in first(order, per_document) if points[i] > 0]
            push!(out, WithReferences(key, rec_str(m, "record.title"), citation_of(m), rec_str(m, "record.link"), length(refs), matching, -h.distance))
        end
    end
    out, 1000secs
end
