defmodule CoopSubstrate.Commands.WireTest do
  use ExUnit.Case, async: true

  alias CoopSubstrate.Commands.Wire

  @pending %{
    id: "held-1",
    type: "TaskCancelled",
    payload: %{"reason" => "duplicate"},
    signing_bytes: <<0, 255, 1>>,
    expires_at: 1_700_000_300_000
  }

  test "a held command is its id, type, base64url signing bytes and expiry" do
    assert Wire.held(@pending) == %{
             id: "held-1",
             type: "TaskCancelled",
             signing_bytes: "AP8B",
             expires_at: 1_700_000_300_000
           }
  end

  test "an appended event, or several, is its id and global sequence" do
    one = %{event_id: "e1", global_seq: 7, payload: %{}}
    assert Wire.appended(one) == %{event_id: "e1", global_seq: 7}

    assert Wire.appended([one, %{one | event_id: "e2", global_seq: 8}]) == %{
             events: [%{event_id: "e1", global_seq: 7}, %{event_id: "e2", global_seq: 8}]
           }
  end

  test "bytes travel as unpadded base64url both ways" do
    assert Wire.encode(<<251, 255>>) == "-_8"
    assert Wire.decode("-_8") == {:ok, <<251, 255>>}
    # As the hosts always decoded: padding is tolerated, other characters are not.
    assert Wire.decode("-_8=") == {:ok, <<251, 255>>}
    assert Wire.decode("+/8") == {:error, :bad_request}
    assert Wire.decode(nil) == {:error, :bad_request}
  end

  test "a signature body is exactly one Ed25519 signature" do
    sig = :crypto.strong_rand_bytes(64)
    assert Wire.signature(%{"signature" => Wire.encode(sig)}) == {:ok, sig}

    for body <- [
          %{"signature" => Wire.encode(:crypto.strong_rand_bytes(63))},
          %{"signature" => Wire.encode(sig), "extra" => 1},
          %{"signature" => "not base64url!"},
          %{"signature" => 1},
          %{},
          nil
        ],
        do: assert(Wire.signature(body) == {:error, :bad_request})
  end
end
