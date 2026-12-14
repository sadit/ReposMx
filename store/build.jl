# ReposMx's documents built with RAGWebApps.Store, and checked against today's vectors (phase E of the common corpus
# store; RAGWebApps manual/store.qmd, § Migration):
#
#   build    a corpus at <store>/corpus from the documents of store/export.jl (<store>/input) and the vector cache:
#            the collection `documentos` with its configuration (store/documentos.json), its documents, and then its
#            model (`qwen3-emb-0.6b`, 8-bit codes after a QR rotation with the Float32 vectors kept, as today)
#   control  the startup check, inside the corpus: the 30 queries of experiments/rag_web/denso_vs_exacta.jl, encoded
#            by Ollama with the demo's instruction (web/rag.toml) and kept in <store>/control.f32 and control.json,
#            and their exact top 10 in Store (`Store.write_control!`)
#   counts   the two counts on those queries: the exact top 10 of Store against an exact scan of today's vectors
#            (<index>/dense, the units that build_dense_project took; <store>/input/documentos.refs.txt maps each to
#            its reference), and Store's index against Store's exact search, with the time per query
#   files    the app's files inside the corpus (`Store.put_files!`), under app/metadisciplines/: the official
#            meta-disciplines (metadisciplines/: the official file, the graph and the centers) and the assignment of
#            each document (<index>/dense), with the data's names (web/rag.toml [data.metadisciplines])
#
# Nothing here encodes but the 30 queries. <store> is `store/` beside the index folder (data/store), or --store DIR.
#
# Use: julia +1.13.3 --project=<env with ReposMx, RAGWebApps (branch store) and the engine 0.4> -t 16 store/build.jl
#        build|control|counts|files [--index DIR] [--store DIR] [--cache DIR] [--ollama URL]
#   --cache: the vector cache of the machine, common to the RAGs (manual/store.qmd, § Open points, 4); by default the
#   one that the shared server's server.toml names (`[server] vector_cache`, `vector-cache` beside it), found at
#   ../Portero-Demos/servidor/server.toml or at $RAGWEBAPPS_SERVER.

using ReposMx, RAGWebApps, JSON, TOML, Dates, HTTP, Mmap, LinearAlgebra
const S = RAGWebApps.Store

const ROOT = dirname(@__DIR__)
const MODEL = "qwen3-emb-0.6b"
const PROVIDER = "qwen3-embedding:0.6b-fp16"
const DIM = 1024
const COLLECTION = "documentos"
const SERVER = get(ENV, "RAGWEBAPPS_SERVER", joinpath(dirname(ROOT), "Portero-Demos", "servidor", "server.toml"))
const QUERIES = ["redes neuronales para clasificar imágenes", "calidad del agua en acuíferos", "violencia de género en universidades",
    "resistencia a antibióticos en bacterias", "migración de jornaleros agrícolas", "síntesis de nanopartículas de plata",
    "historia de la revolución mexicana en Michoacán", "diabetes tipo 2 en adultos mayores", "energía solar fotovoltaica en viviendas",
    "lenguas indígenas y educación", "control de plagas en maíz", "sismos en la ciudad de México", "aprendizaje profundo para texto en español",
    "turismo y desarrollo local", "biodiversidad de anfibios", "política fiscal y crecimiento económico", "fibra óptica y sensores",
    "obesidad infantil y alimentación", "derecho a la consulta de pueblos indígenas", "corrosión de aceros", "pesquerías en el golfo de California",
    "salud mental de estudiantes", "remediación de suelos contaminados con metales", "teoría de grafos", "literatura mexicana del siglo XIX",
    "cambio climático y agricultura", "dengue y mosquitos Aedes", "microfinanzas y pobreza", "robótica móvil", "arquitectura vernácula"]

instruction() = TOML.parsefile(joinpath(ROOT, "web", "rag.toml"))["encoder"]["instruction"]
say(x...) = (println(Dates.format(now(), "HH:MM:SS "), x...); flush(stdout))
overlap(a, b) = length(intersect(Set(a), Set(b)))

function build(store_dir, cache_dir)
    corpus = joinpath(store_dir, "corpus")
    isdir(joinpath(corpus, "tree")) || S.create(corpus; name="reposmx")
    cache = S.VectorCache(cache_dir)
    s = S.open(corpus; write=true, cache)
    try
        if !haskey(s.collections, COLLECTION)
            file = joinpath(@__DIR__, "$COLLECTION.json")
            c = S.plain(JSON.parse(read(file, String)))
            S.check_keys(c, ("fields", "facets", "derived", "recipe"), file)
            S.add_collection!(s, COLLECTION; fields=c["fields"], facets=c["facets"], derived=c["derived"], recipe=c["recipe"])
        end
        t1 = @elapsed r = S.upsert!(s, joinpath(store_dir, "input", "$COLLECTION.jsonl"); cache)
        say(COLLECTION, ": documents in the tree in ", round(t1; digits=1), " s: ", JSON.json(r.counts))
        t2 = 0.0
        if !haskey(s.collections[COLLECTION]["models"]["available"], MODEL)
            t2 = @elapsed S.add_model!(s, COLLECTION, MODEL; dim=DIM, instruction=instruction(), provider=PROVIDER, spec="sq8", cache)
            say(COLLECTION, ": model and first build in ", round(t2; digits=1), " s")
        end
        return Dict{String,Any}("report" => get(r.counts, COLLECTION, Dict()), "seconds_documents" => round(t1; digits=1),
                                "seconds_model" => round(t2; digits=1))
    finally
        t = @elapsed close(s)
        say("closed (compaction) in ", round(t; digits=1), " s")
        close(cache)
    end
end

"The 30 queries, encoded by Ollama as the demo encodes a query (the instruction prepended, nothing appended), normalized."
function encode_queries(ollama)
    Q = Matrix{Float32}(undef, DIM, length(QUERIES))
    for (j, q) in enumerate(QUERIES)
        r = HTTP.post(rstrip(ollama, '/') * "/api/embed", ["Content-Type" => "application/json"],
                      JSON.json(Dict("model" => PROVIDER, "input" => instruction() * q)); readtimeout=300)
        v = Float32.(JSON.parse(String(r.body))["embeddings"][1])
        Q[:, j] = v ./ norm(v)
    end
    return Q
end

function control(store_dir, ollama)
    f = joinpath(store_dir, "control.f32")
    if !isfile(f)
        Q = encode_queries(ollama)
        write(f, Q)
        open(io -> JSON.json(io, Dict("texts" => QUERIES, "model" => PROVIDER, "instruction" => instruction()); pretty=true),
             joinpath(store_dir, "control.json"), "w")
    end
    Q = reshape(reinterpret(Float32, read(f)), DIM, :)
    s = S.open(joinpath(store_dir, "corpus"); write=true)
    try
        t = @elapsed S.write_control!(s, COLLECTION, Q; k=10)
        say(COLLECTION, ": control written in ", round(t; digits=1), " s")
        return Dict{String,Any}("queries" => size(Q, 2), "k" => 10, "seconds" => round(t; digits=1))
    finally
        close(s)
    end
end

"An exact scan of today's vectors (the units of <index>/dense that entered the corpus): the top 10 references per query."
function today_exact(index_dir, store_dir, Q)
    dense = ReposMx.Dense.dense_dir(index_dir)
    refs = readlines(joinpath(store_dir, "input", "$COLLECTION.refs.txt"))
    # the vectors by SHA-1, shard by shard
    row = Dict{String,Tuple{Int,Int}}()
    shards = Matrix{Float16}[]
    for (i, f) in enumerate(sort(filter(endswith(".jsonl"), readdir(joinpath(dense, "textos")))))
        M = reshape(reinterpret(Float16, Mmap.mmap(joinpath(dense, "vectores", replace(f, ".jsonl" => ".f16")))), DIM, :)
        push!(shards, M)
        for (j, l) in enumerate(eachline(joinpath(dense, "textos", f)))
            row[JSON.parse(l)["sha"]] = (i, j)
        end
    end
    shas = String[]
    units = String[]
    for (u, r) in zip(eachline(joinpath(dense, "unidades.jsonl")), refs)
        r == "-" && continue
        push!(shas, JSON.parse(u)["sha"])
        push!(units, r)
    end
    distinct = unique(shas)
    col = Dict(s => k for (k, s) in enumerate(distinct))
    X = Matrix{Float32}(undef, DIM, length(distinct))
    Threads.@threads for k in eachindex(distinct)
        i, j = row[distinct[k]]
        v = Float32.(view(shards[i], :, j))
        X[:, k] = v ./ norm(v)
    end
    scores = X' * Q                                             # distinct texts × queries
    out = Vector{Vector{String}}(undef, size(Q, 2))
    for q in 1:size(Q, 2)
        sc = [scores[col[s], q] for s in shas]
        out[q] = units[partialsortperm(sc, 1:10; rev=true)]
    end
    return out, length(units)
end

function counts(index_dir, store_dir)
    Q = reshape(reinterpret(Float32, read(joinpath(store_dir, "control.f32"))), DIM, :)
    nq = size(Q, 2)
    today, n = today_exact(index_dir, store_dir, Q)
    s = S.open(joinpath(store_dir, "corpus"))
    try
        info = S.info(s)["collections"][COLLECTION]
        t = @elapsed ex = S.exact_search(s, COLLECTION, Q, 10)
        exact = [[h.unit_id for h in hs] for hs in ex]
        S.search(s, COLLECTION, Q[:, 1], 10)
        tq = @elapsed idx = [[h.unit_id for h in S.search(s, COLLECTION, Q[:, j], 10)] for j in 1:nq]
        x = Dict{String,Any}("queries" => nq, "rows" => info["rows"], "documents" => info["documents"], "units_today" => n,
            "exact_vs_today_exact" => round(sum(overlap(today[j], exact[j]) for j in 1:nq) / (10nq); digits=4),
            "index_vs_exact" => round(sum(overlap(idx[j], exact[j]) for j in 1:nq) / (10nq); digits=4),
            "ms_per_query_index" => round(1000tq / nq; digits=2), "seconds_exact_scan" => round(t; digits=1))
        say(COLLECTION, ": ", JSON.json(x))
        return x
    finally
        close(s)
    end
end

function files(index_dir, store_dir)
    names = TOML.parsefile(joinpath(ROOT, "web", "rag.toml"))["data"]["metadisciplines"]
    src = [joinpath(ROOT, "metadisciplines", names[k]) for k in ("official_file", "graph_file", "centers_file")]
    push!(src, joinpath(ReposMx.Dense.dense_dir(index_dir), names["assignments_file"]))
    out = ["app/metadisciplines/" * basename(f) => read(f) for f in src]
    s = S.open(joinpath(store_dir, "corpus"); write=true)
    try
        S.put_files!(s, out)
    finally
        close(s)
    end
    foreach(((p, b),) -> say(p, ": ", length(b), " bytes"), out)
    return Dict{String,Any}("files" => length(out), "bytes" => sum(length(b) for (_, b) in out))
end

function main()
    args = copy(ARGS)
    opt(name, default) = (i = findfirst(==(name), args); i === nothing ? default : (v = args[i+1]; deleteat!(args, i:i+1); v))
    index_dir = opt("--index", ReposMx.Config.DEFAULT_INDEX_DIR)
    store_dir = opt("--store", joinpath(dirname(abspath(index_dir)), "store"))
    cache_dir = opt("--cache", nothing)
    cache_dir === nothing && "build" in args && (cache_dir = RAGWebApps.server_vector_cache(SERVER))
    ollama = opt("--ollama", "http://127.0.0.1:11434")
    length(args) == 1 || error("usage: store/build.jl build|control|counts|files [--index DIR] [--store DIR] [--cache DIR] [--ollama URL]")
    cmd = only(args)
    res = cmd == "build" ? build(store_dir, cache_dir) : cmd == "control" ? control(store_dir, ollama) :
          cmd == "counts" ? counts(index_dir, store_dir) : cmd == "files" ? files(index_dir, store_dir) : error("unknown $cmd")
    f = joinpath(store_dir, "summary.json")
    all_ = isfile(f) ? S.plain(JSON.parse(read(f, String))) : Dict{String,Any}()
    all_[cmd] = merge(res, Dict{String,Any}("date" => string(now())))
    open(io -> JSON.json(io, all_; pretty=true), f, "w")
end

main()
