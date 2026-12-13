defmodule DncWatchdogWeb.CaseLive.Show do
  use DncWatchdogWeb, :live_view

  require Logger

  alias DncWatchdog.Enforcement
  alias DncWatchdog.Enforcement.Case
  alias DncWatchdog.Enforcement.ClaimantProfile
  alias DncWatchdog.Enforcement.Workflow
  alias DncWatchdog.Enforcement.Damages
  alias DncWatchdog.Enforcement.EvidenceStorage
  alias DncWatchdog.Enforcement.FilingLimits
  alias DncWatchdog.Enforcement.UspsTracking
  alias DncWatchdog.Enforcement.UspsBrowserHelper
  alias DncWatchdog.Enforcement.EfilePayload
  alias DncWatchdogWeb.MailTrackingComponents

  @helper_timeout_ms :timer.seconds(120)
  @sections [
    {"overview", "Overview"},
    {"messages", "Messages"},
    {"defendant", "Defendant"},
    {"evidence", "Evidence"},
    {"letter", "Letter"},
    {"mail", "Mail"},
    {"filing", "Court filing"}
  ]
  @requirement_sections %{
    violations: "messages",
    address: "defendant",
    evidence: "evidence",
    letter: "letter",
    venue: "filing",
    filing_draft: "filing",
    filing_record: "filing"
  }

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:sections, @sections)
     |> assign(:violations_only, false)
     |> assign(:hide_excluded, true)
     |> assign(:hide_contacts, true)
     |> assign(:usps_tracking_configured, Enforcement.usps_tracking_configured?())
     |> assign(:usps_helper_available, false)
     |> assign(:usps_helper_checked, false)
     |> assign(:usps_helper_timer, nil)
     |> assign(:mail_tracking_refreshing, false)
     |> assign(:mail_tracking_progress, nil)
     |> assign(:link_case_query, "")
     |> assign(:link_case_results, [])
     |> assign(:min_comms, nil)
     |> assign(:sort_by, nil)
     |> assign(:sort_dir, :desc)
     |> allow_upload(:evidence,
       accept: ~w(.jpg .jpeg .png .gif .webp .heic .pdf),
       max_entries: 5,
       max_file_size: 10_000_000
     )}
  end

  @impl true
  def handle_params(%{"id" => id} = params, _, socket) do
    section =
      if List.keymember?(@sections, params["section"], 0), do: params["section"], else: "overview"

    socket =
      if socket.assigns[:case] && to_string(socket.assigns.case.id) == id do
        socket
      else
        socket |> assign(:letter_edit, nil) |> load_case(id)
      end

    {:noreply,
     assign(socket, section: section, page_title: page_title(socket.assigns.live_action))}
  end

  @impl true
  def handle_event("apply_filters", %{"filters" => filters}, socket) do
    {:noreply,
     socket
     |> assign(
       :violations_only,
       DncWatchdogWeb.FilterParams.filter_checked?(filters, "violations_only")
     )
     |> assign(
       :hide_excluded,
       !DncWatchdogWeb.FilterParams.filter_checked?(filters, "include_excluded")
     )
     |> assign(
       :hide_contacts,
       !DncWatchdogWeb.FilterParams.filter_checked?(filters, "include_contacts")
     )
     |> assign(:min_comms, DncWatchdogWeb.FilterParams.parse_min_comms(filters))
     |> reload_communications()}
  end

  def handle_event("sort", %{"key" => key}, socket) do
    {sort_by, sort_dir} =
      DncWatchdogWeb.FilterParams.next_sort(
        socket.assigns.sort_by,
        socket.assigns.sort_dir,
        key
      )

    {:noreply,
     socket
     |> assign(:sort_by, sort_by)
     |> assign(:sort_dir, sort_dir)
     |> reload_communications()}
  end

  def handle_event("set_violation_status", %{"id" => id, "status" => status}, socket) do
    communication = Enforcement.get_communication!(id)

    case Enforcement.set_communication_violation_status(communication, status) do
      {:ok, _} ->
        {:noreply,
         socket
         |> reload_review()
         |> put_flash(:info, "Updated violation status")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not update violation status")}
    end
  end

  def handle_event("set_spam", %{"id" => id, "spam" => spam}, socket) do
    communication = Enforcement.get_communication!(id)

    case Enforcement.set_communication_spam(communication, spam in ["true", true]) do
      {:ok, _} -> {:noreply, reload_communications(socket)}
      {:error, _} -> {:noreply, put_flash(socket, :error, "Could not update spam status")}
    end
  end

  def handle_event("exclude_sender", %{"id" => id}, socket) do
    communication = Enforcement.get_communication!(id)
    peer = DncWatchdog.Enforcement.ContactFilter.peer_for(communication)

    case Enforcement.exclude_all_from_peer_for_communication(communication) do
      {:ok, count} ->
        {:noreply,
         socket
         |> reload_review()
         |> put_flash(
           :info,
           "Marked #{count} communication(s) from #{peer} as not a violation; sender saved for future imports"
         )}

      {:error, :empty_peer} ->
        {:noreply, put_flash(socket, :error, "No sender number on this row")}

      {:error, :invalid_peer} ->
        {:noreply, put_flash(socket, :error, "Could not identify sender")}
    end
  end

  def handle_event("search_linkable_cases", params, socket) do
    query = link_case_search_query(params)
    results = Enforcement.search_linkable_cases(socket.assigns.case, query)

    {:noreply,
     socket
     |> assign(:link_case_query, query)
     |> assign(:link_case_results, results)}
  end

  def handle_event("clear_link_case_search", _, socket) do
    {:noreply, assign_link_case_search(socket, "", [])}
  end

  def handle_event("link_case", %{"id" => source_id}, socket) do
    source = Enforcement.get_case!(String.to_integer(source_id))

    case Enforcement.link_cases(socket.assigns.case, source) do
      {:ok, _} ->
        {:noreply,
         socket
         |> load_case(socket.assigns.case.id)
         |> assign_link_case_search("", [])
         |> put_flash(
           :info,
           "Linked with #{DncWatchdog.Enforcement.Case.display_name(source)} (case #{source.id})"
         )}

      {:error, :same_case} ->
        {:noreply, put_flash(socket, :error, "Cannot link a case to itself")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not link cases")}
    end
  end

  def handle_event("unlink_case", %{"id" => id}, socket) do
    linked = Enforcement.get_case!(String.to_integer(id))

    case Enforcement.unlink_case(linked) do
      {:ok, _} ->
        {:noreply,
         socket
         |> load_case(socket.assigns.case.id)
         |> put_flash(:info, "Case unlinked")}

      _ ->
        {:noreply, put_flash(socket, :error, "Could not unlink case")}
    end
  end

  def handle_event("merge_case", %{"id" => id}, socket) do
    source_id = String.to_integer(id)

    case Enforcement.merge_case_into(socket.assigns.case, source_id) do
      {:ok, updated_case} ->
        {:noreply,
         socket
         |> load_case(updated_case.id)
         |> put_flash(:info, "Merged case #{source_id} into this case")}

      {:error, :same_case} ->
        {:noreply, put_flash(socket, :error, "Cannot merge a case into itself")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not merge case")}
    end
  end

  def handle_event("edit_letter_draft", %{"letter_draft" => %{"body" => body}}, socket) do
    edit = if body != (socket.assigns.case.letter_draft || ""), do: body
    {:noreply, assign(socket, :letter_edit, edit)}
  end

  def handle_event("generate_letter", _, socket) do
    previous_step = socket.assigns.case.workflow_step

    case Enforcement.generate_letter_draft(socket.assigns.case) do
      {:ok, case} ->
        {:noreply,
         socket
         |> assign(:case, case)
         |> assign(:letter_edit, nil)
         |> assign(:requirements, Enforcement.workflow_requirements(case))
         |> put_flash(:info, letter_draft_flash(previous_step, case, :generated))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not generate letter draft")}
    end
  end

  def handle_event("save_letter_draft", %{"letter_draft" => %{"body" => body}}, socket) do
    previous_step = socket.assigns.case.workflow_step

    case Enforcement.save_letter_draft(socket.assigns.case, body) do
      {:ok, updated_case} ->
        {:noreply,
         socket
         |> assign(:case, updated_case)
         |> assign(:letter_edit, nil)
         |> assign(:requirements, Enforcement.workflow_requirements(updated_case))
         |> put_flash(:info, letter_draft_flash(previous_step, updated_case, :saved))}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, "Could not save letter draft")}
    end
  end

  def handle_event("generate_court_filing", _, socket) do
    case Enforcement.generate_court_filing_draft(socket.assigns.case) do
      {:ok, case} ->
        {:noreply,
         socket
         |> load_case(case.id)
         |> put_flash(:info, "Small-claims filing draft generated")}

      {:error, :no_violations} ->
        {:noreply,
         put_flash(socket, :error, "Mark at least one violation before generating a filing draft")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not generate court filing draft")}
    end
  end

  def handle_event("generate_civil_complaint", _, socket) do
    case Enforcement.generate_civil_complaint_draft(socket.assigns.case) do
      {:ok, case} ->
        {:noreply,
         socket
         |> load_case(case.id)
         |> put_flash(:info, "Civil complaint draft generated")}

      {:error, :no_violations} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Mark at least one violation before generating a civil complaint"
         )}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not generate civil complaint draft")}
    end
  end

  def handle_event("save_court_filing", %{"court_filing" => params}, socket) do
    attrs = court_filing_params(params)

    case Enforcement.record_court_filing(socket.assigns.case, attrs) do
      {:ok, updated_case} ->
        {:noreply,
         socket
         |> load_case(updated_case.id)
         |> put_flash(:info, "Court filing recorded")}

      {:error, changeset} ->
        message =
          changeset.errors
          |> Enum.map(fn {field, {msg, _}} -> "#{field} #{msg}" end)
          |> Enum.join(", ")

        {:noreply,
         put_flash(
           socket,
           :error,
           if(message == "", do: "Could not save court filing", else: message)
         )}
    end
  end

  def handle_event("advance_workflow", _, socket) do
    case Enforcement.advance_case_workflow(socket.assigns.case) do
      {:ok, updated_case} ->
        {:noreply,
         socket
         |> load_case(updated_case.id)
         |> put_flash(
           :info,
           "Workflow moved to #{Phoenix.Naming.humanize(updated_case.workflow_step)}."
         )}

      {:error, messages} when is_list(messages) ->
        {:noreply, put_flash(socket, :error, Enum.join(messages, " "))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not advance workflow")}
    end
  end

  def handle_event("mark_settled", _, socket) do
    case Enforcement.settle_case(socket.assigns.case) do
      {:ok, updated_case} ->
        {:noreply,
         socket
         |> load_case(updated_case.id)
         |> put_flash(:info, "Case marked as settled")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not mark case as settled")}
    end
  end

  def handle_event("validate_evidence", _params, socket), do: {:noreply, socket}

  def handle_event("cancel_evidence", %{"ref" => ref}, socket) do
    {:noreply, cancel_upload(socket, :evidence, ref)}
  end

  def handle_event("upload_evidence", _params, socket) do
    case_id = socket.assigns.case.id

    uploaded =
      consume_uploaded_entries(socket, :evidence, fn %{path: path}, entry ->
        binary = File.read!(path)

        attachment =
          Enforcement.store_evidence_upload!(
            case_id,
            entry.client_name,
            binary,
            entry.client_type
          )

        {:ok, attachment}
      end)

    {:noreply,
     socket
     |> assign(:attachments, Enforcement.list_case_attachments(case_id))
     |> assign(:requirements, Enforcement.workflow_requirements(socket.assigns.case))
     |> put_flash(:info, "Uploaded #{length(uploaded)} file(s)")}
  end

  def handle_event("delete_attachment", %{"id" => id}, socket) do
    attachment = Enforcement.get_evidence_attachment!(id)
    {:ok, _} = Enforcement.delete_evidence_attachment(attachment)

    {:noreply,
     socket
     |> assign(:attachments, Enforcement.list_case_attachments(socket.assigns.case.id))
     |> assign(:requirements, Enforcement.workflow_requirements(socket.assigns.case))
     |> put_flash(:info, "Attachment removed")}
  end

  def handle_event(
        "save_mail_tracking",
        %{"mail_tracking" => %{"tracking_number" => number}},
        socket
      ) do
    case Enforcement.save_mail_tracking_number(socket.assigns.case, number) do
      {:ok, updated_case} ->
        {:noreply,
         socket
         |> assign(:case, updated_case)
         |> put_flash(:info, mail_tracking_saved_message(updated_case))}

      {:error, changeset} ->
        message =
          changeset.errors
          |> Enum.map(fn {field, {msg, _}} -> "#{field} #{msg}" end)
          |> Enum.join(", ")

        {:noreply,
         put_flash(
           socket,
           :error,
           if(message == "", do: "Could not save tracking number", else: message)
         )}
    end
  end

  def handle_event("refresh_mail_tracking", _, socket) do
    start_browser_helper_refresh(socket)
  end

  def handle_event("refresh_mail_tracking_headless", _, socket) do
    start_headless_refresh(socket)
  end

  def handle_event("usps_helper_status", params, socket) do
    available = params["available"] in [true, "true"]

    {:noreply,
     socket
     |> assign(:usps_helper_available, available)
     |> assign(:usps_helper_checked, true)}
  end

  def handle_event("open_safari_helper", _, socket) do
    case Enforcement.open_safari_helper() do
      {:ok, message} -> {:noreply, put_flash(socket, :info, message)}
      {:error, message} -> {:noreply, put_flash(socket, :error, message)}
    end
  end

  def handle_event("open_efile_helper", _, socket) do
    {:noreply,
     socket
     |> push_event("open_efile_helper", %{
       case_id: socket.assigns.case.id,
       portal_url: EfilePayload.portal_url()
     })
     |> put_flash(
       :info,
       if(socket.assigns.usps_helper_available,
         do:
           "Opening eFileCA. Sign in with your Tyler account if needed; the helper fills through review and will not submit.",
         else:
           "Opened eFileCA. Enable the Safari or Chrome helper in Settings, then reload this page to autofill."
       )
     )}
  end

  def handle_event("efile_helper_error", %{"message" => message}, socket) do
    Logger.warning("eFileCA helper failed: #{message}")

    {:noreply,
     put_flash(
       socket,
       :error,
       "Browser helper could not fill eFileCA: #{message}. Fill the wizard yourself, or reload the helper on Settings."
     )}
  end

  def handle_event("dismiss_mail_tracking_progress", _, socket) do
    {:noreply, assign(socket, :mail_tracking_progress, nil)}
  end

  @impl true
  def handle_async(:mail_tracking_refresh, {:ok, {:ok, updated_case}}, socket) do
    previous_step = socket.assigns[:mail_tracking_previous_step]

    {:noreply,
     socket
     |> assign(:mail_tracking_refreshing, false)
     |> assign(:mail_tracking_previous_step, nil)
     |> load_case(updated_case.id)
     |> finish_mail_tracking_progress(
       :ok,
       tracking_updated_message(previous_step, updated_case)
     )}
  end

  def handle_async(:mail_tracking_refresh, {:ok, {:error, reason}}, socket) do
    {:noreply,
     socket
     |> assign(:mail_tracking_refreshing, false)
     |> assign(:mail_tracking_previous_step, nil)
     |> finish_mail_tracking_progress(:error, UspsTracking.error_message(reason))}
  end

  def handle_async(:mail_tracking_refresh, {:exit, reason}, socket) do
    {:noreply,
     socket
     |> assign(:mail_tracking_refreshing, false)
     |> assign(:mail_tracking_previous_step, nil)
     |> finish_mail_tracking_progress(
       :error,
       "Tracking lookup timed out or failed: #{inspect(reason)}. Try again or use View on USPS.com."
     )}
  end

  def handle_async(:mail_tracking_refresh, _result, socket) do
    {:noreply,
     socket
     |> assign(:mail_tracking_refreshing, false)
     |> assign(:mail_tracking_previous_step, nil)
     |> finish_mail_tracking_progress(:error, "Could not refresh tracking status")}
  end

  attr :label, :string, required: true
  attr :event, :string, required: true
  attr :pdf, :string, required: true
  attr :draft, :string, required: true
  attr :recommended, :boolean, required: true
  attr :enabled, :boolean, required: true

  defp filing_draft(assigns) do
    ~H"""
    <div class={[
      "min-w-0 rounded-lg border p-3",
      if(@recommended, do: "border-indigo-200 bg-indigo-50", else: "border-slate-200")
    ]}>
      <div class="flex flex-wrap items-center gap-2">
        <h3 class="text-sm font-semibold">{@label}</h3>
        <span :if={@recommended} class="badge-success">Recommended</span>
      </div>
      <div class="mt-3 flex flex-wrap gap-2">
        <.button
          phx-click={@event}
          phx-disable-with="Generating…"
          aria-label={"Generate #{String.downcase(@label)}"}
          class={if @recommended, do: "btn-primary", else: "btn-secondary"}
          disabled={!@enabled}
          data-confirm={@draft not in [nil, ""] && "Replace the saved draft?"}
        >
          {if @draft in [nil, ""], do: "Generate draft", else: "Regenerate draft"}
        </.button>
        <.link
          :if={@draft not in [nil, ""]}
          href={@pdf}
          class="btn-secondary"
          aria-label={"Download #{@label} PDF with exhibits"}
        >
          PDF with exhibits
        </.link>
      </div>
      <details :if={@draft not in [nil, ""]} class="mt-3">
        <summary class="cursor-pointer text-sm font-medium">Preview draft</summary>
        <pre class="mt-2 max-h-96 overflow-auto whitespace-pre-wrap break-words rounded-lg bg-white p-3 text-xs">{@draft}</pre>
      </details>
    </div>
    """
  end

  attr :available, :boolean, required: true
  attr :checked, :boolean, required: true

  # Safari drops its extension after rebuilds and some restarts, so offer the
  # fix where the missing helper is noticed instead of only on Settings.
  defp helper_status(assigns) do
    ~H"""
    <p :if={@available} class="mt-1 text-sm font-medium text-emerald-700">
      Browser helper connected
    </p>
    <div
      :if={@checked and not @available}
      class="mt-2 flex flex-wrap items-center gap-2 text-sm text-amber-700"
    >
      <span class="font-medium">Browser helper not detected.</span>
      <button
        type="button"
        phx-click="open_safari_helper"
        class="rounded-md border border-amber-300 bg-amber-50 px-2 py-1 font-medium hover:bg-amber-100"
      >
        Reinstall Safari helper
      </button>
      <.link navigate={~p"/settings#chrome-helper"} class="underline">Chrome setup</.link>
    </div>
    """
  end

  defp refresh_mail_tracking_safely(case_id, parent) do
    on_step = fn step -> send(parent, {:usps_tracking_step, step}) end

    case_id
    |> Enforcement.get_case!()
    |> Enforcement.refresh_mail_tracking(on_step: on_step)
  rescue
    error ->
      Logger.error(
        "[CaseLive.Show] refresh_mail_tracking failed: #{Exception.format(:error, error, __STACKTRACE__)}"
      )

      {:error, {:lookup_failed, Exception.message(error)}}
  end

  defp start_browser_helper_refresh(socket) do
    cond do
      socket.assigns[:mail_tracking_refreshing] ->
        {:noreply, socket}

      socket.assigns.case.mail_tracking_number in [nil, ""] ->
        {:noreply, put_flash(socket, :error, "Save a tracking number first")}

      true ->
        case_record = socket.assigns.case
        number = case_record.mail_tracking_number
        url = UspsTracking.tracking_url(number)

        :ok = UspsBrowserHelper.register(number, case_record.id)

        progress =
          number
          |> MailTrackingComponents.new_progress(:browser_helper)
          |> MailTrackingComponents.apply_progress_step(%{
            id: :validate,
            status: :ok,
            detail: number
          })
          |> MailTrackingComponents.apply_progress_step(%{
            id: :open_browser,
            status: :ok,
            detail: url
          })
          |> MailTrackingComponents.apply_progress_step(%{
            id: :wait_helper,
            status: :running,
            detail: helper_wait_detail(socket.assigns.usps_helper_available)
          })

        {:noreply,
         socket
         |> cancel_usps_helper_timer()
         |> assign(:mail_tracking_refreshing, true)
         |> assign(:mail_tracking_previous_step, case_record.workflow_step)
         |> assign(:mail_tracking_progress, progress)
         |> push_event("open_usps_helper", %{url: url, tracking_number: number})
         |> schedule_helper_timeout(case_record.id)}
    end
  end

  defp start_headless_refresh(socket) do
    cond do
      socket.assigns[:mail_tracking_refreshing] ->
        {:noreply, socket}

      socket.assigns.case.mail_tracking_number in [nil, ""] ->
        {:noreply, put_flash(socket, :error, "Save a tracking number first")}

      true ->
        case_id = socket.assigns.case.id
        tracking_number = socket.assigns.case.mail_tracking_number
        parent = self()
        UspsBrowserHelper.cancel(tracking_number)

        {:noreply,
         socket
         |> cancel_usps_helper_timer()
         |> assign(:mail_tracking_refreshing, true)
         |> assign(:mail_tracking_previous_step, socket.assigns.case.workflow_step)
         |> assign(
           :mail_tracking_progress,
           MailTrackingComponents.new_progress(tracking_number, :chromic)
         )
         |> start_async(:mail_tracking_refresh, fn ->
           allow_repo_sandbox(parent)
           refresh_mail_tracking_safely(case_id, parent)
         end)}
    end
  end

  defp handle_helper_result(socket, result) do
    if socket.assigns.mail_tracking_refreshing do
      do_handle_helper_result(socket, result)
    else
      socket
    end
  end

  defp do_handle_helper_result(socket, {:ok, updated_case}) do
    previous_step = socket.assigns[:mail_tracking_previous_step]

    message = tracking_updated_message(previous_step, updated_case)

    socket
    |> cancel_usps_helper_timer()
    |> assign(:mail_tracking_refreshing, false)
    |> assign(:mail_tracking_previous_step, nil)
    |> load_case(updated_case.id)
    |> apply_helper_success_progress(updated_case, message)
  end

  defp do_handle_helper_result(socket, {:error, reason}) do
    message = UspsTracking.error_message(reason)
    parse_step = if match?(%Ecto.Changeset{}, reason), do: :save, else: :parse

    socket
    |> cancel_usps_helper_timer()
    |> assign(:mail_tracking_refreshing, false)
    |> assign(:mail_tracking_previous_step, nil)
    |> then(fn socket ->
      case socket.assigns[:mail_tracking_progress] do
        nil ->
          put_flash(socket, :error, message)

        progress ->
          progress =
            progress
            |> MailTrackingComponents.apply_progress_step(%{
              id: :wait_helper,
              status: :ok,
              detail: "Received page from browser helper"
            })
            |> MailTrackingComponents.apply_progress_step(%{
              id: parse_step,
              status: :error,
              detail: message
            })
            |> MailTrackingComponents.finish_progress(:error, message)

          assign(socket, :mail_tracking_progress, progress)
      end
    end)
  end

  defp do_handle_helper_result(socket, _result), do: socket

  defp apply_helper_success_progress(socket, updated_case, message) do
    case socket.assigns[:mail_tracking_progress] do
      nil ->
        put_flash(socket, :info, message)

      progress ->
        progress =
          progress
          |> MailTrackingComponents.apply_progress_step(%{
            id: :wait_helper,
            status: :ok,
            detail: "Received page from browser helper"
          })
          |> MailTrackingComponents.apply_progress_step(%{
            id: :parse,
            status: :ok,
            detail: updated_case.mail_tracking_summary
          })
          |> MailTrackingComponents.apply_progress_step(%{
            id: :save,
            status: :ok,
            detail: updated_case.mail_tracking_summary
          })
          |> MailTrackingComponents.finish_progress(:ok, message)

        assign(socket, :mail_tracking_progress, progress)
    end
  end

  defp subscribe_mail_tracking(socket, case_id) do
    topic = UspsBrowserHelper.topic(case_id)

    cond do
      not connected?(socket) ->
        socket

      socket.assigns[:mail_tracking_topic] == topic ->
        socket

      true ->
        if old = socket.assigns[:mail_tracking_topic] do
          Phoenix.PubSub.unsubscribe(DncWatchdog.PubSub, old)
        end

        Phoenix.PubSub.subscribe(DncWatchdog.PubSub, topic)
        assign(socket, :mail_tracking_topic, topic)
    end
  end

  defp schedule_helper_timeout(socket, case_id) do
    ref = Process.send_after(self(), {:usps_helper_timeout, case_id}, @helper_timeout_ms)
    assign(socket, :usps_helper_timer, ref)
  end

  defp cancel_usps_helper_timer(socket) do
    if ref = socket.assigns[:usps_helper_timer] do
      Process.cancel_timer(ref)
    end

    assign(socket, :usps_helper_timer, nil)
  end

  defp helper_wait_detail(true) do
    "Waiting for the browser helper to read the USPS tab"
  end

  defp helper_wait_detail(_false) do
    "Waiting for the browser helper. If nothing happens, install it from Settings."
  end

  defp allow_repo_sandbox(parent) do
    if sandbox_repo?() do
      Ecto.Adapters.SQL.Sandbox.allow(DncWatchdog.Repo, parent, self())
    end
  end

  defp sandbox_repo? do
    Application.get_env(:dnc_watchdog, DncWatchdog.Repo, [])
    |> Keyword.get(:pool) == Ecto.Adapters.SQL.Sandbox
  end

  defp finish_mail_tracking_progress(socket, result, message) do
    case socket.assigns[:mail_tracking_progress] do
      nil ->
        kind = if result == :ok, do: :info, else: :error
        put_flash(socket, kind, message)

      progress ->
        assign(
          socket,
          :mail_tracking_progress,
          MailTrackingComponents.finish_progress(progress, result, message)
        )
    end
  end

  @impl true
  def handle_info({:usps_tracking_step, step}, socket) do
    case socket.assigns[:mail_tracking_progress] do
      nil ->
        {:noreply, socket}

      progress ->
        {:noreply,
         assign(
           socket,
           :mail_tracking_progress,
           MailTrackingComponents.apply_progress_step(progress, step)
         )}
    end
  end

  def handle_info({:usps_helper_result, result}, socket) do
    {:noreply, handle_helper_result(socket, result)}
  end

  def handle_info({:usps_helper_timeout, case_id}, socket) do
    cond do
      socket.assigns.case.id != case_id ->
        {:noreply, socket}

      not socket.assigns.mail_tracking_refreshing ->
        {:noreply, socket}

      true ->
        number = socket.assigns.case.mail_tracking_number
        UspsBrowserHelper.cancel(number)

        {:noreply,
         socket
         |> assign(:usps_helper_timer, nil)
         |> assign(:mail_tracking_refreshing, false)
         |> assign(:mail_tracking_previous_step, nil)
         |> finish_mail_tracking_progress(:error, UspsTracking.error_message(:helper_timeout))}
    end
  end

  def handle_info({DncWatchdogWeb.CaseLive.FormComponent, {:saved, case}}, socket) do
    {:noreply, load_case(socket, case.id)}
  end

  def handle_info({:case_updated, case}, socket) do
    {:noreply,
     socket
     |> assign(:case, case)
     |> assign(:claimant, posted_claimant(case))
     |> assign(:requirements, Enforcement.workflow_requirements(case))}
  end

  def handle_info({:lookup_flash, kind, message}, socket) do
    {:noreply, put_flash(socket, kind, message)}
  end

  defp load_case(socket, id) do
    case_record = Enforcement.get_case!(id)

    socket
    |> subscribe_mail_tracking(case_record.id)
    |> assign(:case, case_record)
    |> assign(:claimant, posted_claimant(case_record))
    |> assign_new(:mail_tracking_refreshing, fn -> false end)
    |> assign_new(:mail_tracking_progress, fn -> nil end)
    |> assign(:court_filed_venues, Case.court_filed_venues())
    |> assign(:linked_cases, Enforcement.list_linked_cases(case_record))
    |> assign_link_case_search("", [])
    |> assign(:attachments, Enforcement.list_case_attachments(case_record.id))
    |> reload_review()
  end

  defp reload_review(socket) do
    case_record = socket.assigns.case

    socket
    |> assign(:filing_limits, Enforcement.assess_case_filing_limits(case_record))
    |> assign(:official_forms, Enforcement.official_filing_forms(case_record))
    |> assign(:requirements, Enforcement.workflow_requirements(case_record))
    |> reload_communications()
  end

  defp reload_communications(socket) do
    opts =
      [
        violations_only: socket.assigns.violations_only,
        hide_excluded: socket.assigns.hide_excluded,
        hide_contacts: socket.assigns.hide_contacts
      ]
      |> maybe_put_contact_set()

    communications =
      socket.assigns.case.id
      |> Enforcement.list_case_communications(opts)
      |> DncWatchdogWeb.CommunicationCount.apply_to_communications(
        socket.assigns.min_comms,
        socket.assigns.sort_by,
        socket.assigns.sort_dir
      )

    assign(socket, :communications, communications)
  end

  defp maybe_put_contact_set(opts) do
    if Keyword.get(opts, :hide_contacts, false) do
      Keyword.put(opts, :contact_set, DncWatchdog.Enforcement.ContactCache.get_set())
    else
      opts
    end
  end

  defp section_path(record, section, action \\ :show) do
    params = if section == "overview", do: [], else: [section: section]

    case action do
      :show -> ~p"/cases/#{record}?#{params}"
      :edit -> ~p"/cases/#{record}/show/edit?#{params}"
    end
  end

  defp requirement_section(key), do: Map.fetch!(@requirement_sections, key)

  attr :record, :map, required: true
  attr :requirements, :list, required: true
  attr :section, :string, required: true

  defp next_action(assigns) do
    step = Workflow.next_step(assigns.record.workflow_step)

    required =
      case step do
        "draft_review" -> [:violations, :address, :evidence]
        "ready_to_send" -> [:letter]
        "ready_to_file" -> [:filing_draft]
        "filed" -> [:filing_record]
        _ -> []
      end

    missing = Enum.find(assigns.requirements, &(&1.key in required and !&1.met))
    assigns = assign(assigns, step: step, missing: missing)

    ~H"""
    <%= cond do %>
      <% @missing && requirement_section(@missing.key) != @section -> %>
        <.link
          id="next-task"
          class="btn-primary"
          patch={section_path(@record, requirement_section(@missing.key))}
        >
          {task_label(@missing.key)}
        </.link>
      <% @missing -> %>
        <span class="text-sm text-slate-600">{task_label(@missing.key)} to continue</span>
      <% true -> %>
        <.button
          id="advance-workflow"
          phx-click="advance_workflow"
          phx-disable-with="Updating…"
          data-confirm={advance_confirmation(@step)}
        >
          {advance_label(@step)}
        </.button>
    <% end %>
    """
  end

  defp task_label(:violations), do: "Review messages"
  defp task_label(:address), do: "Add defendant address"
  defp task_label(:evidence), do: "Upload evidence"
  defp task_label(:letter), do: "Prepare letter"
  defp task_label(:filing_draft), do: "Prepare court draft"
  defp task_label(:filing_record), do: "Record court filing"

  defp advance_label("ready_to_send"), do: "Mark ready to send"
  defp advance_label("ready_to_file"), do: "Mark ready to file"
  defp advance_label("sent"), do: "Mark as sent"
  defp advance_label("delivered"), do: "Mark as delivered"
  defp advance_label("filed"), do: "Mark as filed"
  defp advance_label("archived"), do: "Archive case"
  defp advance_label(step), do: "Move to #{String.replace(step, "_", " ")}"

  defp advance_confirmation("sent"),
    do: "Confirm the letter has been sent. This only updates the case."

  defp advance_confirmation("delivered"), do: "Confirm the letter has been delivered."

  defp advance_confirmation("filed"),
    do: "Confirm you filed with the court. This only updates your records."

  defp advance_confirmation("archived"),
    do: "Archive this case? You can still find it under Archived."

  defp advance_confirmation(_step), do: nil

  defp evidence_error(:too_large), do: "Each file must be 10 MB or smaller."
  defp evidence_error(:too_many_files), do: "Choose no more than five files at once."
  defp evidence_error(:not_accepted), do: "Choose a supported image or PDF."
  defp evidence_error(_), do: "Upload failed. Remove this file and try again."

  defp assign_link_case_search(socket, query, results) do
    socket
    |> assign(:link_case_query, query)
    |> assign(:link_case_results, results)
  end

  defp link_case_search_query(params) when is_map(params) do
    params["query"] || params["value"] || ""
  end

  defp posted_claimant(case_record) do
    profile = Enforcement.get_claimant_profile()

    %{
      name: ClaimantProfile.resolve(:name, nil, case_record.claimant_name, profile),
      phone: ClaimantProfile.resolve(:phone, nil, case_record.claimant_phone, profile),
      email: ClaimantProfile.resolve(:email, nil, case_record.claimant_email, profile),
      address: ClaimantProfile.resolve(:address, nil, case_record.claimant_address, profile),
      dnc_registration_date:
        ClaimantProfile.resolve(
          :dnc_registration_date,
          nil,
          case_record.dnc_registration_date,
          profile
        ),
      county:
        ClaimantProfile.resolve(
          :small_claims_county,
          nil,
          case_record.small_claims_county,
          profile
        )
    }
  end

  defp page_title(:show), do: "Show Case"
  defp page_title(:edit), do: "Edit Case"

  defp mail_tracking_saved_message(%{mail_tracking_number: nil}), do: "Tracking number cleared"

  defp mail_tracking_saved_message(%{mail_tracking_number: number}) do
    "Tracking number saved: #{number}"
  end

  defp tracking_updated_message(previous_step, updated_case) do
    if updated_case.workflow_step == "delivered" and
         Workflow.before?(previous_step, "delivered") do
      "Letter delivered — workflow moved to delivered. #{updated_case.mail_tracking_summary}"
    else
      "Tracking updated: #{updated_case.mail_tracking_summary}"
    end
  end

  defp letter_draft_flash(previous_step, case, :generated) do
    if case.workflow_step == "draft_review" and Workflow.before?(previous_step, "draft_review") do
      "Letter draft generated. Workflow moved to draft review."
    else
      "Letter draft generated from violations and evidence"
    end
  end

  defp letter_draft_flash(previous_step, case, :saved) do
    if case.workflow_step == "draft_review" and Workflow.before?(previous_step, "draft_review") do
      "Letter draft saved. Workflow moved to draft review."
    else
      "Letter draft saved"
    end
  end

  def attachment_url(%{storage_path: path}), do: EvidenceStorage.public_url(path)
  def mail_tracking_url(number), do: Enforcement.mail_tracking_url(number)

  def format_money_decimal(%Decimal{} = amount) do
    "$#{amount |> Decimal.round(2) |> Decimal.to_string(:normal)}"
  end

  def format_money_decimal(_), do: "—"

  def court_filed_venue_label(venue), do: FilingLimits.venue_label(venue)

  def court_filed_amount_value(%Case{court_filed_amount: %Decimal{} = amount}) do
    amount |> Decimal.round(2) |> Decimal.to_string(:normal)
  end

  def court_filed_amount_value(_), do: ""

  defp court_filing_params(params) do
    %{
      court_filed_at: parse_date(params["filed_at"]),
      court_filed_venue: blank_to_nil(params["venue"]),
      court_filed_amount: parse_amount(params["amount"])
    }
  end

  defp parse_date(value) when value in [nil, ""], do: nil
  defp parse_date(value), do: Date.from_iso8601!(value)

  defp parse_amount(value) when value in [nil, ""], do: nil
  defp parse_amount(value), do: Decimal.new(value)

  defp blank_to_nil(value) when value in [nil, ""], do: nil
  defp blank_to_nil(value), do: value
end
