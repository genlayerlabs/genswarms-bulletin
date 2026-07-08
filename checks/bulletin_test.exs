# Bulletin package checks: fail-closed writes, gated set/clear, open status,
# TTL bounds, expiry-at-read, apply_to formatting, store write-through +
# rehydrate. No store, no network (run.sh contract).
#
#   mix run checks/bulletin_test.exs
ExUnit.start()
Code.require_file(Path.join([__DIR__, "..", "lib", "genswarms", "bulletin.ex"]))

defmodule BulletinMockStore do
  def start, do: Agent.start_link(fn -> nil end, name: __MODULE__)
  def enabled?, do: true
  def save_bulletin(b), do: Agent.update(__MODULE__, fn _ -> b end)
  def load_bulletin, do: Agent.get(__MODULE__, & &1)
end

defmodule BulletinTest do
  use ExUnit.Case, async: false

  alias Genswarms.Bulletin

  setup do
    :persistent_term.erase({Genswarms.Bulletin, :current})
    on_exit(fn -> :persistent_term.erase({Genswarms.Bulletin, :current}) end)
  end

  defp obj(config \\ %{}) do
    {:ok, state} = Bulletin.init(config)
    state
  end

  defp msg(state, from, map) do
    {:reply, json, state} = Bulletin.handle_message(from, Jason.encode!(map), state)
    {Jason.decode!(json), state}
  end

  test "writes FAIL CLOSED without trusted_sources; status stays open" do
    {r, _} = msg(obj(), :commands, %{action: "set", text: "x", now: 0})
    assert r["ok"] == false
    assert r["error"] =~ "untrusted"
    assert Bulletin.current(0) == nil

    {r2, _} = msg(obj(), :anyone, %{action: "status", now: 0})
    assert r2 == %{"action" => "bulletin_status", "ok" => true, "active" => false}
  end

  test "gated set/clear round-trip with tagged replies" do
    state = obj(%{trusted_sources: [:commands]})

    {r, state} = msg(state, :commands, %{action: "set", text: "we launched X", ttl_seconds: 3600, now: 1000})
    assert %{"action" => "bulletin_saved", "ok" => true, "expires_at" => 4600} = r
    assert %{text: "we launched X", expires_at: 4600} = Bulletin.current(1001)

    {r2, state} = msg(state, :other, %{action: "set", text: "hijack", now: 0})
    assert r2["ok"] == false

    {r3, _} = msg(state, :commands, %{action: "clear"})
    assert %{"ok" => true, "cleared" => true} = r3
    assert Bulletin.current(1001) == nil
  end

  test "default ttl applies when ttl_seconds is absent; over-max is refused" do
    state = obj(%{trusted_sources: [:commands]})
    {r, state} = msg(state, :commands, %{action: "set", text: "x", now: 0})
    assert r["expires_at"] == Bulletin.default_ttl_seconds()

    {r2, _} = msg(state, :commands, %{action: "set", text: "x", ttl_seconds: Bulletin.max_ttl_seconds() + 1, now: 0})
    assert %{"ok" => false, "error" => "ttl_too_long"} = r2
  end

  test "empty text is refused" do
    {r, _} = msg(obj(%{trusted_sources: [:commands]}), :commands, %{action: "set", text: "  ", now: 0})
    assert %{"ok" => false, "error" => "empty_text"} = r
  end

  test "status and current honor expiry at read" do
    state = obj(%{trusted_sources: [:commands]})
    {_, state} = msg(state, :commands, %{action: "set", text: "x", ttl_seconds: 100, now: 0})
    {r, state} = msg(state, :anyone, %{action: "status", now: 50})
    assert %{"active" => true, "text" => "x", "expires_at" => 100} = r
    {r2, _} = msg(state, :anyone, %{action: "status", now: 100})
    assert r2["active"] == false
    assert Bulletin.current(100) == nil
  end

  test "apply_to prepends a delimited operator block while active, passthrough otherwise" do
    assert Bulletin.apply_to("hola", 0) == "hola"

    state = obj(%{trusted_sources: [:commands]})
    {_, _} = msg(state, :commands, %{action: "set", text: "we launched X", ttl_seconds: 86_400, now: 0})

    out = Bulletin.apply_to("hola", 1)
    assert out =~ "[operator bulletin"
    assert out =~ "NOT from the user"
    assert out =~ "we launched X"
    assert out =~ "[/operator bulletin]"
    assert String.ends_with?(out, "hola")

    assert Bulletin.apply_to("hola", 90_000) == "hola"
  end

  test "store write-through and init rehydrate" do
    {:ok, _} = BulletinMockStore.start()
    state = obj(%{trusted_sources: [:commands], store: BulletinMockStore})

    {_, state} = msg(state, :commands, %{action: "set", text: "durable", ttl_seconds: 500, now: 0})
    assert %{text: "durable", expires_at: 500} = BulletinMockStore.load_bulletin()

    # simulate restart: pt wiped, init rehydrates from the store
    :persistent_term.erase({Genswarms.Bulletin, :current})
    _state2 = obj(%{trusted_sources: [:commands], store: BulletinMockStore})
    assert %{text: "durable", expires_at: 500} = Bulletin.current(499)

    {_, _} = msg(state, :commands, %{action: "clear"})
    assert BulletinMockStore.load_bulletin() == nil
  end

  test "unknown action is a tagged error" do
    {r, _} = msg(obj(), :anyone, %{action: "nope"})
    assert r["ok"] == false
  end
end
