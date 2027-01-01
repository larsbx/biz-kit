# Dump each FILE's syntax tree as JSON for formal/mutants/derive.py, one line per file:
# {"file": FILE, "sha256": the file's digest, "modules": the modules it defines, "ast": TREE}.
# The tree is what Code.string_to_quoted/2 returns with columns, token metadata and every literal
# wrapped with its position (literal_encoder), encoded as:
#   a node {form, meta, args}  -> {"n": form, "m": meta, "a": [args] | null (a variable)}, where form is
#                                 an atom's name or a node (a remote or anonymous call's `.`);
#   an atom, binary, int, float -> {"atom": name}, {"bin": text}, {"int": n}, {"float": text};
#   a list, a 2-tuple          -> {"list": [...]}, {"pair": [a, b]};
#   meta                       -> an object; `parens` (one entry per pair of parentheses, outermost
#                                 first) is always a list. Any other term, or a meta key given twice,
#                                 stops the dump.
# Each node also carries what Elixir itself says of it, so derive.py keeps no list of its own:
#   "op": true   where the form is an atom and Macro.operator?(form, length(args)) holds (else absent);
#   "sf": true   where the form is an atom and Macro.special_form?(form, arity) holds, the arity being
#                the count of args, or 0 for a node without args (`__MODULE__`; a variable is none);
#   "to": [[module, name, arity], ...], "in": module
#                where the compiler resolved a call at the node's position with the node's name: the
#                files are compiled together (Kernel.ParallelCompiler, in memory) with a tracer, and each
#                local, imported or remote function or macro it reports at a line and column is the
#                target, with the pipe's left counted in the arity and aliases and imports resolved;
#                "in" is the module the call is in. A capture `&f/n` is reported at `f`.
#   "al": module where the node is an alias (`__aliases__`) and the compiler reported the module it names
#                there (alias_reference, with `alias ..., as:` resolved).
#   "top": [module, name, arity]
#                where a target in "to" is an operator, or the same function as one: the target itself
#                if Macro.operator?(name, arity) holds, else the operator of Elixir's own modules that
#                Elixir's inlining (:elixir_rewrite.inline/3) compiles to the function it compiles the
#                target to (:erlang."=<"/2 and Kernel.<=/2 are :erlang.=</2; Bitwise.band/2 and
#                Bitwise.&&&/2 are :erlang.band/2) (else absent), whether or not the node is written
#                as one (`n + 1`, `Kernel.+(n, 1)`, `&+/2`, `:erlang."=<"(n, 3)`).
# Each line also carries the sha256 of this helper's own text ("helper"), so derive.py refuses a dump that
# another version of it made.
# A file that does not compile stops the dump.
# usage: elixir derive_ast.exs FILE...
defmodule DeriveAst.Tracer do
  @table :derive_ast_calls
  @calls [:remote_function, :remote_macro, :imported_function, :imported_macro]

  def trace({kind, meta, module, name, arity}, env) when kind in @calls,
    do: record(meta, module, name, arity, env)

  def trace({kind, meta, name, arity}, env) when kind in [:local_function, :local_macro],
    do: record(meta, env.module, name, arity, env)

  def trace({:alias_reference, meta, module}, env), do: record(meta, module, :__aliases__, nil, env)

  def trace({:on_module, _, _}, env) do
    :ets.insert(@table, {{:module, env.file}, env.module})
    :ok
  end

  def trace(_, _), do: :ok

  defp record(meta, module, name, arity, env) do
    if is_integer(meta[:line]) and is_integer(meta[:column]) do
      :ets.insert(@table, {{env.file, meta[:line], meta[:column], name}, {module, name, arity}, env.module})
    end

    :ok
  end
end

defmodule DeriveAst do
  @table :derive_ast_calls
  @helper Base.encode16(:crypto.hash(:sha256, File.read!(__ENV__.file)), case: :lower)

  def main(files) do
    :ets.new(@table, [:bag, :public, :named_table])
    Code.put_compiler_option(:tracers, [DeriveAst.Tracer])
    Code.put_compiler_option(:parser_options, columns: true)
    Code.put_compiler_option(:ignore_module_conflict, true)
    Process.put(:derive_ast_ops, operators())

    case Kernel.ParallelCompiler.compile(files, return_diagnostics: true) do
      {:ok, _, _} -> :ok
      {:error, errors, _} -> raise ArgumentError, "derive_ast: the files do not compile: #{inspect(errors)}"
    end

    enc = fn lit, meta -> {:ok, {:__block__, meta, [lit]}} end

    for file <- files do
      opts = [columns: true, token_metadata: true, literal_encoder: enc, file: file]
      src = File.read!(file)
      {:ok, ast} = Code.string_to_quoted(src, opts)
      sha = Base.encode16(:crypto.hash(:sha256, src), case: :lower)
      path = Path.expand(file)
      modules = for {_, m} <- :ets.lookup(@table, {:module, path}), do: inspect(m)
      Process.put(:derive_ast_file, path)

      IO.puts(
        JSON.encode!(%{"file" => file, "sha256" => sha, "modules" => Enum.sort(modules), "helper" => @helper,
                       "ast" => term(ast)})
      )
    end
  end

  defp term({form, meta, args} = node) when (is_atom(form) or is_tuple(form)) and is_list(meta) and
                                              (is_list(args) or is_atom(args)) do
    %{
      "n" => if(is_atom(form), do: Atom.to_string(form), else: term(form)),
      "m" => meta(meta),
      "a" => if(is_list(args), do: Enum.map(args, &term/1), else: nil)
    }
    |> Map.merge(elixir(node))
  end

  defp term({a, b}), do: %{"pair" => [term(a), term(b)]}
  defp term(x) when is_atom(x), do: %{"atom" => Atom.to_string(x)}
  defp term(x) when is_binary(x), do: %{"bin" => x}
  defp term(x) when is_integer(x), do: %{"int" => x}
  defp term(x) when is_float(x), do: %{"float" => Float.to_string(x)}
  defp term(x) when is_list(x), do: %{"list" => Enum.map(x, &term/1)}
  defp term(x), do: raise(ArgumentError, "derive_ast: no encoding for #{inspect(x)}")

  # What Elixir says of a node: operator, special form, the call the compiler resolved there, or the module an
  # alias names.
  defp elixir({form, meta, args}) do
    arity = if is_list(args), do: length(args), else: 0

    own =
      if is_atom(form) do
        for {k, true} <- [{"op", is_list(args) and Macro.operator?(form, arity)},
                          {"sf", Macro.special_form?(form, arity)}],
            into: %{},
            do: {k, true}
      else
        %{}
      end

    name =
      case form do
        {:., _, [_, name]} when is_atom(name) -> name
        name when is_atom(name) -> name
        _ -> nil
      end

    key = {Process.get(:derive_ast_file), meta[:line], meta[:column], name}

    case :ets.lookup(@table, key) do
      [] ->
        own

      hits when form == :__aliases__ ->
        case hits |> Enum.map(fn {_, {m, _, _}, _} -> inspect(m) end) |> Enum.uniq() do
          [m] -> Map.put(own, "al", m)
          ms -> raise ArgumentError, "derive_ast: the alias at #{inspect(key)} names #{inspect(ms)}"
        end

      hits ->
        to = Enum.map(hits, fn {_, {m, f, a}, _} -> [inspect(m), Atom.to_string(f), a] end)
        in_ = hits |> Enum.map(fn {_, _, m} -> inspect(m) end) |> Enum.uniq()
        if length(in_) != 1, do: raise(ArgumentError, "derive_ast: calls at #{inspect(key)} in #{inspect(in_)}")
        ops = Process.get(:derive_ast_ops)

        top =
          case Enum.find_value(Enum.sort(hits), fn {_, t, _} -> operator(t, ops) end) do
            nil -> %{}
            {m, f, a} -> %{"top" => [inspect(m), Atom.to_string(f), a]}
          end

        own |> Map.merge(top) |> Map.merge(%{"to" => Enum.sort(to), "in" => hd(in_)})
    end
  end

  # The operators of Elixir's own modules by the function each compiles to; the first in sorted order where two
  # compile to one.
  defp operators do
    for m <- Application.spec(:elixir, :modules), Code.ensure_loaded?(m), function_exported?(m, :__info__, 1),
        {f, a} <- m.__info__(:functions) ++ m.__info__(:macros), Macro.operator?(f, a) do
      {m, f, a}
    end
    |> Enum.sort(:desc)
    |> Map.new(&{image(&1), &1})
  end

  defp operator({_, f, a} = t, ops), do: if(Macro.operator?(f, a), do: t, else: ops[image(t)])

  defp image({m, f, a}) do
    case :elixir_rewrite.inline(m, f, a) do
      {m2, f2} -> {m2, f2, a}
      false -> {m, f, a}
    end
  end

  defp meta(kw) do
    Enum.reduce(kw, %{}, fn
      {:parens, v}, acc ->
        Map.update(acc, "parens", [value(v)], &(&1 ++ [value(v)]))

      {k, v}, acc ->
        key = Atom.to_string(k)
        if Map.has_key?(acc, key), do: raise(ArgumentError, "derive_ast: meta key #{key} given twice")
        Map.put(acc, key, value(v))
    end)
  end

  defp value(v) when is_integer(v) or is_binary(v), do: v
  defp value(v) when is_atom(v), do: Atom.to_string(v)

  defp value(v) when is_list(v) do
    if Keyword.keyword?(v) and v != [], do: meta(v), else: Enum.map(v, &value/1)
  end

  defp value(v), do: raise(ArgumentError, "derive_ast: no encoding for meta value #{inspect(v)}")
end

DeriveAst.main(System.argv())
