defmodule DncWatchdogWeb.PageControllerTest do
  use DncWatchdogWeb.ConnCase
  import DncWatchdog.EnforcementFixtures

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    html = html_response(conn, 200)
    assert html =~ "Dashboard"
    assert html =~ "Sync from Mac"
    assert html =~ "No active cases"
    refute html =~ "Review pending"
  end

  test "review count excludes spam and case links respect active and violation scopes", %{
    conn: conn
  } do
    active = case_with_legal_entity_fixture(%{workflow_step: "sent"})
    archived = case_fixture(%{workflow_step: "archived", company_name: "Former defendant"})
    unmarked = case_fixture(%{company_name: "New defendant"})
    communication_fixture(%{case_id: active.id, violation_status: "violation"})
    communication_fixture(%{case_id: archived.id, violation_status: "violation"})
    communication_fixture(%{case_id: unmarked.id, violation_status: "pending"})
    communication_fixture(%{case_id: unmarked.id, violation_status: "pending", spam: true})
    html = conn |> get(~p"/") |> html_response(200)
    assert html =~ "1 item to review"
    assert html =~ "/communications?review=pending"
    assert html =~ "Equinox Roofing LLC"
    refute html =~ "Former defendant"
    refute html =~ "New defendant"

    doc = Floki.parse_document!(html)

    for phase <- ["sent", "archived"] do
      assert doc |> Floki.find("a[href='/cases?workflow=#{phase}']") |> Floki.text() =~ "1"
    end
  end
end
