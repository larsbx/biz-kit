defmodule ScfCore.Money do
  @moduledoc "Dinar algérien amounts as integer centimes (1 DA = 100 centimes)."

  @doc """
  Formats centimes for a console language, always with Western digits:
  `:fr` `"1 234 567,89 DA"`, `:ar` `"1 234 567,89 د.ج"`, `:en`
  `"DZD 1,234,567.89"`.
  """
  def format(centimes, locale \\ :fr) when is_integer(centimes) do
    sign = if centimes < 0, do: "-", else: ""
    units = div(abs(centimes), 100)
    cents = abs(centimes) |> rem(100) |> Integer.to_string() |> String.pad_leading(2, "0")

    case locale do
      :en -> "#{sign}DZD #{group(units, ",")}.#{cents}"
      :ar -> "#{sign}#{group(units, " ")},#{cents} د.ج"
      _ -> "#{sign}#{group(units, " ")},#{cents} DA"
    end
  end

  # ASCII digits only: Algeria writes Western numerals in French and Arabic.
  @space_grouped ~S"[0-9]{1,3}(?:[ \x{00A0}\x{202F}][0-9]{3})+|[0-9]+"
  @comma_grouped ~S"[0-9]{1,3}(?:,[0-9]{3})+"
  @amount Regex.compile!(
            ~S"\A(?:DZD\s*)?(?:(" <>
              @space_grouped <>
              ~S")(?:[,.]([0-9]{1,2}))?|(" <>
              @comma_grouped <> ~S")\.([0-9]{1,2}))(?:\s*(?:DA|DZD|د\.ج|دج))?\z",
            "u"
          )

  @doc """
  Parses a positive amount typed in dinars into centimes, in any console
  language: `"1 234,56"`, `"1,234.56"`, `"1234.5"`, with an optional `DA`,
  `DZD` or `د.ج` sign. Thousands are grouped in threes by spaces (incl.
  no-break), or by commas with a dot decimal; at most two decimals; Western
  digits only. Anything else (`"1,234"`, `"١٢٣"`) is refused, never rounded
  or guessed.
  """
  def parse(text) when is_binary(text) do
    case Regex.run(@amount, String.trim(text)) do
      nil ->
        {:error, :invalid_amount}

      [_ | groups] ->
        {units, decimals} =
          case groups do
            [units] -> {units, ""}
            [units, decimals] -> {units, decimals}
            ["", "", units, decimals] -> {units, decimals}
          end

        digits = String.replace(units, ~r/[^0-9]/, "")

        {:ok,
         String.to_integer(digits) * 100 +
           String.to_integer(String.pad_trailing(decimals, 2, "0"))}
    end
  end

  def parse(_), do: {:error, :invalid_amount}

  defp group(n, separator),
    do:
      n
      |> Integer.to_string()
      |> String.reverse()
      |> String.replace(~r/([0-9]{3})(?=[0-9])/, "\\1" <> separator)
      |> String.reverse()
end
