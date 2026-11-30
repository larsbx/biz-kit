# Conformance vectors (`biz-kit.vectors.v2`)

A vector file records histories of an obligation's executable Lean model: the
events, the verdict and state change after each, and the final state. Three
checkers read the same bytes: the Lean kernel (the vectors are what the model
computes), Quint (along the model edges) and ExUnit (the real code agrees).
This directory holds the format, its self-test and, later, the shared Elixir
reader.

## Text

UTF-8, one record per line, tokens separated by single spaces, every line ended
by a newline. A line starting with `#` is a comment. Any other text (an empty
line or token, a tab, a carriage return) is an error: `BizKitVectors.tokenize`
rejects it, so no reader can see different tokens. Tokens are whole literals.

## Records

```
alpha <instance> <event tokens>         probe alphabet of each instance, in canonical order
code <c> <verdict tokens>               one per verdict class; <c> is one token, distinct per class
vector <id> <guarded|control> <init> <instance>
pre <event tokens> => <verdict tokens>  unfenced: an appender without the fence
step <event tokens> => <verdict tokens> judged in the vector's mode
+ <line>                                a line the step added to the rendered state
- <line>                                a line the step removed
probe <c> <c> …                         the fenced verdict of every alphabet event here
inv <true|false> …                      the spec's propositions at the final state
<line>                                  the final state, one line each, in any order
end
```

The file starts with exactly the spec's header: its `alpha` lines, then its
`code` lines. Then come one or more `vector … end` blocks. A `pre` or `step`
line owns the `+`, `-` and `probe` lines after it, which describe the state
after the step; `probe` lists one code per `alpha` line of the vector's
instance, in order, and the header's `code` lines read it back to verdict
tokens. A guarded vector judges `step` lines with the fence and `pre` lines
without it; a control vector judges both without it. Probes always use the
fence, as the code's judge does.

## What the kernel checks

`BizKitVectors.checkAll spec lines` is proved `by decide +kernel`, where
`lines` is `vector_lines% "<file>"` (`formal/lean/BizKitVectorFile.lean`).
`checkAll_sound` states what that establishes: the file is `spec.header` and
then at least one vector; the header's codes are distinct; and in each vector
every verdict, each step's set of `+` and `-` lines, every probe, the `inv`
line and the final state are what `spec` computes from the vector's initial
state. The vector id is not checked.

The kernel compares string literals cheaply and builds strings slowly, so a
spec returns literal tokens, and the format never needs a token to be split or
joined. That is why a probe is one token per event, and why alphabet lines carry
no index, unlike the draft format of the design.

## Self-test

```sh
export PATH=/opt/bizkit-lean/bin:$PATH   # the pinned Lean
bash formal/vectors/check.sh --self-test
```

`toy.vec` holds four hand-written vectors of `BizKitVectorsSelfTest.toySpec`, a
one-holder-per-key fence over two instances. The self-test requires the
unchanged toy, and its vectors repeated over three `vector_lines%` chunks, to
pass. It requires the kernel to refute each copy that corrupts one kind of
record: a `step`, `pre` or control-mode verdict, a fenced flag, an event that
does not decode, an unknown mode, an annotation before the first step, an added
or removed line, a probe (also a second one on a step, and one in the third
chunk of the repeated copy), either `inv` token, the final state, the header,
the instance, a stray or truncated record, a record kind other than `step` and
`pre`, an `end` or `vector` line with an extra token, an empty body. The kernel
must refute a spec whose classes share a code, and the tokenizer must reject a
double space, a tab, an empty line, carriage returns and a missing final
newline. `BizKitVectorsSelfTest.flatten_chunks` proves that the chunks flatten
back to the file's lines.
