# Restricted semantic foundation (candidate extension to I6)

This is the first independently reviewable slice of the December 3–5
semantic correspondence proposal. Four default Lean proof libraries add
bidirectional simulation, invariant transfer, infinite behaviors and
weak fairness; the chat Returns theorem concerns a reviewed typed
transcription. It is not a theorem about the parser, full TLA+ or Quint,
or deployed runtime refinement. The Quint label is projected explicitly.
The chat fairness action counts only state-changing RefreshWith steps.
The permanent waiting stutter and healthy stutter are separate controls.

All existing I6 links, registry classifications, Quint/TLC model checks,
runtime replay and mutation jobs remain unchanged. The new proof libraries
are subject to the existing default-target fresh kernel replay and
all-declaration axiom audit. Source pins are review inputs, not a
verified translation or a substitute for the source-bound CI receipts.

Run the additional Python controls:

    python3 -I formal/link/semantic/check_pins.py
    python3 -I formal/link/semantic/check_pins.py --self-test
    python3 -I formal/link/semantic/controls.py

The independent Python comparison was executed locally before opening
the PR; it compares transcriptions, not a Lean kernel or official source
frontend. Kernel success must be established by hosted CI at the exact
PR head. The additive exact-source TLA+ follow-on is described in
[TLA-CERTIFICATE.md](TLA-CERTIFICATE.md). It binds the restricted source
parser and typed denotation without replacing the original check layers.
No I7/I8 promotion, runtime authority change or production deployment
is claimed by either slice.

The next Quint increment checks source selection, carrier, module-instance
and obligation boundaries; see [QUINT-BOUNDARY.md](QUINT-BOUNDARY.md).
The action-body correspondence remains a reviewed transcription.

The action-body follow-on is documented in [QUINT-BODIES.md](QUINT-BODIES.md).
Its separate checked extraction receipt binds all eleven state assignments,
the three helpers, initialization and six actions to the exact restricted
source, with integer-counter closure and labelled bidirectional
correspondence. The earlier boundary-only receipt retains its narrower scope.
