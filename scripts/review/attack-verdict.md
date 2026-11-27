# Attack verdict: the closing message

Your closing message is the review of this change. The receipt tool takes it from your transcript, so write the
verdict in the closing message itself, not only in a file. This prompt is all you get: nobody messages you while you
work, and a message that reaches you makes the review void.

End the closing message with these six lines, in this order, with nothing after the last one:

    Attacked head: the 40-character head sha above
    Tried: the probes you ran, so that a reader can run them again
    Proved: each defect you proved, or none
    Unproven: each doubt you could not prove or rule out, or none
    Out of scope: each item with its reason on the same line, or none
    Attack-Verdict: APPROVE or REQUEST_CHANGES, then head= and the head sha, as in "Attack-Verdict: APPROVE head=0123..."

Write the lines at the start of the line, without the indent shown here. Write APPROVE only when Proved is none and
Unproven is none. In every other case write REQUEST_CHANGES.
