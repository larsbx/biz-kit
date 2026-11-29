ExUnit.start()
defmodule BizKit.UI.DispatchPilotTest do
  use ExUnit.Case, async: true
  alias BizKit.UI.DispatchPilot
  alias DispatchWeb.Schemas.{Trip, TripList, LocationConsent, LocationConsentRequest}

  test "actual Trip and nested consent schema preserve required nullable fields" do
    assert {:ok, %{shape: {:object, f}, effect: :offline_only, disclosure: :host_required}} =
      DispatchPilot.descriptor(Trip)
    assert Enum.sort(Map.keys(f)) == Enum.sort(Trip.schema().required)
    assert f.status.shape == {:enum, ["PLANNED", "ACTIVE"]}
    assert f.ends_at == %{required: true, mode: :internal, shape: {:nullable, :"date-time"}}
    assert {:nullable, {:object, consent}} = f.location_consent.shape
    assert Enum.sort(Map.keys(consent)) == Enum.sort(LocationConsent.schema().required)
    assert consent.revoked_at.shape == {:nullable, :"date-time"}
    assert consent.expires_at.required
    assert Enum.all?(f, fn {_, field} -> field.mode == :internal end)
  end

  test "list uses the same trip shape and request schemas are not admitted" do
    assert {:ok, %{shape: trip}} = DispatchPilot.descriptor(Trip)
    assert {:ok, %{shape: {:object, %{assignments: %{required: true, shape: {:array, ^trip}}}}}} =
      DispatchPilot.descriptor(TripList)
    assert {:error, :unmapped_schema} = DispatchPilot.descriptor(LocationConsentRequest)
    assert {:error, :unmapped_schema} = DispatchPilot.descriptor("arbitrary")
  end
end
