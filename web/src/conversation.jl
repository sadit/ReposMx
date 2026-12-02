# Conversations: a series of steps, each a question with its search and its written answer. The previous questions and
# answers accompany the current question when the model writes (generator.jl); each question is searched alone. There
# is a limit of steps per conversation. It is the part of AmbientalWeb without the saved sessions (phase 5 of
# docs/plan-rag-web.md): they live in the process memory and are lost on restart.

mutable struct Step
    query::String
    mode::Symbol
    repo::String
    cti::Union{Nothing,Pair{String,String}}
    meta::String
    author::Union{Nothing,Author}
    results::Vector{Result}
    ms::Dict{String,Float64}                   # of the search
    answer::Union{Nothing,Answer}              # `nothing`: not written (in progress, cancelled or without generator)
end
Step(r::SearchResponse) = Step(r.query, r.mode, r.repo, r.cti, r.meta, r.author, r.results, r.ms, nothing)

mutable struct Conversation
    id::String
    steps::Vector{Step}
    touched::Float64
end

struct StepLimit <: Exception
    max::Int
end
struct NoConversation <: Exception end         # that conversation is no longer in memory

struct Conversations
    live::Dict{String,Conversation}
    lock::ReentrantLock
    max_steps::Int
    max_live::Int
end
Conversations(; max_steps::Int=6, max_live::Int=500) = Conversations(Dict{String,Conversation}(), ReentrantLock(), max_steps, max_live)

# The identifier is all that is needed to read a conversation: 128 bits from the system.
new_id() = bytes2hex(open(io -> read(io, 16), "/dev/urandom"))

function new_conversation!(cs::Conversations)
    c = Conversation(new_id(), Step[], time())
    lock(cs.lock) do
        if length(cs.live) >= cs.max_live                   # those that have gone longest untouched go
            old = sort!(collect(values(cs.live)); by=x -> x.touched)
            for x in first(old, max(1, length(old) ÷ 4))
                delete!(cs.live, x.id)
            end
        end
        cs.live[c.id] = c
    end
    c
end

function live_conversation(cs::Conversations, id::AbstractString)
    occursin(r"^[0-9a-f]{32}$", id) || return nothing
    lock(cs.lock) do
        c = get(cs.live, id, nothing)
        c === nothing || (c.touched = time())
        c
    end
end

"Adds a step and returns its number; throws `StepLimit` if the conversation already reached the limit."
function add_step!(cs::Conversations, c::Conversation, p::Step)
    lock(cs.lock) do
        length(c.steps) >= cs.max_steps && throw(StepLimit(cs.max_steps))
        push!(c.steps, p)
        c.touched = time()
        length(c.steps)
    end
end

set_answer!(cs::Conversations, p::Step, r::Answer) = lock(() -> (p.answer = r; nothing), cs.lock)

"How many fragments were shown before step `n`: those of that step are numbered from the next one."
fragments_before(c::Conversation, n::Int) = sum(length(p.results) for p in first(c.steps, n - 1); init=0)

"The questions before step `n` that already have an answer, with it: what accompanies the current question."
history(cs::Conversations, c::Conversation, n::Int) = lock(cs.lock) do
    Tuple{String,String}[(p.query, p.answer.text) for p in first(c.steps, n - 1) if p.answer !== nothing]
end
