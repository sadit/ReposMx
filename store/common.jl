# What store/export.jl (the whole export) and store/update.jl (the weekly one) share: the shape of an input document.

lines(path) = (JSON.parse(l) for l in eachline(path))
nonempty(x) = x isa AbstractString && !isempty(strip(x)) ? String(strip(x)) : nothing
strs(x) = x isa AbstractVector ? String[String(strip(string(v))) for v in x if !isempty(strip(string(v)))] : String[]
function setif!(d, k, v)
    v === nothing && return d
    v isa AbstractVector && isempty(v) && return d
    d[k] = v
    d
end

"The year of a record: the first year 19xx or 20xx of its date (as Indexing.doc_meta reads it)."
year_of(r) = (m = match(r"\b(19\d\d|20\d\d)\b", string(something(get(r, "date", ""), ""))); m === nothing ? nothing : parse(Int, m.match))

"The fields of a document in Store: the record's that the demo reads, the CTI and the meta-disciplines."
function doc_fields(r, metas)
    f = Dict{String,Any}("repo" => String(r["repo"]))
    for k in ("type", "date", "language", "publisher", "subject", "description", "conclusions", "creator", "contributor")
        setif!(f, k, nonempty(get(r, k, nothing)))
    end
    for k in ("creators", "contributors", "keywords", "areas", "campos", "disciplinas")
        setif!(f, k, strs(get(r, k, nothing)))
    end
    setif!(f, "year", year_of(r))
    f["has_fulltext"] = get(r, "has_fulltext", false) === true
    rc = get(r, "reference_count", nothing)
    rc isa Integer && (f["reference_count"] = Int(rc))
    setif!(f, "metadisciplinas", get(metas, ReposMx.EngineIndex.doc_key_of(r["repo"], r["id"]), String[]))
    return f
end

"The name of a unit in its document by its section: `ficha`, then `inicio-1`… and `final-1`… in the order of the text."
unit_name!(ordinal::Dict{String,Int}, sec::AbstractString) =
    sec == "ficha" ? "ficha" : (ordinal[sec] = get(ordinal, sec, 0) + 1; "$sec-$(ordinal[sec])")

"An input document of the collection: the record's fields, title and link, and its units (`name`, `text`)."
function input_document(key::AbstractString, r, metas, units)
    d = Dict{String,Any}("collection" => COLLECTION, "id" => key, "fields" => doc_fields(r, metas), "units" => copy(units))
    setif!(d, "title", nonempty(get(r, "title", nothing)))
    setif!(d, "link", nonempty(get(r, "liga", nothing)))
    return d
end
