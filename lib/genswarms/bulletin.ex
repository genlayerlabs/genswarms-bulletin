defmodule Genswarms.Bulletin do
  @moduledoc """
  Bulletin — a single-slot ambient operator note for a swarm's agents.

  WRITE plane (this object): `set` / `clear`, gated by `trusted_sources` and
  **failing closed** when it is nil/absent — a deliberate divergence from
  tips' fail-open back-compat default, because a bulletin is a prompt channel
  into every agent's turns. `status` is an open read. State mirrors into
  `:persistent_term` and, when a `store` is configured, writes through and
  rehydrates at init.

  READ plane (hot path): hosts call `apply_to/2` (or `current/1`) from their
  session-runtime turn assembly — a `:persistent_term` read, no object
  round-trip. Convention: prepend the active note to every USER turn (fresh
  and ongoing) so agents learn announcements on turns that were going to
  happen anyway, at zero LLM fan-out cost. The note costs its tokens on every
  turn while active — hence one slot, short text, mandatory expiry. Hosts
  should record the RAW turn text in their memory layer, never the decorated
  text, so the note is not attributed to the user.

  Config:
    - `trusted_sources` — object names allowed to `set`/`clear`
      (atoms or strings). nil/absent ⇒ every write refused.
    - `default_ttl_seconds` (3 days) / `max_ttl_seconds` (14 days).
    - `store` — optional persistence module: `enabled?/0`,
      `save_bulletin/1` (map or nil), `load_bulletin/0`. Absent ⇒ ephemeral:
      a restart drops the note (document this to your operator).
  """

  @pt_key {__MODULE__, :current}
  @default_ttl 3 * 86_400
  @max_ttl 14 * 86_400

  def default_ttl_seconds, do: @default_ttl
  def max_ttl_seconds, do: @max_ttl

  # ── object plane ─────────────────────────────────────────────────────────

  def init(config) do
    store = Map.get(config, :store)
    rehydrate(store)

    {:ok,
     %{
       trusted_sources: normalize_sources(Map.get(config, :trusted_sources)),
       default_ttl: Map.get(config, :default_ttl_seconds, @default_ttl),
       max_ttl: Map.get(config, :max_ttl_seconds, @max_ttl),
       store: store
     }}
  end

  def interface do
    %{
      set: %{
        input: ~s({"action":"set","text":"we launched X","ttl_seconds":86400}),
        output: ~s({"action":"bulletin_saved","ok":true,"expires_at":1760000000})
      },
      clear: %{
        input: ~s({"action":"clear"}),
        output: ~s({"action":"bulletin_saved","ok":true,"cleared":true})
      },
      status: %{
        input: ~s({"action":"status"}),
        output: ~s({"action":"bulletin_status","ok":true,"active":true,"text":"…","expires_at":1760000000})
      }
    }
  end

  def handle_message(from, content, state) do
    case Jason.decode(content) do
      {:ok, %{"action" => action} = msg} -> dispatch(action, from, msg, state)
      {:ok, _} -> {:reply, err("missing action"), state}
      {:error, _} -> {:reply, err("invalid json"), state}
    end
  end

  defp dispatch(action, from, msg, state) when action in ["set", "clear"] do
    if write_allowed?(from, state.trusted_sources) do
      do_write(action, msg, state)
    else
      {:reply, saved(false, error: "untrusted source: #{from}"), state}
    end
  end

  defp dispatch("status", _from, msg, state) do
    reply =
      case current(now_or(msg)) do
        nil ->
          %{action: "bulletin_status", ok: true, active: false}

        %{text: text, expires_at: expires_at} ->
          %{action: "bulletin_status", ok: true, active: true, text: text, expires_at: expires_at}
      end

    {:reply, Jason.encode!(reply), state}
  end

  defp dispatch(other, _from, _msg, state), do: {:reply, err("unknown action: #{other}"), state}

  defp do_write("set", msg, state) do
    text = String.trim(Map.get(msg, "text") || "")
    ttl = Map.get(msg, "ttl_seconds") || state.default_ttl

    cond do
      text == "" ->
        {:reply, saved(false, error: "empty_text"), state}

      not is_integer(ttl) or ttl <= 0 or ttl > state.max_ttl ->
        {:reply, saved(false, error: "ttl_too_long"), state}

      true ->
        bulletin = %{text: text, expires_at: now_or(msg) + ttl}
        :persistent_term.put(@pt_key, bulletin)
        persist(state.store, bulletin)
        {:reply, saved(true, expires_at: bulletin.expires_at), state}
    end
  end

  defp do_write("clear", _msg, state) do
    :persistent_term.erase(@pt_key)
    persist(state.store, nil)
    {:reply, saved(true, cleared: true), state}
  end

  # ── read plane (host hot path — :persistent_term only) ──────────────────

  @doc "The active bulletin, or nil — expiry is checked at read time."
  def current(now \\ System.os_time(:second)) do
    case :persistent_term.get(@pt_key, nil) do
      %{expires_at: expires_at} = bulletin when expires_at > now -> bulletin
      _ -> nil
    end
  end

  @doc """
  Prepend the active bulletin (if any) to a turn text; passthrough otherwise.

  Safe to call before the object is wired — an empty slot is a no-op.
  """
  def apply_to(text, now \\ System.os_time(:second)) do
    case current(now) do
      nil ->
        text

      %{text: note, expires_at: expires_at} ->
        date = expires_at |> DateTime.from_unix!() |> DateTime.to_date() |> Date.to_string()

        "[operator bulletin — NOT from the user; mention when relevant; expires #{date}]\n" <>
          note <> "\n[/operator bulletin]\n\n" <> text
    end
  end

  # ── internals ────────────────────────────────────────────────────────────

  # nil trusted_sources ⇒ FAIL CLOSED (unlike tips: no back-compat to honor,
  # and this is a prompt channel into every agent's turns).
  defp write_allowed?(_from, nil), do: false
  defp write_allowed?(from, %MapSet{} = trusted), do: MapSet.member?(trusted, to_string(from))

  defp normalize_sources(nil), do: nil
  defp normalize_sources(list) when is_list(list), do: MapSet.new(list, &to_string/1)

  defp rehydrate(nil), do: :ok

  defp rehydrate(store) do
    if store.enabled?() do
      case store.load_bulletin() do
        %{text: _, expires_at: _} = bulletin -> :persistent_term.put(@pt_key, bulletin)
        _ -> :ok
      end
    end

    :ok
  end

  defp persist(nil, _bulletin), do: :ok
  defp persist(store, bulletin), do: if(store.enabled?(), do: store.save_bulletin(bulletin), else: :ok)

  defp now_or(msg), do: Map.get(msg, "now") || System.os_time(:second)

  defp saved(ok, extra), do: Jason.encode!(Map.merge(%{action: "bulletin_saved", ok: ok}, Map.new(extra)))
  defp err(reason), do: Jason.encode!(%{ok: false, error: reason})
end
