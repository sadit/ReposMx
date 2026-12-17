# ReposMx's documents as input documents for CorpusStore (phase E of the common corpus store; RAGWebApps
# manual/store.qmd, § Migration). From the dense export (`<index>/dense/`: unidades.jsonl, textos/, vectores/) and the
# corpus records (`<data>/repos/<repo>/corpus.jsonl`), it writes:
#
#   <store>/input/documentos.jsonl          one input document per line (Store's way in); <store> is `store/` beside
#                                           the index folder (data/store), or --store DIR
#   <store>/input/documentos.refs.txt  the reference in Store of each unit of unidades.jsonl that enters, one per
#                                           line, `-` for one that does not (a document that is not academic work in
#                                           text, as build_dense_project left it out)
#   <store>/input/documentos.json           the counts of the export
#   the vector cache (--cache DIR)          every vector, under the SHA-1 of its text, model `qwen3-emb-0.6b`
#
# The shape (the user, 2026-12-12): the record is the document (`unam:<id>`), and its units are named by their
# section: `ficha` (the record's text, Units.record_text), `inicio-1`… and `final-1`… (the first and the last parts of
# the full text, in the order of the text). The document carries the record's metadata (its title and its link in its
# repository, and the fields below), the CTI classification and the meta-disciplines; the files of our copy (`file`,
# `fulltext_file`) and the references do not enter: the references stay in ReposMx's database. Each vector is of its
# text alone, so the collection's recipe is the text.
#
# Use: julia +1.13.3 --project=web (ReposMx, RAGWebApps and CorpusStore) store/export.jl
#        --cache DIR [--data DIR] [--index DIR] [--store DIR]

using ReposMx, CorpusStore, JSON, Mmap, SHA
const S = CorpusStore
const D = ReposMx.Dense

const MODEL = "qwen3-emb-0.6b"
const DIM = 1024
const BATCH = 20_000
const COLLECTION = "documentos"

include("common.jl")

"Writes vectors to the cache once each, in batches."
mutable struct CacheWriter
    cache::S.VectorCache
    seen::Set{String}
    pending::Vector{Pair{String,Vector{Float32}}}
    written::Int
end
CacheWriter(c) = CacheWriter(c, Set{String}(), Pair{String,Vector{Float32}}[], 0)
function cput!(w::CacheWriter, sha::String, v)
    sha in w.seen && return
    push!(w.seen, sha)
    get(w.cache, MODEL, sha, nothing) === nothing || return
    any(!iszero, v) || error("a null vector for the text $sha")
    push!(w.pending, sha => Vector{Float32}(v))
    length(w.pending) >= BATCH && flush!(w)
end
function flush!(w::CacheWriter)
    isempty(w.pending) && return
    Base.put!(w.cache, MODEL, w.pending)
    w.written += length(w.pending)
    empty!(w.pending)
end

function main()
    args = copy(ARGS)
    opt(name, default) = (i = findfirst(==(name), args); i === nothing ? default : (v = args[i+1]; deleteat!(args, i:i+1); v))
    data_dir = opt("--data", ReposMx.Config.DEFAULT_DATA_DIR)
    index_dir = opt("--index", ReposMx.Config.DEFAULT_INDEX_DIR)
    cache_dir = opt("--cache", nothing)
    store_dir = opt("--store", joinpath(dirname(abspath(index_dir)), "store"))
    cache_dir === nothing && error("usage: store/export.jl --cache DIR [--data DIR] [--index DIR] [--store DIR]")
    dense = D.dense_dir(index_dir)
    out_dir = joinpath(store_dir, "input")
    mkpath(out_dir)
    t0 = time()

    excluded, _ = D._corpus_facts(data_dir)
    metas = D._metadisciplines(dense)
    records = Dict{String,Dict{String,Any}}()
    for repo in ReposMx.Storage.list_repo_names(; data_dir), r in ReposMx.Storage.load_corpus_records(repo; data_dir)
        records[ReposMx.EngineIndex.doc_key_of(repo, string(get(r, "id", "")))] = r
    end
    println("records: ", length(records), ", not text: ", length(excluded), ", with meta-disciplines: ", length(metas)); flush(stdout)

    # The texts and their vectors: shard by shard, in the order of each shard.
    text_of = Dict{String,String}()
    where_ = Dict{String,Tuple{Int,Int}}()
    shards = Matrix{Float16}[]
    for (i, f) in enumerate(sort(filter(endswith(".jsonl"), readdir(joinpath(dense, "textos")))))
        ts = collect(lines(joinpath(dense, "textos", f)))
        v = joinpath(dense, "vectores", replace(f, ".jsonl" => ".f16"))
        M = reshape(reinterpret(Float16, Mmap.mmap(v)), DIM, :)
        size(M, 2) == length(ts) || error("$f: $(length(ts)) texts and $(size(M, 2)) vectors")
        push!(shards, M)
        for (j, t) in enumerate(ts)
            text_of[t["sha"]] = t["texto"]
            where_[t["sha"]] = (i, j)
        end
    end
    println("texts: ", length(text_of)); flush(stdout)

    cache = S.VectorCache(cache_dir; write=true)
    cw = CacheWriter(cache)
    st = Dict{String,Int}()
    count!(k, n=1) = (st[k] = get(st, k, 0) + n)
    refs = String[]
    try
        open(joinpath(out_dir, "$COLLECTION.jsonl.tmp"), "w") do io
            cur, us, ordinal = nothing, Dict{String,Any}[], Dict{String,Int}()
            function emit()
                cur === nothing && return
                JSON.json(io, input_document(cur, records[cur], metas, us)); println(io)
                count!("documents")
                empty!(us); empty!(ordinal)
            end
            for u in lines(joinpath(dense, "unidades.jsonl"))
                key = ReposMx.EngineIndex.doc_key_of(u["repo"], u["id"])
                if key in excluded
                    push!(refs, "-")
                    count!("units_not_text")
                    continue
                end
                haskey(records, key) || error("$key: a unit without a record in the corpus")
                if key != cur
                    emit()
                    cur = key
                end
                sec = String(u["seccion"])
                name = unit_name!(ordinal, sec)
                sha = String(u["sha"])
                text = text_of[sha]
                bytes2hex(sha1(text)) == sha || error("$(u["doc_id"]): the SHA-1 of its text is not $sha")
                i, j = where_[sha]
                cput!(cw, sha, view(shards[i], :, j))
                push!(us, Dict{String,Any}("name" => name, "text" => text))
                push!(refs, S.ref(key, [name]))
                count!("units")
                count!("units_$sec")
            end
            emit()
        end
        flush!(cw)
    finally
        close(cache)
    end
    open(io -> foreach(r -> println(io, r), refs), joinpath(out_dir, "$COLLECTION.refs.txt"), "w")
    mv(joinpath(out_dir, "$COLLECTION.jsonl.tmp"), joinpath(out_dir, "$COLLECTION.jsonl"); force=true)
    res = merge(Dict{String,Any}(st), Dict{String,Any}("vectors_to_cache" => cw.written, "seconds" => round(time() - t0; digits=1),
                                                       "model" => MODEL))
    open(f -> JSON.json(f, res; pretty=true), joinpath(out_dir, "$COLLECTION.json"), "w")
    println(COLLECTION, ": ", JSON.json(res))
end

main()
