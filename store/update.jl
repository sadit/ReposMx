# The weekly update of the corpus in service (docs/plan-rag-web.md): only the documents that the corpus does not have
# yet, after harvest_all, download_all_files, parse_all_documents and build_all_corpus. Driven by store/update.sh.
#
#   pending  the texts of the new documents whose vector the cache lacks, for Colab: <store>/pending/textos/
#            textos-NNNNN.jsonl ({"sha", "texto"} per line, as colab/codifica_colab.py reads them), numbered after the
#            ones already there
#   cache    the vectors Colab left in <store>/pending/vectores/ (one .f16 per file of texts, in its order) into the
#            vector cache; then <store>/pending moves to <store>/pending-<date and time>
#   export   <store>/update/documentos.jsonl with only the new documents (every vector in the cache, or it fails), and
#            their meta-disciplines appended to the assignment (<index>/dense/metadisciplinas_documentos.jsonl): the
#            nearest official center to the document's record and, if the second is within the official margin, that
#            one too (experiments/rag_web/asigna_metadisciplinas.jl)
#
# A new document is one whose key the corpus does not have; a record that changed is not updated here (the whole
# export, store/export.jl, does it). The units are cut as the whole export cut them (Dense.export_units, its
# options in <index>/dense/resumen.json), and the documents that are not academic work in text stay out.
#
# Use: julia +1.13.3 --project=web (ReposMx, RAGWebApps and CorpusStore) -t 16 store/update.jl
#        pending|cache|export --cache DIR [--data DIR] [--index DIR] [--store DIR]

using ReposMx, CorpusStore, JSON, Dates, Mmap, SHA, LinearAlgebra
const S = CorpusStore
const D = ReposMx.Dense

const ROOT = dirname(@__DIR__)
const MODEL = "qwen3-emb-0.6b"
const DIM = 1024
const BATCH = 20_000
const COLLECTION = "documentos"

include("common.jl")

say(x...) = (println(Dates.format(now(), "HH:MM:SS "), x...); flush(stdout))

"The units of the documents of the records that `corpus` does not have: key => [(section, text)], and their records."
function new_documents(data_dir, index_dir, corpus_dir)
    opts = JSON.parsefile(joinpath(D.dense_dir(index_dir), "resumen.json"))["opciones"]
    excluded, _ = D._corpus_facts(data_dir)
    c = S.open(corpus_dir)
    units = Dict{String,Vector{Tuple{String,String}}}()
    records = Dict{String,Dict{String,Any}}()
    in_corpus = Set{String}()
    try
        repos = ReposMx.Storage.list_repo_names(; data_dir)
        per_repo = Vector{Any}(undef, length(repos))
        Threads.@threads :dynamic for i in eachindex(repos)
            per_repo[i] = D._repo_units(repos[i], data_dir; first_units=opts["first_units"], last_units=opts["last_units"],
                                        max_chars=opts["max_chars"])
        end
        for us in per_repo, (_, repo, id, _, section, text) in us
            key = ReposMx.EngineIndex.doc_key_of(repo, id)
            (key in excluded || key in in_corpus) && continue
            v = get(units, key, nothing)
            if v === nothing
                header_or_nothing(c, key) === nothing || (push!(in_corpus, key); continue)
                v = units[key] = Tuple{String,String}[]
            end
            push!(v, (section, text))
        end
        for repo in repos, r in ReposMx.Storage.load_corpus_records(repo; data_dir)
            key = ReposMx.EngineIndex.doc_key_of(repo, string(get(r, "id", "")))
            haskey(units, key) && (records[key] = r)
        end
    finally
        close(c)
    end
    missing_ = [k for k in keys(units) if !haskey(records, k)]
    isempty(missing_) || error("$(length(missing_)) documents with units and no record, as $(first(missing_))")
    say("documents in text: $(length(in_corpus) + length(units)); new (not in the corpus): $(length(units)), with $(sum(length, values(units); init=0)) units")
    return units, records
end

header_or_nothing(c, key) = try
    S.header(c, COLLECTION, key)
catch e
    e isa S.StoreError ? nothing : rethrow()
end

function pending(data_dir, index_dir, store_dir, cache_dir)
    units, _ = new_documents(data_dir, index_dir, joinpath(store_dir, "corpus"))
    cache = S.VectorCache(cache_dir)
    todo = Dict{String,String}()
    try
        for us in values(units), (_, text) in us
            sha = bytes2hex(sha1(text))
            haskey(todo, sha) && continue
            get(cache, MODEL, sha, nothing) === nothing && (todo[sha] = text)
        end
    finally
        close(cache)
    end
    dir = joinpath(store_dir, "pending", "textos")
    mkpath(dir)
    have = [parse(Int, m[1]) for f in readdir(dir) for m in (match(r"^textos-(\d+)\.jsonl$", f),) if m !== nothing]
    n = isempty(have) ? 0 : maximum(have)
    queued = Set{String}()
    for f in readdir(dir), t in lines(joinpath(dir, f))
        push!(queued, t["sha"])
    end
    shas = sort!([s for s in keys(todo) if !(s in queued)])
    for chunk in Iterators.partition(shas, BATCH)
        n += 1
        f = joinpath(dir, "textos-$(lpad(n, 5, '0')).jsonl")
        open(f * ".tmp", "w") do io
            for s in chunk
                JSON.json(io, Dict("sha" => s, "texto" => todo[s])); println(io)
            end
        end
        mv(f * ".tmp", f)
    end
    say("texts without a vector: $(length(todo)) ($(length(todo) - length(shas)) already queued); ",
        "$(cld(length(shas), BATCH)) new files of texts in $(dir)")
end

function to_cache(store_dir, cache_dir)
    dir = joinpath(store_dir, "pending")
    isdir(joinpath(dir, "textos")) || (say("nothing pending"); return)
    files = sort(filter(endswith(".jsonl"), readdir(joinpath(dir, "textos"))))
    cache = S.VectorCache(cache_dir; write=true)
    n = 0
    try
        for f in files
            v = joinpath(dir, "vectores", replace(f, ".jsonl" => ".f16"))
            isfile(v) || error("$f has no vectors yet ($v)")
            ts = collect(lines(joinpath(dir, "textos", f)))
            M = reshape(reinterpret(Float16, Mmap.mmap(v)), DIM, :)
            size(M, 2) == length(ts) || error("$f: $(length(ts)) texts and $(size(M, 2)) vectors")
            batch = Pair{String,Vector{Float32}}[]
            for (j, t) in enumerate(ts)
                bytes2hex(sha1(t["texto"])) == t["sha"] || error("$f, line $j: the SHA-1 of its text is not $(t["sha"])")
                x = Vector{Float32}(view(M, :, j))
                any(!iszero, x) || error("$f, line $j: a null vector")
                push!(batch, t["sha"] => x)
            end
            Base.put!(cache, MODEL, batch)
            n += length(batch)
        end
    finally
        close(cache)
    end
    done = joinpath(store_dir, "pending-" * Dates.format(now(), "yyyymmdd-HHMM"))
    mv(dir, done)
    say("$(n) vectors of $(length(files)) files into the cache; the pending files moved to $(done)")
end

function export_new(data_dir, index_dir, store_dir, cache_dir)
    t0 = time()
    units, records = new_documents(data_dir, index_dir, joinpath(store_dir, "corpus"))
    dense = D.dense_dir(index_dir)
    metas = D._metadisciplines(dense)
    of = JSON.parsefile(joinpath(ROOT, "metadisciplines", "oficial.json"))
    order = String.(of["orden_centros"]); margin = Float32(of["margen"])
    C = reshape(reinterpret(Float32, read(joinpath(ROOT, "metadisciplines", "centros.f32"))), DIM, length(order)) |> Matrix
    foreach(normalize!, eachcol(C))
    out_dir = joinpath(store_dir, "update")      # not input/, which is the whole export's (a build from scratch reads it)
    mkpath(out_dir)
    cache = S.VectorCache(cache_dir)
    st = Dict{String,Int}()
    count!(k, n=1) = (st[k] = get(st, k, 0) + n)
    assigned = String[]
    try
        open(joinpath(out_dir, "$COLLECTION.jsonl.tmp"), "w") do io
            for key in sort!(collect(keys(units)))
                us, ordinal = Dict{String,Any}[], Dict{String,Int}()
                for (sec, text) in units[key]
                    v = get(cache, MODEL, bytes2hex(sha1(text)), nothing)
                    v === nothing && error("$key: the cache has no vector for its unit $sec (store/update.sh encode first)")
                    if sec == "ficha" && !haskey(metas, key)
                        s = C' * normalize(Vector{Float32}(v))
                        i = sortperm(s; rev=true)
                        ms = [order[i[1]]]
                        s[i[2]] >= s[i[1]] - margin && push!(ms, order[i[2]])
                        metas[key] = ms
                        push!(assigned, JSON.json(Dict("documento" => key, "metadisciplinas" => ms, "similitud" => round(s[i[1]]; digits=3))))
                    end
                    push!(us, Dict{String,Any}("name" => unit_name!(ordinal, sec), "text" => text))
                    count!("units"); count!("units_$sec")
                end
                JSON.json(io, input_document(key, records[key], metas, us)); println(io)
                count!("documents")
            end
        end
    finally
        close(cache)
    end
    # the assignment of the new documents, appended (build.jl files puts the whole file in the corpus)
    f = joinpath(dense, "metadisciplinas_documentos.jsonl")
    cp(f, f * ".tmp"; force=true)
    open(io -> foreach(l -> println(io, l), assigned), f * ".tmp", "a")
    mv(f * ".tmp", f; force=true)
    mv(joinpath(out_dir, "$COLLECTION.jsonl.tmp"), joinpath(out_dir, "$COLLECTION.jsonl"); force=true)
    res = merge(Dict{String,Any}(st), Dict{String,Any}("new_only" => true, "metadisciplines_assigned" => length(assigned),
                                                       "seconds" => round(time() - t0; digits=1), "model" => MODEL))
    open(io -> JSON.json(io, res; pretty=true), joinpath(out_dir, "$COLLECTION.json"), "w")
    say(COLLECTION, ": ", JSON.json(res))
end

function main()
    args = copy(ARGS)
    opt(name, default) = (i = findfirst(==(name), args); i === nothing ? default : (v = args[i+1]; deleteat!(args, i:i+1); v))
    data_dir = opt("--data", ReposMx.Config.DEFAULT_DATA_DIR)
    index_dir = opt("--index", ReposMx.Config.DEFAULT_INDEX_DIR)
    cache_dir = opt("--cache", nothing)
    store_dir = opt("--store", joinpath(dirname(abspath(index_dir)), "store"))
    (length(args) == 1 && cache_dir !== nothing) ||
        error("usage: store/update.jl pending|cache|export --cache DIR [--data DIR] [--index DIR] [--store DIR]")
    cmd = only(args)
    cmd == "pending" ? pending(data_dir, index_dir, store_dir, cache_dir) :
    cmd == "cache" ? to_cache(store_dir, cache_dir) :
    cmd == "export" ? export_new(data_dir, index_dir, store_dir, cache_dir) :
    error("unknown command $cmd: pending, cache or export")
end

main()
