------------------------------ MODULE ShiftCore ------------------------------
\* The chain order and the chain scope that FuzzyDateScheduler and AnchorReplay
\* share (design-manchor-v2 section 3.5). Every operator takes its state as
\* arguments, so each model passes its own Todo table:
\*   st        [Todo -> record with window ([start, end]) and status]
\*   subs      [Todo -> Guide subscription]
\*   sortOrder [Todo -> sort_order]
\*   idRank    [Todo -> rank of the id in codepoint order]
\* The offset algebra stays in each model: FuzzyDateScheduler shifts by days,
\* AnchorReplay by <<months, days>>.
\*
\* Two independent formulas on purpose. The action side ranks the candidates
\* and slices (sortChainCandidates in functions/src/lifecycle-shift.js,
\* commitChainShift in functions/src/chain-shift.js). The invariant side is the
\* lexicographic KeyLess over <<start, sort_order, id>>. A model must not
\* define one through the other, or a wrong order would agree with itself.
EXTENDS Integers, FiniteSets

\* sortChainCandidates: (window_start, sort_order, id).
ChainSortsBefore(st, sortOrder, idRank, a, b) ==
    IF st[a].window.start # st[b].window.start
    THEN st[a].window.start < st[b].window.start
    ELSE IF sortOrder[a] # sortOrder[b]
    THEN sortOrder[a] < sortOrder[b]
    ELSE idRank[a] < idRank[b]

\* commitChainShift queries the target's subscription_id and keeps status "pending".
ChainCandidates(st, subs, t) == {c \in DOMAIN st : subs[c] = subs[t] /\ st[c].status = "pending"}

\* The scope is the slice of the sorted candidates from the target's index on.
ChainScopeOf(st, subs, sortOrder, idRank, t) ==
    LET cands == ChainCandidates(st, subs, t)
        Index(c) == Cardinality({d \in cands : ChainSortsBefore(st, sortOrder, idRank, d, c)})
    IN  {c \in cands : Index(c) >= Index(t)}

\* The contract's chain order, for invariants: a lexicographic comparison of keys.
ChainKey(st, sortOrder, idRank, c) == <<st[c].window.start, sortOrder[c], idRank[c]>>
KeyLess(a, b) == \E i \in 1..3 : a[i] < b[i] /\ \A j \in 1..(i - 1) : a[j] = b[j]

=============================================================================
