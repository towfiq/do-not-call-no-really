defmodule DncWatchdogWeb.CommunicationComponents do
  @moduledoc false
  use Phoenix.Component

  use Phoenix.VerifiedRoutes,
    endpoint: DncWatchdogWeb.Endpoint,
    router: DncWatchdogWeb.Router,
    statics: DncWatchdogWeb.static_paths()

  alias DncWatchdog.Enforcement.Case
  alias DncWatchdog.Enforcement.ContactFilter
  alias DncWatchdog.Enforcement.Damages
  alias DncWatchdog.Enforcement.ExcludedSender
  alias DncWatchdogWeb.CommunicationCount
  alias Phoenix.LiveView.JS

  attr :communication, :map, required: true
  attr :target, :any, default: nil

  def violation_button(assigns) do
    ~H"""
    <.status_button
      id={"violation-#{@communication.id}"}
      label="Violation"
      active={@communication.violation_status == "violation"}
      value="violation"
      comm_id={@communication.id}
      target={@target}
    />
    """
  end

  attr :communication, :map, required: true
  attr :target, :any, default: nil

  def not_violation_button(assigns) do
    ~H"""
    <.status_button
      id={"excluded-#{@communication.id}"}
      label="Not a violation"
      active={@communication.violation_status == "excluded"}
      value="excluded"
      comm_id={@communication.id}
      target={@target}
    />
    """
  end

  attr :communication, :map, required: true
  attr :target, :any, default: nil

  def exempt_button(assigns) do
    ~H"""
    <.status_button
      id={"exempt-#{@communication.id}"}
      label="Exempt"
      active={@communication.violation_status == "exempt"}
      value="exempt"
      comm_id={@communication.id}
      target={@target}
      title="Political calls, polls, and similar contacts kept out of a TCPA claim"
    />
    """
  end

  attr :communication, :map, required: true
  attr :target, :any, default: nil

  def spam_button(assigns) do
    spam? = assigns.communication.spam == true
    assigns = assign(assigns, :spam?, spam?)

    ~H"""
    <button
      type="button"
      id={"spam-#{@communication.id}"}
      phx-click="set_spam"
      phx-value-id={@communication.id}
      phx-value-spam={if @spam?, do: "false", else: "true"}
      phx-target={@target}
      class={[
        "min-h-7 rounded-md px-2 text-xs font-medium whitespace-nowrap ring-1 ring-inset focus-visible:outline-indigo-600",
        @spam? && "bg-fuchsia-100 text-fuchsia-800 ring-fuchsia-300",
        !@spam? && "bg-white text-slate-700 ring-slate-300 hover:bg-slate-50"
      ]}
    >
      {if @spam?, do: "Unspam", else: "Mark spam"}
    </button>
    """
  end

  attr :communication, :map, required: true
  attr :target, :any, default: nil

  def exclude_sender_button(assigns) do
    peer = ContactFilter.peer_for(assigns.communication)
    assigns = assign(assigns, :peer, peer)

    ~H"""
    <button
      :if={ExcludedSender.peer_key(@peer) != ""}
      type="button"
      id={"exclude-sender-#{@communication.id}"}
      phx-click="exclude_sender"
      phx-value-id={@communication.id}
      data-confirm={exclude_sender_confirm(@peer)}
      phx-target={@target}
      class="action-chip min-h-7 bg-white text-slate-700 focus-visible:outline-indigo-600"
      aria-label={"Exclude sender #{@peer} from current and future reviews"}
      title={exclude_sender_confirm(@peer)}
    >
      Exclude sender
    </button>
    """
  end

  attr :communication, :map, required: true
  attr :target, :any, default: nil
  attr :show_exclude_sender, :boolean, default: true

  def violation_controls(assigns) do
    ~H"""
    <div
      role="group"
      aria-label={"Review #{@communication.direction} #{@communication.channel} at #{format_timestamp(@communication.timestamp)}"}
      class="flex flex-wrap items-center gap-1.5"
    >
      <.violation_button communication={@communication} target={@target} />
      <.not_violation_button communication={@communication} target={@target} />
      <.exempt_button communication={@communication} target={@target} />
      <.spam_button communication={@communication} target={@target} />
      <.exclude_sender_button
        :if={@show_exclude_sender}
        communication={@communication}
        target={@target}
      />
    </div>
    """
  end

  def exclude_sender_confirm(peer) do
    "Mark all calls and texts from #{peer} as not a violation, and auto-exclude this sender on future imports?"
  end

  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :active, :boolean, required: true
  attr :value, :string, required: true
  attr :comm_id, :integer, required: true
  attr :target, :any, default: nil
  attr :title, :string, default: nil

  defp status_button(assigns) do
    ~H"""
    <button
      type="button"
      id={@id}
      title={if @active, do: "Return this item to pending review", else: @title}
      phx-click="set_violation_status"
      phx-value-id={@comm_id}
      phx-value-status={if @active, do: "pending", else: @value}
      phx-target={@target}
      class={[
        "min-h-7 rounded-md px-2 text-xs font-medium whitespace-nowrap ring-1 ring-inset focus-visible:outline-indigo-600",
        !@active && @value == "violation" &&
          "bg-indigo-50 text-indigo-700 ring-indigo-200 hover:bg-indigo-100",
        (@active || @value != "violation") &&
          "bg-white text-slate-700 ring-slate-300 hover:bg-slate-50"
      ]}
    >
      {if @active, do: "Mark pending", else: @label}
    </button>
    """
  end

  def violation_badge(%{status: "violation"} = assigns) do
    ~H"""
    <span class="rounded bg-rose-100 px-2 py-0.5 text-xs font-semibold text-rose-800">Violation</span>
    """
  end

  def violation_badge(%{status: "excluded"} = assigns) do
    ~H"""
    <span class="rounded bg-zinc-200 px-2 py-0.5 text-xs font-semibold text-zinc-700">Excluded</span>
    """
  end

  def violation_badge(%{status: "exempt"} = assigns) do
    ~H"""
    <span class="rounded bg-sky-100 px-2 py-0.5 text-xs font-semibold text-sky-800">Exempt</span>
    """
  end

  def violation_badge(%{status: _status, spam: true} = assigns) do
    ~H"""
    <span class="rounded bg-fuchsia-100 px-2 py-0.5 text-xs font-semibold text-fuchsia-800">
      Spam
    </span>
    """
  end

  def violation_badge(assigns) do
    ~H"""
    <span class="rounded bg-amber-100 px-2 py-0.5 text-xs font-semibold text-amber-800">Pending</span>
    """
  end

  def format_timestamp(%NaiveDateTime{} = dt) do
    dt |> NaiveDateTime.truncate(:second) |> NaiveDateTime.to_string()
  end

  def format_timestamp(value), do: to_string(value)

  def inbox_date(%NaiveDateTime{} = dt) do
    Calendar.strftime(dt, "%b %-d")
  end

  def inbox_date(value), do: format_timestamp(value)

  def show_peer_number?(%{label: label, peer: peer}) when is_binary(label) and is_binary(peer) do
    label != peer and peer != "unknown"
  end

  def show_peer_number?(_), do: false

  attr :groups, :list, required: true
  attr :selected_peer, :string, default: nil
  attr :group_title_fn, :any, required: true
  attr :sort_by, :string, default: nil
  attr :sort_dir, :atom, default: :desc

  def inbox_thread_list(assigns) do
    ~H"""
    <div class="inbox-list" role="group" aria-label="Senders">
      <div class="inbox-list-header">
        <span>Senders ({length(@groups)})</span>
        <button
          type="button"
          id="sort-inbox-communications"
          phx-click="sort"
          phx-value-key="communications"
          class="table-sort-button"
          aria-label={"Sort by communication count, currently #{inbox_aria_sort(@sort_by, @sort_dir)}"}
        >
          Count
          <span :if={@sort_by == "communications"} aria-hidden="true">
            {if @sort_dir == :asc, do: "↑", else: "↓"}
          </span>
        </button>
      </div>
      <%= for group <- @groups do %>
        <button
          type="button"
          id={"inbox-thread-#{group.peer}"}
          aria-current={if @selected_peer == group.peer, do: "true"}
          aria-controls="inbox-detail"
          phx-click={JS.push("select_thread") |> JS.focus(to: "#inbox-detail-title")}
          phx-value-peer={group.peer}
          class={["inbox-thread", @selected_peer == group.peer && "inbox-thread-active"]}
        >
          <span class="inbox-thread-main">
            <span class="inbox-thread-title block">{@group_title_fn.(group)}</span>
            <span :if={show_peer_number?(group)} class="block text-[11px] leading-4 text-slate-500">
              {group.peer}
            </span>
            <span class="inbox-thread-preview">{preview_body(group.latest)}</span>
          </span>
          <span class="inbox-thread-meta">
            <span class="inbox-thread-date">{inbox_date(group.latest.timestamp)}</span>
            <span class="inbox-thread-count">
              {length(group.communications)}<span class="sr-only"> communications</span>
            </span>
            <span :if={Damages.count(group.communications) > 0} class="inbox-thread-damages block">
              {Damages.format(Damages.total(group.communications))}
            </span>
            <span class="mt-1 flex justify-end">
              <span class="sr-only">Latest status:</span>
              <.violation_badge status={group.latest.violation_status} spam={group.latest.spam} />
            </span>
          </span>
        </button>
      <% end %>
    </div>
    """
  end

  attr :group, :map, required: true
  attr :group_title_fn, :any, required: true
  attr :target, :any, default: nil

  def inbox_thread_detail(assigns) do
    messages = assigns.group.communications
    first_per_case = Enum.uniq_by(messages, & &1.case_id)
    # Grouping uses phone digits, which can combine different email addresses.
    peer = ExcludedSender.peer_key_for(assigns.group.latest)
    shared_peer? = peer != "" && Enum.all?(messages, &(ExcludedSender.peer_key_for(&1) == peer))

    assigns =
      assigns
      |> assign(:shared_peer?, shared_peer?)
      |> assign(:shared_case, if(length(first_per_case) == 1, do: assigns.group.latest.case))
      |> assign(:case_links, MapSet.new(first_per_case, & &1.id))
      |> assign(:violations, Damages.count(messages))

    ~H"""
    <section id="inbox-detail" class="inbox-detail" aria-labelledby="inbox-detail-title">
      <div class="inbox-detail-header">
        <div class="min-w-0">
          <h2
            id="inbox-detail-title"
            tabindex="-1"
            aria-live="polite"
            class="text-sm font-semibold text-slate-900"
          >
            {@group_title_fn.(@group)}
          </h2>
          <p class="text-xs text-slate-600">
            <span :if={show_peer_number?(@group)}>{@group.peer} · </span>
            {length(@group.communications)} {if length(@group.communications) == 1,
              do: "item",
              else: "items"}
            <span :if={@violations > 0}>· {Damages.format(@violations)} trial damages</span>
          </p>
          <.link
            :if={@shared_case}
            navigate={~p"/cases/#{@shared_case}"}
            class="text-xs font-medium text-indigo-700 hover:underline"
          >
            Case #{@shared_case.id} · {Case.display_name(@shared_case)}
          </.link>
        </div>
        <button
          type="button"
          phx-click={JS.focus(to: ".inbox-thread-active")}
          class="sr-only focus:not-sr-only focus:text-indigo-700"
        >
          Back to senders
        </button>
        <.exclude_sender_button
          :if={@shared_peer?}
          communication={@group.latest}
          target={@target}
        />
      </div>
      <div class="inbox-detail-body" id={"communications-inbox-#{@group.peer}"}>
        <%= for comm <- @group.communications do %>
          <article id={"comm-#{comm.id}"} class="inbox-message-card">
            <div class="inbox-message-meta">
              <div class="flex flex-wrap items-center gap-2 text-xs text-slate-600">
                <.violation_badge status={comm.violation_status} spam={comm.spam} />
                <span>
                  {format_timestamp(comm.timestamp)} · {comm.direction} {if comm.channel == "sms",
                    do: "text",
                    else: "call"}
                </span>
                <span :if={!@shared_peer?}>{ContactFilter.peer_for(comm)}</span>
                <span :if={Damages.violation?(comm)}>{Damages.format_row(comm)}</span>
              </div>
              <%= if !@shared_case && comm.case do %>
                <.link
                  :if={MapSet.member?(@case_links, comm.id)}
                  navigate={~p"/cases/#{comm.case}"}
                  class="text-xs font-medium text-indigo-700 hover:underline"
                >
                  Case #{comm.case.id} · {Case.display_name(comm.case)}
                </.link>
                <span :if={!MapSet.member?(@case_links, comm.id)} class="text-xs text-slate-600">
                  Case #{comm.case.id}
                </span>
              <% end %>
            </div>
            <p class="inbox-message-body mb-3">{full_body(comm)}</p>
            <.violation_controls
              communication={comm}
              target={@target}
              show_exclude_sender={!@shared_peer?}
            />
          </article>
        <% end %>
      </div>
    </section>
    """
  end

  attr :communications, :list, required: true
  attr :id_prefix, :string, required: true
  attr :class, :string, default: nil
  attr :compact, :boolean, default: false
  attr :target, :any, default: nil
  attr :sort_by, :string, default: nil
  attr :sort_dir, :atom, default: :desc
  attr :sortable, :boolean, default: true

  def communication_rows_table(assigns) do
    assigns =
      assigns
      |> assign(:damages_total, Damages.total(assigns.communications))
      |> assign(:peer_counts, CommunicationCount.peer_counts(assigns.communications))

    ~H"""
    <div class={[@class, @compact && "table-compact content-card"]}>
      <table id={"communications-#{@id_prefix}"} class="w-full table-fixed">
        <caption class="sr-only">Messages and calls with review actions</caption>
        <thead>
          <tr>
            <th class="md:w-1/4" aria-sort={@sortable && comms_aria_sort(@sort_by, @sort_dir)}>
              <%= if @sortable do %>
                <button
                  type="button"
                  id={"sort-#{@id_prefix}-communications"}
                  phx-click="sort"
                  phx-value-key="communications"
                  class="table-sort-button"
                >
                  Sender · Count
                  <span :if={@sort_by == "communications"} aria-hidden="true">
                    {if @sort_dir == :asc, do: "↑", else: "↓"}
                  </span>
                </button>
              <% else %>
                Sender · Count
              <% end %>
            </th>
            <th>Message or call</th>
            <th class="md:w-1/3">Review</th>
          </tr>
        </thead>
        <tbody>
          <%= for comm <- @communications do %>
            <tr id={"comm-#{comm.id}"}>
              <td class="[overflow-wrap:anywhere]">
                {ContactFilter.peer_for(comm)}
                <span class="badge-neutral">{Map.get(
                  @peer_counts,
                  CommunicationCount.peer_key(comm),
                  0
                )}</span>
                <.link
                  :if={match?(%Case{}, comm.case)}
                  navigate={~p"/cases/#{comm.case}"}
                  class="mt-1 block text-xs text-indigo-700 hover:underline"
                >
                  {Case.display_name(comm.case)}
                </.link>
              </td>
              <td>
                <p class="mb-1 text-xs text-slate-600">
                  {format_timestamp(comm.timestamp)} · {comm.direction} {comm.channel}
                </p>
                <p class="inbox-message-body">{full_body(comm)}</p>
              </td>
              <td>
                <div class="mb-2 flex flex-wrap items-center gap-2">
                  <.violation_badge status={comm.violation_status} spam={comm.spam} />
                  <span :if={Damages.violation?(comm)} class="text-xs">{Damages.format_row(comm)}</span>
                </div>
                <.violation_controls communication={comm} target={@target} />
              </td>
            </tr>
          <% end %>
        </tbody>
        <tfoot>
          <tr>
            <td colspan="3">{Damages.format(@damages_total)} trial damages for shown items</td>
          </tr>
        </tfoot>
      </table>
    </div>
    """
  end

  def preview_body(comm), do: truncate(full_body(comm), 90)

  def full_body(%{channel: "sms", body: body}) when is_binary(body) and body != "" do
    String.trim(body)
  end

  def full_body(%{channel: "call", duration_seconds: seconds}) do
    "Call (#{seconds}s)"
  end

  def full_body(_), do: "—"

  defp truncate(text, max) do
    if String.length(text) > max, do: String.slice(text, 0, max - 3) <> "...", else: text
  end

  defp inbox_aria_sort("communications", :asc), do: "ascending"
  defp inbox_aria_sort("communications", _dir), do: "descending"
  defp inbox_aria_sort(_sort_by, _dir), do: "none"

  defp comms_aria_sort(sort_by, sort_dir), do: inbox_aria_sort(sort_by, sort_dir)
end
