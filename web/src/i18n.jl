# Everything the visitor reads, and every instruction sent to the model, lives outside the code, per language
# (PLAN.md 2.39): `system/web/ui/<lang>/`. The structure of the pages stays in the code; each phrase is looked up by
# key. Another language is a copy of `ui/es/` translated, with no code changes.
#
#   ui/<lang>/strings/<ns>.toml   phrases; `t("<ns>.<key>")`, nested tables join with dots (`pages.answer.waiting`)
#   ui/<lang>/prompts/<name>.txt  model instructions; `prompt("<name>")`, byte-exact (without the final newline)
#   ui/<lang>/collections.toml    display names of collections, families and modes
#   ui/<lang>/profiles.json       the factory profiles of whoever asks
#   ui/common/                    what does not depend on the language (CSS, JS, vendor libraries), served at /static
#
# The language is chosen by the deployment (`REPOSMX_LANG`, default "es"), not by the visitor, for now.
# `check_strings` runs at startup: it fails if the code uses a key the language does not have.

import TOML

const UI_ROOT = Ref{String}(joinpath(dirname(@__DIR__), "ui"))
const LANG = Ref{String}("es")
const STRINGS = Dict{String,String}()
const PROMPTS = Dict{String,String}()

ui_dir(parts...) = joinpath(UI_ROOT[], LANG[], parts...)
common_dir(parts...) = joinpath(UI_ROOT[], "common", parts...)

function flatten!(out::Dict{String,String}, prefix::AbstractString, d::AbstractDict)
    for (k, v) in d
        key = isempty(prefix) ? String(k) : string(prefix, ".", k)
        if v isa AbstractDict
            flatten!(out, key, v)
        elseif v isa AbstractString
            out[key] = String(v)
        else
            error("ui strings: $key is not a string ($(typeof(v)))")
        end
    end
    out
end

"""
    load_ui!(lang; root)

Loads the strings and prompts of `lang` from `root` (`system/web/ui`). Fails if the language folder is missing.
"""
function load_ui!(lang::AbstractString=get(ENV, "REPOSMX_LANG", "es"); root::AbstractString=UI_ROOT[])
    UI_ROOT[] = String(root)
    LANG[] = String(lang)
    isdir(ui_dir()) || error("no UI for language \"$lang\" in $(UI_ROOT[])")
    empty!(STRINGS)
    empty!(PROMPTS)
    dir = ui_dir("strings")
    for f in sort(readdir(dir))
        endswith(f, ".toml") || continue
        flatten!(STRINGS, splitext(f)[1], TOML.parsefile(joinpath(dir, f)))
    end
    pdir = ui_dir("prompts")
    if isdir(pdir)
        for f in sort(readdir(pdir))
            endswith(f, ".txt") || continue
            s = read(joinpath(pdir, f), String)
            PROMPTS[splitext(f)[1]] = endswith(s, "\n") ? s[1:prevind(s, lastindex(s))] : s
        end
    end
    nothing
end

const PLACEHOLDER = r"\{\{|\}\}|\{([A-Za-z_][A-Za-z0-9_]*)\}"

function fill_template(template::AbstractString, args)
    replace(template, PLACEHOLDER => function (m)
        m == "{{" && return "{"
        m == "}}" && return "}"
        name = Symbol(m[2:end-1])
        haskey(args, name) || error("ui string is missing the value for {$name}: \"$(first(template, 80))\"")
        string(args[name])
    end)
end

"The phrase `key` of the current language, with `{name}` placeholders filled from the keyword arguments. Raw text: escape it for HTML where needed."
function t(key::AbstractString; kwargs...)
    s = get(STRINGS, key, nothing)
    s === nothing && error("missing ui string \"$key\" for language \"$(LANG[])\"")
    isempty(kwargs) ? s : fill_template(s, kwargs)
end

"Like `t`, for phrases that carry their own HTML markup (a link inside a sentence). The caller vouches for it; interpolated values are not escaped either."
t_html(key::AbstractString; kwargs...) = t(key; kwargs...)

"The model instruction `name` of the current language, byte-exact."
function prompt(name::AbstractString)
    s = get(PROMPTS, name, nothing)
    s === nothing && error("missing prompt \"$name\" for language \"$(LANG[])\"")
    s
end

"""
    check_strings(src_dir)

Every literal key used in the code (`t("…")`, `t_html("…")`, `prompt("…")`) must exist in the current language.
Keys built at run time cannot be checked here; keep them literal.
"""
function check_strings(src_dir::AbstractString)
    missing_keys = String[]
    for f in readdir(src_dir; join=true)
        (endswith(f, ".jl") && basename(f) != "i18n.jl") || continue      # this file only shows examples
        code = read(f, String)
        for m in eachmatch(r"\bt(?:_html)?\(\s*\"([^\"$]+)\"\s*[;),]", code)       # a literal key; one built at run time (`"ns." * k`) is not checked
            haskey(STRINGS, m.captures[1]) || push!(missing_keys, "$(basename(f)): $(m.captures[1])")
        end
        for m in eachmatch(r"\bprompt\(\s*\"([^\"$]+)\"\s*[;),]", code)
            haskey(PROMPTS, m.captures[1]) || push!(missing_keys, "$(basename(f)): prompt $(m.captures[1])")
        end
    end
    isempty(missing_keys) || error("the UI language \"$(LANG[])\" lacks $(length(missing_keys)) keys:\n  " * join(unique(missing_keys), "\n  "))
    nothing
end
