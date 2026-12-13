defmodule DncWatchdogWeb.PageController do
  use DncWatchdogWeb, :controller

  alias DncWatchdog.Enforcement

  def home(conn, _params) do
    render(conn, :home,
      page_title: "Dashboard",
      pending: Enforcement.count_communications(pending_only: true, hide_contacts: true),
      phases: Enforcement.case_phase_counts(),
      recent_cases: Enforcement.recent_active_cases(),
      first_sync?: is_nil(Enforcement.LocalSync.get_state().last_synced_at)
    )
  end
end
