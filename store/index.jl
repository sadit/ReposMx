# ReposMx's four text indices (docs_content, docs_refs, authors_name, authors_profile) and its RocksDB, built again
# with the engine 0.4 (phase E of the common corpus store; the user, 2026-12-12: the search by words, the authors and
# the cited works stay ReposMx's, outside RAGWebApps.Store). An item keeps keywords instead of `meta`
# (`Indexing.doc_keywords`), and a document's metadata is the corpus's.
#
# It writes beside what the service reads, never over it: <store>/index (the four projects, the profile and the
# consolidated authors) and <store>/rocksdb. The consolidated author profiles are copied from the index in service
# (<index>/authors_consolidated) and reused, so that the authors are the same and nothing is grouped again
# (author_overrides.toml is not read for grouping).
#
# Use: julia +1.13.3 --project=<env with ReposMx and the engine 0.4> -t 16 store/index.jl [--data DIR] [--index DIR]
#        [--store DIR]

using ReposMx

function main()
    args = copy(ARGS)
    opt(name, default) = (i = findfirst(==(name), args); i === nothing ? default : (v = args[i+1]; deleteat!(args, i:i+1); v))
    data_dir = opt("--data", ReposMx.Config.DEFAULT_DATA_DIR)
    index_dir = opt("--index", ReposMx.Config.DEFAULT_INDEX_DIR)
    store_dir = opt("--store", joinpath(dirname(abspath(index_dir)), "store"))
    isempty(args) || error("usage: store/index.jl [--data DIR] [--index DIR] [--store DIR]")
    new_index = joinpath(store_dir, "index")
    mkpath(new_index)
    authors = joinpath(new_index, "authors_consolidated")
    isdir(authors) || cp(joinpath(index_dir, "authors_consolidated"), authors)
    t = @elapsed ReposMx.Indexing.build_search_index(; data_dir, index_dir=new_index, db_dir=joinpath(store_dir, "rocksdb"),
                                                     reuse_authors=true)
    println("built in ", round(t; digits=1), " s: ", new_index, " and ", joinpath(store_dir, "rocksdb"))
end

main()
