defmodule CommerceCore.CatalogAdmissionTest do
  use ExUnit.Case, async: true

  alias CommerceCore.CatalogAdmission, as: Admission

  defp price(currency, minor), do: %{"currency" => currency, "minor_units" => minor}

  defp product(overrides \\ %{}) do
    Map.merge(
      %{
        "schema" => "bizkit.catalog.product.v1",
        "merchant" => "seller",
        "expected_version" => 0,
        "id" => "beans",
        "sku" => "BEANS-1KG",
        "visibility" => "published",
        "prices" => [price("USD", 1800), price("EUR", 1650)],
        "variants" => [
          %{"id" => "beans-5", "sku" => "BEANS-5KG", "prices" => [price("USD", 8000)]}
        ],
        "tax_context" => "food"
      },
      overrides
    )
  end

  defp published(catalogs \\ %{}, key \\ :seller, wire \\ product()) do
    {:ok, catalogs} = Admission.put(catalogs, key, "seller", wire)
    catalogs
  end

  describe "put/4" do
    test "admits a product at the merchant's next revision" do
      catalogs = published()
      assert Admission.version(catalogs, :seller) == 1

      next = product(%{"expected_version" => 1, "prices" => [price("USD", 1900)]})
      assert {:ok, catalogs} = Admission.put(catalogs, :seller, "seller", next)
      assert Admission.version(catalogs, :seller) == 2
    end

    test "refuses a stale revision, so concurrent publications admit one" do
      catalogs = published()

      assert Admission.put(catalogs, :seller, "seller", product()) ==
               {:error, :stale_catalog_revision}
    end

    test "the signer's merchant, not the payload's, scopes the write" do
      assert Admission.put(%{}, :seller, "seller", product(%{"merchant" => "other"})) ==
               {:error, :wrong_merchant}
    end

    test "catalogs are isolated per scope key" do
      catalogs = published() |> published(:other)
      assert Admission.version(catalogs, :seller) == 1
      assert Admission.version(catalogs, :other) == 1
      assert Admission.version(catalogs, :absent) == 0
    end

    test "refuses malformed wire without changing state" do
      assert {:error, _} = Admission.put(%{}, :seller, "seller", Map.delete(product(), "sku"))
      assert {:error, _} = Admission.put(%{}, :seller, "seller", :not_a_map)
    end
  end

  describe "offer_price/5" do
    test "is unconstrained before the merchant's first catalog event" do
      assert Admission.offer_price(%{}, :seller, "ANYTHING", "USD", 1) == :ok
    end

    test "binds a product or variant SKU to its published price in that currency" do
      catalogs = published()
      assert Admission.offer_price(catalogs, :seller, "BEANS-1KG", "USD", 1800) == :ok
      assert Admission.offer_price(catalogs, :seller, "BEANS-1KG", "EUR", 1650) == :ok
      assert Admission.offer_price(catalogs, :seller, "BEANS-5KG", "USD", 8000) == :ok
    end

    test "refuses a price that differs from the catalog" do
      catalogs = published()

      assert Admission.offer_price(catalogs, :seller, "BEANS-1KG", "USD", 1799) ==
               {:error, :offer_price_not_catalog_price}
    end

    test "refuses an unknown SKU, an unoffered or unknown currency" do
      catalogs = published()

      assert Admission.offer_price(catalogs, :seller, "NOPE", "USD", 1800) ==
               {:error, :unknown_catalog_sku}

      assert Admission.offer_price(catalogs, :seller, "BEANS-5KG", "EUR", 8000) ==
               {:error, :currency_not_offered}

      assert Admission.offer_price(catalogs, :seller, "BEANS-1KG", "XYZ", 1800) ==
               {:error, :currency_not_offered}
    end

    test "refuses a SKU whose product is hidden or disabled" do
      for visibility <- ~w(hidden disabled) do
        catalogs = published(%{}, :seller, product(%{"visibility" => visibility}))

        assert Admission.offer_price(catalogs, :seller, "BEANS-1KG", "USD", 1800) ==
                 {:error, :not_published}
      end
    end

    test "follows the current revision, not an earlier one" do
      repriced = product(%{"expected_version" => 1, "prices" => [price("USD", 2000)]})
      {:ok, catalogs} = Admission.put(published(), :seller, "seller", repriced)

      assert Admission.offer_price(catalogs, :seller, "BEANS-1KG", "USD", 1800) ==
               {:error, :offer_price_not_catalog_price}

      assert Admission.offer_price(catalogs, :seller, "BEANS-1KG", "USD", 2000) == :ok
    end
  end
end
