defmodule TaskHost.Assistant.Lang do
  @moduledoc """
  The assistant's output gate: a closed subset of OpenUI Lang checked against
  the component library in `priv/assistant/library.json`
  (docs/architecture/2026-12-02-operations-assistant.md).

  The subset is statements `name = Expression`, one per line, where an
  expression is a component call with positional arguments, a JSON string,
  `null`, a list, or a reference to another statement. Actions, `$variables`,
  ternaries, objects, numbers, comments, Query and Mutation are refused, as is
  any program OpenUI would only partly render: whereas OpenUI drops what it
  cannot render, this gate refuses the whole program.

  `check/2` returns the program re-serialized as one canonical statement, so
  the browser renders exactly the tree that was checked.
  """

  alias TaskHost.Assistant.Library

  @library_path Path.expand("../../../priv/assistant/library.json", __DIR__)
  @external_resource @library_path

  @max_bytes 32_768
  @max_list 50
  @max_string 2_000
  @max_nodes 500
  @identifier ~r/\A[A-Za-z0-9][A-Za-z0-9_.-]{0,127}\z/

  @type library :: Library.t()
  @type tree :: {String.t(), [String.t() | nil | [tree]]}

  @doc "Validates a decoded library document."
  @spec load_library(term) :: {:ok, library} | {:error, :invalid_library}
  defdelegate load_library(document), to: TaskHost.Assistant.Library, as: :load

  {:ok, library} = @library_path |> File.read!() |> Jason.decode!() |> Library.load()
  @library library

  @doc "The component library shipped with TaskHost."
  @spec library() :: library
  def library, do: @library

  @doc "Checks `text` against `library` and returns the canonical program and its tree."
  @spec check(String.t(), library) :: {:ok, String.t(), tree} | {:error, atom}
  def check(text, _library) when is_binary(text) and byte_size(text) > @max_bytes,
    do: {:error, :too_large}

  def check(text, library) when is_binary(text) do
    with true <- String.valid?(text) or {:error, :syntax},
         {:ok, tokens} <- lex(unfence(text), []),
         {:ok, statements} <- statements(tokens, %{}),
         {:ok, tree, seen, _nodes} <- resolve_root(statements, library),
         true <- map_size(seen) == map_size(statements) or {:error, :orphan_statement} do
      {:ok, "root = " <> serialize(tree), tree}
    end
  end

  @doc "Every `task_id` the tree names, for checking against what tools returned."
  @spec task_ids(tree, library) :: MapSet.t(String.t())
  def task_ids(tree, library \\ @library), do: collect(tree, library, MapSet.new())

  @doc "The system prompt describing the subset and the library."
  @spec prompt(library) :: String.t()
  def prompt(library) do
    signatures =
      Enum.map_join(library.order, "\n", fn name ->
        %{description: description, props: props} = library.components[name]
        "- #{name}(#{Enum.map_join(props, ", ", &signature/1)}): #{description}"
      end)

    """
    Answer in OpenUI Lang. Output only the program: no prose around it and no code fences.

    Grammar:
    - One statement per line: `name = Expression`. Define `root = #{library.root}(...)`.
    - An expression is a component call `Name(arg, ...)` with positional arguments in \
    the order shown, a double-quoted JSON string, `null` for an omitted optional argument, \
    a `[...]` list of components, or the name of another statement.
    - Use only the components below. No @actions, $variables, ternaries, objects, numbers, \
    comments, Query or Mutation. Every statement must be used, and names are unique.
    - At most #{@max_list} items per list and #{@max_string} characters per string.
    - Quote task_id values exactly as a tool returned them while preparing this answer; never invent one.

    Components (`name?` is optional):
    #{signatures}

    Example:
    root = #{library.root}([Text("Two tasks are past due."), OpenSection("Show past-due work", "overdue")])
    """
  end

  # -- lexing ------------------------------------------------------------------

  defp unfence(text) do
    lines = text |> String.trim() |> String.split("\n")

    lines =
      if match?(["```" <> _ | _], lines), do: tl(lines), else: lines

    lines =
      if List.last(lines) |> to_string() |> String.trim() == "```",
        do: Enum.drop(lines, -1),
        else: lines

    Enum.join(lines, "\n")
  end

  defp lex(<<>>, acc), do: {:ok, Enum.reverse(acc)}
  defp lex(<<c, rest::binary>>, acc) when c in [?\s, ?\t, ?\r], do: lex(rest, acc)
  defp lex(<<?\n, rest::binary>>, acc), do: lex(rest, [:nl | acc])

  defp lex(<<c, rest::binary>>, acc) when c in ~c"=()[],",
    do: lex(rest, [<<c>> | acc])

  defp lex(<<?", _::binary>> = text, acc) do
    with {:ok, len} <- string_length(text, 1),
         <<literal::binary-size(len), rest::binary>> = text,
         {:ok, value} when is_binary(value) <- Jason.decode(literal) do
      lex(rest, [{:str, value} | acc])
    else
      _ -> {:error, :syntax}
    end
  end

  defp lex(<<c, _::binary>> = text, acc) when c in ?0..?9 do
    [digits] = Regex.run(~r/\A[0-9]+/, text)
    rest = binary_part(text, byte_size(digits), byte_size(text) - byte_size(digits))
    if word_char?(rest), do: {:error, :syntax}, else: lex(rest, [{:int, digits} | acc])
  end

  defp lex(<<c, _::binary>> = text, acc) when c in ?a..?z or c in ?A..?Z or c == ?_ do
    [word] = Regex.run(~r/\A[A-Za-z_][A-Za-z0-9_]*/, text)
    rest = binary_part(text, byte_size(word), byte_size(text) - byte_size(word))
    lex(rest, [if(word == "null", do: :null, else: {:word, word}) | acc])
  end

  defp lex(_, _), do: {:error, :syntax}

  defp word_char?(<<c, _::binary>>), do: c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c == ?_
  defp word_char?(_), do: false

  defp string_length(text, i) when i >= byte_size(text), do: :error

  defp string_length(text, i) do
    case :binary.at(text, i) do
      ?" -> {:ok, i + 1}
      ?\\ -> string_length(text, i + 2)
      ?\n -> :error
      _ -> string_length(text, i + 1)
    end
  end

  # -- parsing -----------------------------------------------------------------

  defp statements([], acc), do: {:ok, acc}
  defp statements([:nl | rest], acc), do: statements(rest, acc)

  defp statements([{:word, name}, "=" | rest], acc) do
    with {:ok, expr, rest} <- expr(rest),
         true <- not Map.has_key?(acc, name) or {:error, :duplicate_statement} do
      case rest do
        [] -> statements([], Map.put(acc, name, expr))
        [:nl | rest] -> statements(rest, Map.put(acc, name, expr))
        _ -> {:error, :syntax}
      end
    end
  end

  defp statements(_, _), do: {:error, :syntax}

  defp expr([{:word, name}, "(" | rest]) do
    with {:ok, args, rest} <- items(rest, ")", []), do: {:ok, {:call, name, args}, rest}
  end

  defp expr(["[" | rest]) do
    with {:ok, items, rest} <- items(rest, "]", []), do: {:ok, {:list, items}, rest}
  end

  defp expr([{:word, name} | rest]), do: {:ok, {:ref, name}, rest}
  defp expr([{:str, _} = s | rest]), do: {:ok, s, rest}
  defp expr([{:int, _} = i | rest]), do: {:ok, i, rest}
  defp expr([:null | rest]), do: {:ok, :null, rest}
  defp expr(_), do: {:error, :syntax}

  defp items([close | rest], close, []), do: {:ok, [], rest}

  defp items(tokens, close, acc) do
    with {:ok, item, rest} <- expr(tokens) do
      case rest do
        [^close | rest] -> {:ok, Enum.reverse([item | acc]), rest}
        ["," | rest] -> items_after_comma(rest, close, [item | acc])
        _ -> {:error, :syntax}
      end
    end
  end

  defp items_after_comma([close | _], close, _), do: {:error, :syntax}
  defp items_after_comma(tokens, close, acc), do: items(tokens, close, acc)

  # -- resolution and typing ---------------------------------------------------

  defp resolve_root(statements, library) do
    case statements do
      %{"root" => {:call, name, _} = call} when name == library.root ->
        ctx = %{statements: statements, library: library, stack: ["root"]}
        call(call, ctx, %{"root" => true}, 0)

      _ ->
        {:error, :invalid_root}
    end
  end

  defp call({:call, name, args}, ctx, seen, nodes) do
    with {:ok, %{props: props}} <- component_named(ctx.library, name),
         true <- length(args) <= length(props) or {:error, :excess_arguments},
         true <- nodes < @max_nodes or {:error, :too_large},
         {:ok, values, seen, nodes} <- arguments(props, args, ctx, seen, nodes + 1) do
      {:ok, {name, trim_nulls(values)}, seen, nodes}
    end
  end

  defp component_named(library, name) do
    case library.components do
      %{^name => component} -> {:ok, component}
      _ -> {:error, :unknown_component}
    end
  end

  defp arguments(props, args, ctx, seen, nodes) do
    padded = args ++ List.duplicate(:absent, length(props) - length(args))

    Enum.zip(props, padded)
    |> Enum.reduce_while({:ok, [], seen, nodes}, fn {{_, type}, arg}, {:ok, acc, seen, nodes} ->
      case value(type, arg, ctx, seen, nodes) do
        {:ok, v, seen, nodes} -> {:cont, {:ok, [v | acc], seen, nodes}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, acc, seen, nodes} -> {:ok, Enum.reverse(acc), seen, nodes}
      error -> error
    end
  end

  defp value({:optional, _}, arg, _ctx, seen, nodes) when arg in [:absent, :null],
    do: {:ok, nil, seen, nodes}

  defp value({:optional, type}, arg, ctx, seen, nodes), do: value(type, arg, ctx, seen, nodes)
  defp value(_type, :absent, _ctx, _seen, _nodes), do: {:error, :missing_argument}

  defp value(:string, {:str, s}, _ctx, seen, nodes) do
    cond do
      String.length(s) > @max_string -> {:error, :too_large}
      String.match?(s, ~r/[\x00-\x08\x0B-\x1F\x7F]/u) -> {:error, :type_mismatch}
      true -> {:ok, s, seen, nodes}
    end
  end

  defp value(:identifier, {:str, s}, _ctx, seen, nodes) do
    if Regex.match?(@identifier, s), do: {:ok, s, seen, nodes}, else: {:error, :type_mismatch}
  end

  defp value({:enum, set}, {:str, s}, _ctx, seen, nodes) do
    if s in set, do: {:ok, s, seen, nodes}, else: {:error, :type_mismatch}
  end

  defp value({:list, _}, {:list, items}, _ctx, _seen, _nodes) when length(items) > @max_list,
    do: {:error, :too_large}

  defp value({:list, allowed}, {:list, items}, ctx, seen, nodes) do
    Enum.reduce_while(items, {:ok, [], seen, nodes}, fn item, {:ok, acc, seen, nodes} ->
      case element(allowed, item, ctx, seen, nodes) do
        {:ok, node, seen, nodes} -> {:cont, {:ok, [node | acc], seen, nodes}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, acc, seen, nodes} -> {:ok, Enum.reverse(acc), seen, nodes}
      error -> error
    end
  end

  defp value(_type, _arg, _ctx, _seen, _nodes), do: {:error, :type_mismatch}

  defp element(allowed, {:call, name, _} = call, ctx, seen, nodes) do
    with {:ok, _} <- component_named(ctx.library, name),
         true <- name in allowed or {:error, :type_mismatch},
         do: call(call, ctx, seen, nodes)
  end

  defp element(allowed, {:ref, ref}, ctx, seen, nodes) do
    case ctx.statements do
      %{^ref => {:call, name, _} = call} ->
        with {:ok, _} <- component_named(ctx.library, name),
             true <- name in allowed or {:error, :type_mismatch},
             true <- ref not in ctx.stack or {:error, :cycle} do
          call(call, %{ctx | stack: [ref | ctx.stack]}, Map.put(seen, ref, true), nodes)
        end

      %{^ref => _} ->
        {:error, :type_mismatch}

      _ ->
        {:error, :unresolved_reference}
    end
  end

  defp element(_allowed, _item, _ctx, _seen, _nodes), do: {:error, :type_mismatch}

  defp trim_nulls(values),
    do: values |> Enum.reverse() |> Enum.drop_while(&is_nil/1) |> Enum.reverse()

  @doc "Bind checked Prefill nodes to a host-issued answer ID, outside the model grammar."
  def bind_prefills({"Reply", [blocks]}, answer_id) do
    prefills =
      for {"Prefill", [_label, task, action, text]} <- blocks do
        %{"task_id" => task, "action" => action, "text" => text}
      end

    bound =
      Enum.map(blocks, fn
        {"Prefill", args} -> {"Prefill", args ++ [answer_id]}
        block -> block
      end)

    {"root = " <> serialize({"Reply", [bound]}), prefills}
  end

  # -- output ------------------------------------------------------------------

  defp serialize({name, args}), do: "#{name}(#{Enum.map_join(args, ", ", &serialize_value/1)})"

  defp serialize_value(nil), do: "null"
  defp serialize_value(s) when is_binary(s), do: Jason.encode!(s)

  defp serialize_value(list) when is_list(list),
    do: "[#{Enum.map_join(list, ", ", &serialize/1)}]"

  defp collect({name, args}, library, acc) do
    library.components[name].props
    |> Enum.zip(args)
    |> Enum.reduce(acc, fn
      {{"task_id", _}, id}, acc when is_binary(id) -> MapSet.put(acc, id)
      {_, list}, acc when is_list(list) -> Enum.reduce(list, acc, &collect(&1, library, &2))
      _, acc -> acc
    end)
  end

  defp signature({name, {:optional, type}}), do: "#{name}?: #{type_text(type)}"
  defp signature({name, type}), do: "#{name}: #{type_text(type)}"

  defp type_text(:string), do: "string"
  defp type_text(:identifier), do: "identifier"
  defp type_text({:enum, values}), do: Enum.map_join(values, " | ", &Jason.encode!/1)
  defp type_text({:list, names}), do: "[#{Enum.join(names, " | ")}]"
end
