defmodule DncWatchdogWeb.CaseLive.FormComponent do
  use DncWatchdogWeb, :live_component

  alias DncWatchdog.Enforcement

  @impl true
  def render(assigns) do
    ~H"""
    <div>
      <.header>
        {@title}
        <:subtitle>
          {if @action == :new,
            do: "Start with a name. You can add an address, evidence and a letter on the case page.",
            else:
              "Edit the case record. Manage the mailing address under Defendant and drafts under Letter."}
        </:subtitle>
      </.header>

      <.simple_form
        for={@form}
        id="case-form"
        phx-target={@myself}
        phx-change="validate"
        phx-submit="save"
      >
        <.input field={@form[:company_name]} type="text" label="Defendant / company name" required />
        <.input field={@form[:notes]} type="textarea" label="Notes" rows="3" />
        <div class="grid gap-4 sm:grid-cols-2">
          <.input
            field={@form[:status]}
            type="select"
            label="Status"
            options={options(Enforcement.Case.statuses())}
          />
          <.input
            field={@form[:workflow_step]}
            type="select"
            label="Workflow step"
            options={options(Enforcement.Case.workflow_steps())}
          />
        </div>
        <details class="rounded-xl border border-slate-200 px-4 py-3">
          <summary class="cursor-pointer text-sm font-semibold text-slate-800">
            Settlement, relief and STOP date
          </summary>
          <div class="mt-3 grid gap-4 sm:grid-cols-2">
            <.input
              field={@form[:settlement_amount]}
              type="number"
              label="Settlement offer ($)"
              step="0.01"
            />
            <.input
              field={@form[:relief_amount_per_violation]}
              type="number"
              label="Relief per violation ($)"
              step="0.01"
            />
            <.input field={@form[:stop_contact_date]} type="date" label="Date you said STOP" />
          </div>
        </details>

        <details class="rounded-xl border border-slate-200 bg-slate-50 px-4 py-3">
          <summary class="cursor-pointer text-sm font-semibold text-slate-800">
            Override your profile on this case
          </summary>
          <p class="mt-2 text-xs text-slate-500">
            Leave blank to keep <.link navigate={~p"/settings"} class="text-brand hover:underline">your profile</.link>.
          </p>
          <div class="mt-3 space-y-4">
            <.input field={@form[:claimant_name]} type="text" label="Your name" />
            <.input field={@form[:claimant_address]} type="textarea" label="Your mailing address" />
            <.input field={@form[:claimant_phone]} type="text" label="Your phone" />
            <.input field={@form[:claimant_email]} type="email" label="Your email" />
            <.input field={@form[:dnc_registration_date]} type="date" label="DNC registration date" />
            <.input field={@form[:small_claims_county]} type="text" label="Small claims county" />
          </div>
        </details>
        <:actions>
          <.button phx-disable-with="Saving…">{if @action == :new,
            do: "Create case",
            else: "Save changes"}</.button>
          <.link patch={@patch} class="btn-quiet">Cancel</.link>
        </:actions>
      </.simple_form>
    </div>
    """
  end

  defp options(values), do: Enum.map(values, &{Phoenix.Naming.humanize(&1), &1})

  @impl true
  def update(%{case: case} = assigns, socket) do
    {:ok,
     socket
     |> assign(assigns)
     |> assign_new(:form, fn ->
       to_form(Enforcement.change_case(case))
     end)}
  end

  @impl true
  def handle_event("validate", %{"case" => case_params}, socket) do
    changeset = Enforcement.change_case(socket.assigns.case, case_params)
    {:noreply, assign(socket, form: to_form(changeset, action: :validate))}
  end

  def handle_event("save", %{"case" => case_params}, socket) do
    save_case(socket, socket.assigns.action, case_params)
  end

  defp save_case(socket, :edit, case_params) do
    case Enforcement.update_case(socket.assigns.case, case_params) do
      {:ok, case} ->
        notify_parent({:saved, case})

        {:noreply,
         socket
         |> put_flash(:info, "Case updated successfully")
         |> push_patch(to: socket.assigns.patch)}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, form: to_form(changeset))}
    end
  end

  defp save_case(socket, :new, case_params) do
    case Enforcement.create_case(case_params) do
      {:ok, case} ->
        {:noreply,
         socket
         |> put_flash(:info, "Case created successfully")
         |> push_navigate(to: ~p"/cases/#{case}")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, form: to_form(changeset))}
    end
  end

  defp notify_parent(msg), do: send(self(), {__MODULE__, msg})
end
