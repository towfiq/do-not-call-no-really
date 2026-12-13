defmodule DncWatchdogWeb.ExcludedSenderLiveTest do
  use DncWatchdogWeb.ConnCase

  import Phoenix.LiveViewTest
  import DncWatchdog.EnforcementFixtures

  alias DncWatchdog.Enforcement

  test "removing a sender leaves existing messages excluded", %{conn: conn} do
    message = communication_fixture(%{from_number: "8005550000", violation_status: "pending"})
    {:ok, 1} = Enforcement.exclude_all_from_peer("8005550000")

    {:ok, view, html} = live(conn, ~p"/excluded-senders")
    assert html =~ "8005550000"

    remove = element(view, "#excluded-senders button[phx-click=remove]", "Remove")
    assert render(remove) =~ "future imports? Existing messages stay excluded."
    render_click(remove)

    html = render(view)
    refute html =~ "8005550000"
    assert has_element?(view, "#flash-info", "Existing messages stay excluded")
    assert has_element?(view, ".empty-state", "No excluded senders yet")
    refute has_element?(view, "#excluded-min-comms-filter")
    refute Enforcement.excluded_sender?("8005550000")
    assert Enforcement.get_communication!(message.id).violation_status == "excluded"
  end

  test "clears a filter with no matches without losing the sort order", %{conn: conn} do
    {:ok, sender} = Enforcement.add_excluded_sender("sender@example.org")

    {:ok, view, _html} =
      live(conn, ~p"/excluded-senders?min_comms=2&sort=communications&dir=asc")

    assert has_element?(view, ".empty-state", "No senders match this filter")
    assert has_element?(view, "#excluded-min-comms-filter")
    refute has_element?(view, "#excluded-senders")

    view |> element("#reset-excluded-filter", "Clear filter") |> render_click()

    assert has_element?(view, "#sender-#{sender.id}", "sender@example.org")
    assert has_element?(view, "#sort-excluded-senders-communications", "Currently lowest first")
    refute has_element?(view, "#reset-excluded-filter")
    refute has_element?(view, ".empty-state")
  end

  test "links each sender to their messages including excluded rows", %{conn: conn} do
    communication_fixture(%{
      from_number: "8005550000",
      body: "excluded sender review token",
      violation_status: "pending"
    })

    {:ok, _} = Enforcement.exclude_all_from_peer("8005550000")

    {:ok, _view, html} = live(conn, ~p"/excluded-senders")
    assert html =~ "View messages"
    assert html =~ "Damages"
    assert html =~ "$1,500.00"
    assert html =~ "Total"
    assert html =~ ~s(href="/communications?)
    assert html =~ "q=8005550000"
    assert html =~ "include_excluded=true"
    assert html =~ "include_contacts=true"

    {:ok, _messages_view, messages_html} =
      live(
        conn,
        ~p"/communications?#{[q: "8005550000", peer: "8005550000", include_excluded: true, include_contacts: true]}"
      )

    assert messages_html =~ "excluded sender review token"
    assert messages_html =~ "8005550000"
  end

  test "sorts and filters excluded senders by communication count", %{conn: conn} do
    communication_fixture(%{
      from_number: "8005551001",
      violation_status: "excluded",
      body: "solo excluded"
    })

    {:ok, _} = Enforcement.add_excluded_sender("8005551001")

    for i <- 1..3 do
      communication_fixture(%{
        from_number: "8005551002",
        violation_status: "excluded",
        body: "repeat excluded #{i}"
      })
    end

    {:ok, _} = Enforcement.add_excluded_sender("8005551002")

    {:ok, view, html} = live(conn, ~p"/excluded-senders")
    assert html =~ "8005551001"
    assert html =~ "8005551002"
    assert html =~ "Communications"

    html =
      view
      |> form("#excluded-min-comms-filter", %{"min_comms" => "2"})
      |> render_change()

    refute html =~ "8005551001"
    assert html =~ "8005551002"
    assert has_element?(view, ".command-bar [role=status]", ~r/1 of\s+2 senders/)
    assert html =~ "Total for shown senders: 3"
    assert html =~ "$4,500.00"
    refute html =~ "$6,000.00"

    {:ok, view, _html} = live(conn, ~p"/excluded-senders")

    html =
      view
      |> element("#sort-excluded-senders-communications")
      |> render_click()

    {many_at, _} = :binary.match(html, "8005551002")
    {one_at, _} = :binary.match(html, "8005551001")
    assert many_at < one_at
  end
end
