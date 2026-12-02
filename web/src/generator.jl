# The generator: a model reads the first fragments of the search and writes the answer with citations, streamed.
# It is the one of AmbientalWeb (~/Projects/Legistlan/RAG-Medio-Ambiente/system/web/src/generator.jl) with other
# instructions and another way of giving the fragments; the reasons for each detail are there (the mark of the
# follow-up questions, the fragments between `<fragmento id="N">` marks, the continuous numbering in the
# conversation, the question before and after the fragments). It talks to an OpenAI-compatible API
# (`/chat/completions`), the Qwen one of the environmental RAG (user's decision, 2026-11-26), or to Ollama.
# The instructions are in ui/<lang>/prompts/ (byte-exact): answer_system, answer_fragment, answer_user,
# suggestions_request and probe_generator.
#
# The answer is running text: it is shown, not parsed nor taken as data. The sources with their link are the
# reference. The model reads parts of the full text of our copy, which the page does not show: it is asked to
# summarize in its own words and not to copy passages.

struct GeneratorError <: Exception
    msg::String
    status::Int                    # the HTTP one if the API answered with an error; 0 if not
end
GeneratorError(msg) = GeneratorError(msg, 0)
Base.showerror(io::IO, e::GeneratorError) = print(io, t("core.generator.error_prefix"), e.msg)
struct GeneratorBusy <: Exception end          # there are already too many answers queued
struct ClientGone <: Exception end             # whoever asked for the answer closed the connection

struct Answer
    text::String
    read::Int                      # how many fragments the model read (the first ones of the list)
    cited::Vector{String}          # the fragment numbers cited in the text; informative
    ms::Dict{String,Float64}       # wait (turn), read (the prompt), write
    tokens::Dict{String,Int}       # prompt, completion, cached (those of the prompt the service took from its cache)
    cached::Bool
    suggestions::Vector{String}    # questions the model proposed to continue; there may be none
end
Answer(text, read, cited, ms, tokens, cached) = Answer(text, read, cited, ms, tokens, cached, String[])

struct Generator
    api::Symbol                    # :ollama or :openai
    url::String                    # Ollama: http://127.0.0.1:11434; OpenAI: the base, which usually ends in /v1
    model::String                  # as that API calls it
    name::String                   # as it is called on the page
    key::String                    # of the API; "" if it asks for none
    extra::Dict{String,Any}        # :openai: extra fields for the request body, specific to each service
    fragments::Int                 # how many the model reads
    max_chars::Int                 # of each fragment
    max_tokens::Int                # of the answer
    num_ctx::Int                   # Ollama only: the context asked for
    concurrent::Int                # simultaneous answers (1 with Ollama on CPU: the model takes all the cores)
    busy::Threads.Atomic{Int}      # writing
    queue::Threads.Atomic{Int}     # writing or waiting
    max_queue::Int
    max_silence::Float64           # seconds without the API sending anything before taking it as down
    cache::Dict{String,Answer}     # key -> finished answer
    lock::ReentrantLock
    max_cache::Int
    suggestions::Int               # how many follow-up questions are asked for after each answer; 0 = none
end

function Generator(url, model; api::Symbol=:ollama, name=model, key="", extra=Dict{String,Any}(), fragments=6, max_chars=1800, max_tokens=500,
                   num_ctx=8192, concurrent=1, max_queue=8, max_silence=300, max_cache=1000, suggestions=3)
    api in (:ollama, :openai) || throw(ArgumentError("api must be :ollama or :openai"))
    Generator(api, String(rstrip(url, '/')), model, name, key, Dict{String,Any}(extra), fragments, max_chars, max_tokens, num_ctx, concurrent,
              Threads.Atomic{Int}(0), Threads.Atomic{Int}(0), max_queue, max_silence, Dict{String,Answer}(), ReentrantLock(), max_cache,
              max(0, suggestions))
end

"The model runs on this machine (Ollama) and not on an outside service."
is_local(g::Generator) = g.api === :ollama

const RETRY_WAITS = (3, 8, 15)       # seconds to wait before each retry when the API is saturated

# A place to write, without waiting: `true` if it took it.
function take_slot!(g::Generator)
    while true
        n = g.busy[]
        n >= g.concurrent && return false
        Threads.atomic_cas!(g.busy, n, n + 1) == n && return true
    end
end
release_slot!(g::Generator) = (Threads.atomic_sub!(g.busy, 1); nothing)

"The same question, at the same point of the same conversation and with the same fragments, gets the same answer: this is the memory's key."
cache_key(g::Generator, query::AbstractString, read, base::Int, history) = bytes2hex(sha1(join(
    [g.model, string(g.max_chars), string(g.max_tokens), string(base), (q * "\x01" * a for (q, a) in history)...,
     String(query), (r.doc_id for r in read)...], "\0")))

# ---------------------------------------------------------------------------------------------------------
# Follow-up questions (as in AmbientalWeb): in the same answer, the model puts a mark when it finishes answering and
# below it some questions that can be asked next. They have to come from what the fragments say clearly, so that
# asking them has something to answer from, and be understood alone, because each question is searched separately.
# What goes from the mark on is not part of the answer: it is not sent to the visitor as text nor does it accompany
# the following questions; the questions are taken from there (`suggestions_from`), and the page offers them as
# buttons.
const SUGGESTIONS_MARK = "<preguntas>"
const SUGGESTIONS_MARK_RE = r"<preguntas\b[^>\n]*>?"i
const MAX_SUGGESTION = 200         # characters of a proposed question

ask_suggestions(n::Int) = fill_template(prompt("suggestions_request"), (mark=SUGGESTIONS_MARK, n=n))

"What the model wrote, split at the mark: (the answer, what follows the mark). With no mark everything is the answer."
function split_suggestions(text::AbstractString)
    m = match(SUGGESTIONS_MARK_RE, text)
    m === nothing ? (String(strip(text)), "") : (String(strip(text[1:prevind(text, m.offset)])), String(text[m.offset+ncodeunits(m.match):end]))
end

"""
    suggestions_from(tail, already, count) -> Vector{String}

The questions found in what the model wrote after the mark, read loosely (agreement 14: its output may come out of
format): each line that ends in a question mark, without marks, bullet, number nor citations. Those that repeat one
of `already` (the questions asked in the conversation) or each other do not enter. If there is none the list comes
out empty and nothing is proposed: nothing depends on the model obeying.
"""
function suggestions_from(tail::AbstractString, already, count::Int)
    same(x) = lowercase(strip(replace(x, r"[^\p{L}\p{N}]+" => " ")))
    seen = Set(same(x) for x in already)
    qs = String[]
    for l in split(tail, '\n')
        length(qs) >= count && break
        q = replace(l, r"</?[a-zA-Z][^>\n]*>" => "", r"\[[^\[\]]{1,60}\]" => "")       # marks and citations [7]
        q = replace(strip(q), r"^(?:[-*•–—]+|\d{1,2}\s*[.):-])\s*" => "")              # bullet or number
        q = strip(q, ['"', '«', '»', '“', '”', '*', '_', ' '])
        i = findfirst('¿', q)
        i === nothing || (q = q[i:end])                                               # «Pregunta 1: ¿...?»
        q = String(strip(replace(replace(q, r"\s+" => " "), r" ([?,;:.])" => s"\1")))      # without the gap a citation left before the sign
        (endswith(q, "?") && 15 <= length(q) <= MAX_SUGGESTION) || continue
        same(q) in seen && continue
        push!(seen, same(q))
        push!(qs, q)
    end
    qs
end

# The stream toward the visitor: it passes the text of the answer and stops at the mark. A chunk may bring the mark
# split, so the tail that can still be its beginning is held back (and the spaces that precede it).
mutable struct Cut
    held::String
    cut::Bool
end
Cut() = Cut("", false)

function pass_through!(c::Cut, chunk::AbstractString, on_chunk)
    c.cut && return nothing
    t = c.held * chunk
    m = match(SUGGESTIONS_MARK_RE, t)
    if m !== nothing && (endswith(m.match, ">") || m.offset + ncodeunits(m.match) <= ncodeunits(t))      # the whole mark
        c.cut, c.held = true, ""
        before = rstrip(t[1:prevind(t, m.offset)])
        isempty(before) || on_chunk(String(before))
        return nothing
    end
    tail = match(r"\s*(?:<[a-zA-Z]{0,9})?$", t)                        # spaces and, maybe, the beginning of the mark
    from = tail.offset
    i = findnext('<', t, from)
    i === nothing || startswith(SUGGESTIONS_MARK, lowercase(t[i:end])) || (from = ncodeunits(t) + 1)      # that "<" is not the mark
    c.held = String(t[from:end])
    from > 1 && on_chunk(String(t[1:prevind(t, from)]))
    nothing
end

function answer_messages(g::Generator, query::AbstractString, read_frags; base::Int=0, history=(), suggest::Bool=false)
    frag = join((fill_template(prompt("answer_fragment"), (id=base + n, title=r.title, citation=r.citation,
                                                          section=section_name(r.section), text=first(r.text, g.max_chars)))
                 for (n, r) in enumerate(read_frags)), "\n\n")
    ids = join((string(base + n) for n in eachindex(read_frags)), ", ")
    msgs = [Dict("role" => "system", "content" => prompt("answer_system"))]
    for (q, a) in history
        push!(msgs, Dict("role" => "user", "content" => q), Dict("role" => "assistant", "content" => a))
    end
    # The question goes before and after the fragments. With the question only at the end, in a conversation the
    # model came to answer the previous question with the fragments of the current one (PROCESO.md, 2026-11-25).
    push!(msgs, Dict("role" => "user", "content" =>
        fill_template(prompt("answer_user"), (query=query, fragments=frag, ids=ids)) *
        (suggest && g.suggestions > 0 ? ask_suggestions(g.suggestions) : "")))
end

"The fragment numbers cited in the text, between brackets, that can exist: from 1 to `upto`."
function cited_ids(text::AbstractString, upto::Int)
    cs = String[]
    for m in eachmatch(r"\[([^\[\]]{1,60})\]", text), d in eachmatch(r"(?<![\d.])\d{1,3}(?![\d.])", m.captures[1])
        1 <= parse(Int, d.match) <= upto && push!(cs, String(d.match))
    end
    unique!(cs)
end

# What changes from one API to the other: where it is asked and with what, and how each line of the stream is read.
function chat_request(g::Generator, msgs, max_tokens::Int)
    if g.api === :ollama
        (g.url * "/api/chat", ["Content-Type" => "application/json"],
         Dict("model" => g.model, "stream" => true, "messages" => msgs,
              "options" => Dict("temperature" => 0, "num_ctx" => g.num_ctx, "num_predict" => max_tokens)))
    else
        headers = ["Content-Type" => "application/json", "Accept" => "text/event-stream"]
        isempty(g.key) || push!(headers, "Authorization" => "Bearer " * g.key)
        body = Dict{String,Any}("model" => g.model, "stream" => true, "messages" => msgs, "temperature" => 0, "max_tokens" => max_tokens,
                                "stream_options" => Dict("include_usage" => true))       # asks for the token counts at the end of the stream
        (g.url * "/chat/completions", headers, merge!(body, g.extra))
    end
end

error_message(e) = e isa AbstractDict ? string(get(e, "message", e)) : string(e)

# One line of the stream: returns the chunk of text it brings ("" if none) and notes in `usage` the counts and the end.
function stream_line!(g::Generator, l::AbstractString, usage::Dict{String,Float64})
    if g.api === :ollama                                    # one JSON per line
        isempty(l) && return ""
        ev = JSON.parse(l)
        haskey(ev, "error") && throw(GeneratorError(error_message(ev["error"])))
        if get(ev, "done", false) === true
            usage["done"] = 1
            usage["prompt"], usage["completion"] = get(ev, "prompt_eval_count", 0), get(ev, "eval_count", 0)
            usage["read"], usage["write"] = get(ev, "prompt_eval_duration", 0) / 1e6, get(ev, "eval_duration", 0) / 1e6
        end
        m = get(ev, "message", nothing)
        d = m === nothing ? nothing : get(m, "content", nothing)
        return d isa AbstractString ? String(d) : ""
    end
    startswith(l, "data:") || return ""                    # "data: {...}" events; the rest are comments or empty lines
    data = strip(l[6:end])
    data == "[DONE]" && (usage["done"] = 1; return "")
    ev = JSON.parse(data)
    haskey(ev, "error") && throw(GeneratorError(error_message(ev["error"])))
    u = get(ev, "usage", nothing)
    if u isa AbstractDict
        usage["prompt"], usage["completion"] = something(get(u, "prompt_tokens", 0), 0), something(get(u, "completion_tokens", 0), 0)
        det = get(u, "prompt_tokens_details", nothing)          # how many prompt tokens came from the service's cache
        det isa AbstractDict && (usage["cached"] = something(get(det, "cached_tokens", 0), 0))
    end
    cs = get(ev, "choices", nothing)
    (cs isa AbstractVector && !isempty(cs)) || return ""
    get(cs[1], "finish_reason", nothing) === nothing || (usage["done"] = 1)
    delta = get(cs[1], "delta", nothing)
    d = delta === nothing ? nothing : get(delta, "content", nothing)      # the reasoning, if the model sends it apart, is not used
    d isa AbstractString ? String(d) : ""
end

# Asks for the chat as a stream. A task reads the lines and passes the chunks of text through a channel; a clock puts
# heartbeats in the same channel so that the consumer can notice that its client left even if the model does not write
# yet (reading the prompt takes time), and that the API stopped answering. If the consumer fails, the reading is
# interrupted: when the connection closes the service stops generating (checked with Ollama on 2026-11-24).
# Returns the text and the counts: tokens (prompt, completion) and milliseconds (read, write).
function chat(g::Generator, msgs, on_chunk, heartbeat; max_tokens::Int=g.max_tokens)
    url, headers, body = chat_request(g, msgs, max_tokens)
    body = JSON.json(body)
    who = is_local(g) ? "Ollama" : t("core.generator.api_name")
    channel = Channel{Any}(256)
    usage = Dict{String,Float64}()                         # written by the reader; read when it already closed the channel
    reader = Threads.@spawn begin
        try
            HTTP.open("POST", url, headers; retry=false, connect_timeout=15, status_exception=false) do io
                write(io, body)
                r = HTTP.startread(io)
                if r.status != 200
                    msg = String(read(io))
                    try
                        msg = error_message(get(JSON.parse(msg), "error", msg))
                    catch
                    end
                    throw(GeneratorError(t("core.generator.status"; who=who, status=r.status, body=first(msg, 300)), r.status))
                end
                while !eof(io)
                    d = stream_line!(g, readline(io), usage)
                    isempty(d) || put!(channel, d)
                end
            end
        catch e
            if !(e isa InterruptException)
                err = e isa GeneratorError ? e : GeneratorError(t("core.generator.unreachable"; who=who, url=g.url, type=typeof(e)))
                try
                    put!(channel, err)
                catch
                end
            end
        finally
            close(channel)
        end
    end
    clock = Timer(2; interval=2) do _
        try
            put!(channel, :heartbeat)
        catch
        end
    end
    text = IOBuffer()
    t0 = time()
    first_at, last_at = 0.0, t0
    try
        for ev in channel
            if ev === :heartbeat
                time() - last_at > g.max_silence && throw(GeneratorError(t("core.generator.silent"; who=who, secs=round(Int, g.max_silence))))
                heartbeat()
            elseif ev isa Exception
                throw(ev)
            else
                last_at = time()
                first_at == 0 && (first_at = last_at)
                print(text, ev)
                on_chunk(ev)
            end
        end
    catch
        close(channel)                                 # if it is between two chunks, the reader leaves by itself when writing
        if timedwait(() -> istaskdone(reader), 0.5) !== :ok
            try
                schedule(reader, InterruptException(); error=true)      # it is waiting for the service: it is interrupted
            catch
            end
        end
        rethrow()
    finally
        close(clock)
    end
    get(usage, "done", 0) == 1 || throw(GeneratorError(t("core.generator.cut"; who=who)))
    # Ollama says how long it took to read and to write; for the others it is measured from here (up to the first chunk and after)
    first_at == 0 && (first_at = time())
    haskey(usage, "read") || (usage["read"] = 1000 * (first_at - t0); usage["write"] = 1000 * (time() - first_at))
    String(take!(text)), usage
end

"""
    write_answer(g, query, results; base, history, suggest, on_chunk, on_state) -> Answer

Writes the answer with the first `g.fragments` of `results`. In a conversation, `base` is how many fragments were
shown in the previous questions (those of this one are numbered from `base + 1`) and `history` the previous questions
with their answer (`[(question, answer), ...]`). With `suggest` follow-up questions are also asked for
(`suggestions` of the `Answer`; see `suggestions_from`). If the API answers that it is saturated (429 or 503) it waits
and asks again, up to three times, warning with `on_state(:saturated, attempt)`. `on_chunk(piece)` receives the text
as it comes out; `on_state(:waiting, others)` is called every second while it waits for its turn,
`on_state(:reading, 0)` when it starts and `on_state(:heartbeat, 0)` every two seconds meanwhile. If one of those
functions throws an exception (the client left), the turn is released and the generation is cancelled. Throws
`GeneratorBusy` if the queue is full and `GeneratorError` if the API fails.
"""
function write_answer(g::Generator, query::AbstractString, results::Vector{Result};
                      base::Int=0, history=Tuple{String,String}[], suggest::Bool=true, on_chunk=_ -> nothing, on_state=(_, _) -> nothing)
    read_frags = first(results, g.fragments)
    suggest = suggest && g.suggestions > 0
    ck = cache_key(g, query, read_frags, base, history) * (suggest ? "+p" : "")       # with questions the prompt is another
    from_cache() = lock(g.lock) do
        x = get(g.cache, ck, nothing)
        x === nothing ? nothing : Answer(x.text, x.read, x.cited, x.ms, x.tokens, true, suggest ? x.suggestions : String[])
    end
    r = from_cache()
    r !== nothing && (on_chunk(r.text); return r)
    if Threads.atomic_add!(g.queue, 1) >= g.max_queue
        Threads.atomic_sub!(g.queue, 1)
        throw(GeneratorBusy())
    end
    t0 = time()
    try
        while !take_slot!(g)
            on_state(:waiting, g.queue[] - 1)
            sleep(1)
        end
        try
            r = from_cache()                           # another identical request wrote it meanwhile
            r !== nothing && (on_chunk(r.text); return r)
            wait_ms = 1000 * (time() - t0)
            on_state(:reading, 0)
            msgs = answer_messages(g, query, read_frags; base, history, suggest)
            text, usage = "", Dict{String,Float64}()
            cut = Cut()
            for attempt in 0:length(RETRY_WAITS)
                try
                    text, usage = chat(g, msgs, x -> pass_through!(cut, x, on_chunk), () -> on_state(:heartbeat, 0);
                                       max_tokens=g.max_tokens + (suggest ? 60 * g.suggestions + 40 : 0))
                    break
                catch e
                    (e isa GeneratorError && e.status in (429, 503) && attempt < length(RETRY_WAITS)) || rethrow()
                    until = time() + RETRY_WAITS[attempt+1]         # saturated: it has not written anything yet, it can be asked again
                    while time() < until
                        on_state(:saturated, attempt + 1)
                        sleep(1)
                    end
                    on_state(:reading, 0)
                end
            end
            # what was held back that in the end was not the mark is also answer (without the trailing spaces)
            cut.cut || isempty(strip(cut.held)) || on_chunk(String(rstrip(cut.held)))
            text, tail = split_suggestions(text)
            suggestions = suggest ? suggestions_from(tail, [String(query); String[q for (q, _) in history]], g.suggestions) : String[]
            r = Answer(text, length(read_frags), cited_ids(text, base + length(read_frags)),
                       Dict("wait" => wait_ms, "read" => usage["read"], "write" => usage["write"]),
                       Dict("prompt" => round(Int, get(usage, "prompt", 0)), "completion" => round(Int, get(usage, "completion", 0)),
                            "cached" => round(Int, get(usage, "cached", 0))), false, suggestions)
            lock(g.lock) do
                length(g.cache) >= g.max_cache && empty!(g.cache)
                g.cache[ck] = r
            end
            return r
        finally
            release_slot!(g)
        end
    finally
        Threads.atomic_sub!(g.queue, 1)
    end
end

"A minimal generation: it fails here if the API does not answer, does not accept the key or does not have the model (with Ollama, it also loads it)."
function probe_generator(g::Generator)
    text, _ = chat(g, [Dict("role" => "user", "content" => prompt("probe_generator"))], _ -> nothing, () -> nothing; max_tokens=8)
    text
end
