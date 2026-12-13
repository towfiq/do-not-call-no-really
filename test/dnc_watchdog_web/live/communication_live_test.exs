defmodule DncWatchdogWeb.CommunicationLiveTest do
  use DncWatchdogWeb.ConnCase

  import Phoenix.LiveViewTest
  import DncWatchdog.EnforcementFixtures

  alias DncWatchdog.Enforcement
  alias DncWatchdog.Enforcement.ContactCache
  alias DncWatchdog.Enforcement.ContactFilter

  test "pending review filters spam, known contacts and reviewed items, then advances after triage",
       %{conn: conn} do
    original = :sys.get_state(ContactCache)
    on_exit(fn -> :sys.replace_state(ContactCache, fn _ -> original end) end)
    set = %{ContactFilter.empty_set() | phones: MapSet.new(["8005550123"])}
    :sys.replace_state(ContactCache, &%{&1 | set: set})

    text = communication_fixture(%{body: "waiting text"})

    call =
      communication_fixture(%{
        channel: "call",
        direction: "outgoing",
        to_number: text.from_number,
        duration_seconds: 45
      })

    communication_fixture(%{from_number: "8005550123", body: "known contact"})
    communication_fixture(%{spam: true, body: "spam message"})

    for status <- ~w(violation exempt excluded) do
      communication_fixture(%{violation_status: status, body: "already #{status}"})
    end

    {:ok, view, _html} = live(conn, ~p"/communications?review=pending")

    assert has_element?(view, "#review-pending[aria-current=page]")
    assert has_element?(view, "#communications-count", "2 shown of 7 total")
    assert has_element?(view, "#comm-#{text.id}", "waiting text")
    assert has_element?(view, "#comm-#{call.id}", "Call (45s)")
    refute has_element?(view, "#inbox-thread-8005550123")
    refute has_element?(view, "#display-filters", "Include spam")
    refute has_element?(view, "#display-filters", "Violations only")

    view |> element("#violation-#{text.id}") |> render_click()
    refute has_element?(view, "#comm-#{text.id}")
    assert has_element?(view, "#communications-count", "1 shown of 7 total")

    view |> element("#spam-#{call.id}") |> render_click()
    assert has_element?(view, "#communications-empty", "No pending items")

    view
    |> form("#display-filters", filters: %{include_contacts: "true"})
    |> render_change()

    assert has_element?(view, "#inbox-thread-8005550123", "known contact")
    assert has_element?(view, "#communications-count", "1 shown of 7 total")
  end

  test "immediate filters and queue changes preserve deep links and restore inbox options",
       %{conn: conn} do
    for n <- 1..2 do
      communication_fixture(%{body: "offer pending #{n}"})
      communication_fixture(%{body: "offer reviewed #{n}", violation_status: "violation"})
    end

    params = %{
      "review" => "pending",
      "workflow" => "triage",
      "q" => "offer",
      "include_contacts" => "true",
      "include_excluded" => "true",
      "violations_only" => "true",
      "peer" => "8001234567",
      "sort" => "communications",
      "dir" => "asc",
      "source" => "dashboard"
    }

    {:ok, view, _html} = live(conn, ~p"/communications?#{params}")

    assert has_element?(
             view,
             "#display-filters[phx-change=apply_filters][phx-submit=apply_filters]"
           )

    view
    |> form("#display-filters", filters: %{group_by_sender: "false", min_comms: "2"})
    |> render_change()

    expected = Map.merge(params, %{"group_by_sender" => "false", "min_comms" => "2"})
    assert patch_query(view) == expected
    assert has_element?(view, "#communications-flat", "offer pending")
    refute has_element?(view, "#communications-flat", "offer reviewed")

    view |> element("#review-all") |> render_click()
    assert patch_query(view) == Map.delete(expected, "review")
    refute has_element?(view, "#communications-flat", "offer pending")
    assert has_element?(view, "#communications-flat", "offer reviewed")

    view |> element("#reset-communications") |> render_click()
    assert_patch(view, ~p"/communications")
    assert has_element?(view, "#inbox-detail", "offer pending")
    assert has_element?(view, "#inbox-detail", "offer reviewed")
    refute has_element?(view, "#reset-communications")
  end

  test "clearing a search retains pending review, and returning to Inbox lets you reopen an item",
       %{conn: conn} do
    comm = communication_fixture(%{body: "original", violation_status: "violation"})
    communication_fixture(%{body: "waiting"})
    {:ok, view, _html} = live(conn, ~p"/communications?review=pending&q=missing")

    assert has_element?(view, "#communications-empty", "No matches")
    view |> element("#clear-communications-search") |> render_click()
    assert_patch(view, ~p"/communications?review=pending")
    assert has_element?(view, "#inbox-detail", "waiting")
    refute has_element?(view, "#comm-#{comm.id}")

    view |> element("#review-all") |> render_click()
    assert_patch(view, ~p"/communications")
    view |> element("#violation-#{comm.id}", "Mark pending") |> render_click()
    assert Enforcement.get_communication!(comm.id).violation_status == "pending"

    view |> element("#review-pending") |> render_click()
    assert has_element?(view, "#comm-#{comm.id}", "original")
  end

  test "selecting, searching and sorting keep the active sender and review queue", %{conn: conn} do
    communication_fixture(%{from_number: "8005550100", body: "offer one"})
    second = communication_fixture(%{from_number: "8005550101", body: "offer two"})

    {:ok, view, _html} = live(conn, ~p"/communications?review=pending&peer=8005550100")

    view |> element("#inbox-thread-8005550101") |> render_click()
    assert patch_query(view) == %{"review" => "pending", "peer" => "8005550101"}
    assert has_element?(view, "#inbox-thread-8005550101[aria-current=true]")
    assert has_element?(view, "#inbox-detail #comm-#{second.id}")

    view |> form("#communications-search", q: "offer") |> render_change()
    params = %{"q" => "offer", "review" => "pending", "peer" => "8005550101"}
    assert patch_query(view) == params

    view |> element("#sort-inbox-communications") |> render_click()
    assert patch_query(view) == Map.put(params, "sort", "communications")
    assert has_element?(view, "#inbox-detail #comm-#{second.id}")
  end

  test "a thread has one confirmed sender action and one link per shared case", %{conn: conn} do
    linked = case_fixture()
    first = communication_fixture(%{case_id: linked.id, body: "first"})
    second = communication_fixture(%{case_id: linked.id, body: "second"})

    {:ok, view, html} = live(conn, ~p"/communications")
    doc = Floki.parse_document!(html)

    assert [_] = Floki.find(doc, "#inbox-detail [phx-click=exclude_sender][data-confirm]")
    assert [_] = Floki.find(doc, "#inbox-detail a[href='/cases/#{linked.id}']")
    refute has_element?(view, ".inbox-message-card [phx-click=exclude_sender]")

    for comm <- [first, second] do
      assert has_element?(view, "#comm-#{comm.id} #spam-#{comm.id}")
      assert has_element?(view, "#comm-#{comm.id} #violation-#{comm.id}")
    end
  end

  test "distinct email peers in a single thread keep separate, clearly scoped exclusions",
       %{conn: conn} do
    first = communication_fixture(%{from_number: "first@example.com"})
    second = communication_fixture(%{from_number: "second@example.com"})
    {:ok, view, _html} = live(conn, ~p"/communications")

    refute has_element?(view, ".inbox-detail-header [phx-click=exclude_sender]")

    for comm <- [first, second] do
      assert has_element?(view, "#comm-#{comm.id}", comm.from_number)
      assert has_element?(view, "#comm-#{comm.id} #exclude-sender-#{comm.id}")
      assert has_element?(view, "#comm-#{comm.id} a[href='/cases/#{comm.case_id}']")
    end
  end

  test "sync is available on first use and diagnostics require an explicit number", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/communications")
    assert has_element?(view, "#communications-empty", "No messages or calls yet")
    assert has_element?(view, "#sync-lookback-form button", "Sync from Mac")
    assert has_element?(view, "details #probe-call-history button", "Probe Call History")

    view |> form("#probe-call-history", phone: "  ") |> render_submit()
    assert render(view) =~ "Enter a phone number"
  end

  test "grouped view titles sender peer not linked case name", %{conn: conn} do
    case = case_fixture(%{company_name: "Caller 4159719595"})

    communication_fixture(%{
      case_id: case.id,
      from_number: "639283296146",
      direction: "incoming",
      body: "DMV spam test",
      violation_status: "pending"
    })

    {:ok, view, html} = live(conn, ~p"/communications")

    assert html =~ "639283296146"
    assert html =~ "Caller 4159719595"
    refute has_element?(view, "#inbox-detail-title", "Caller 4159719595")
  end

  test "inbox titles a sender with the synced contact name", %{conn: conn} do
    case = case_fixture(%{company_name: "Spam DNC Caller Inc"})

    communication_fixture(%{
      case_id: case.id,
      from_number: "8005551212",
      direction: "incoming",
      body: "named contact sync",
      violation_status: "pending"
    })

    {:ok, view, html} = live(conn, ~p"/communications")

    assert has_element?(view, "#inbox-detail-title", "Spam DNC Caller Inc")
    assert html =~ "8005551212"
    assert html =~ "named contact sync"
  end

  test "shows legal entity name for linked case", %{conn: conn} do
    case =
      case_with_legal_entity_fixture(%{
        company_name: "Caller 9254996086"
      })

    communication_fixture(%{
      case_id: case.id,
      body: "legal entity display test",
      violation_status: "violation"
    })

    {:ok, _view, html} = live(conn, ~p"/communications")

    assert html =~ "Equinox Roofing LLC"
    assert html =~ "legal entity display test"
    assert html =~ "$1,500.00"
    assert html =~ "trial damages"
  end

  test "lists imported communications with message body", %{conn: conn} do
    communication_fixture(%{body: "Hello from import test", violation_status: "violation"})

    {:ok, _view, html} = live(conn, ~p"/communications")

    assert html =~ "Messages"
    assert html =~ "Hello from import test"
    assert html =~ "Group by sender"
    assert html =~ "Include spam"
    assert html =~ "Include excluded"
    assert html =~ "Include known contacts"
    assert html =~ "Apply filters"
    assert html =~ "Sync from Mac"
    assert html =~ "Since last sync"
    assert html =~ "Last 30 days"
    assert html =~ "Last sync: Never synced"
  end

  test "sync lookback selection is retained for sync_local", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/communications")

    html =
      view
      |> form("#sync-lookback-form", %{
        "lookback_days" => "30",
        "include_contacts" => "true"
      })
      |> render_change()

    assert html =~ ~s(value="30")
    assert html =~ "Include contacts"
  end

  test "sync_local submit reads include_contacts from the form", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/communications")

    # Submit without a prior change event — options must come from the form payload.
    view
    |> form("#sync-lookback-form", %{
      "lookback_days" => "7",
      "include_contacts" => "true"
    })
    |> render_submit()

    assigns = :sys.get_state(view.pid).socket.assigns
    assert assigns.sync_lookback_days == 7
    assert assigns.sync_include_contacts
  end

  test "mark spam and hide spam filter work independently of excluded sender", %{conn: conn} do
    spam_target = communication_fixture(%{from_number: "8001112222", body: "mark me"})
    communication_fixture(%{from_number: "8003334444", body: "keep me"})

    {:ok, view, _html} = live(conn, ~p"/communications")

    view
    |> element("#spam-#{spam_target.id}")
    |> render_click()

    html = render(view)
    assert html =~ "Marked as spam"
    assert html =~ "Unspam"
    assert html =~ "Spam"

    html =
      view
      |> form("#display-filters", %{
        "filters" => %{
          "violations_only" => "false",
          "include_excluded" => "false",
          "group_by_sender" => "true",
          "include_spam" => "false"
        }
      })
      |> render_submit()

    refute html =~ "mark me"
    assert html =~ "keep me"
  end

  test "group by sender filter shows sender sections", %{conn: conn} do
    communication_fixture(%{
      from_number: "8001112222",
      body: "spam one",
      violation_status: "violation"
    })

    communication_fixture(%{
      from_number: "8001112222",
      body: "spam two",
      violation_status: "violation"
    })

    communication_fixture(%{
      from_number: "8009990000",
      body: "other line",
      violation_status: "violation"
    })

    {:ok, view, html} = live(conn, ~p"/communications")

    assert html =~ "8001112222"
    assert html =~ "8009990000"
    assert html =~ "spam one"

    html =
      view
      |> form("#display-filters", %{
        "filters" => %{
          "violations_only" => "false",
          "include_excluded" => "false",
          "group_by_sender" => "false",
          "include_spam" => "true"
        }
      })
      |> render_submit()

    refute html =~ "2 communication(s)"
    assert html =~ "spam one"
  end

  test "marking exempt hides the message until dismissed rows are included", %{conn: conn} do
    comm =
      communication_fixture(%{
        body: "campaign poll token",
        violation_status: "pending"
      })

    {:ok, view, html} = live(conn, ~p"/communications")

    assert html =~ "campaign poll token"
    assert html =~ "Exempt"

    html =
      view
      |> element("#exempt-#{comm.id}")
      |> render_click()

    refute html =~ "campaign poll token"
    assert html =~ "Updated violation status"
    assert Enforcement.get_communication!(comm.id).violation_status == "exempt"

    html =
      view
      |> form("#display-filters", %{
        "filters" => %{
          "violations_only" => "false",
          "include_excluded" => "true",
          "group_by_sender" => "false",
          "include_spam" => "true"
        }
      })
      |> render_submit()

    assert html =~ "campaign poll token"
    assert html =~ "Exempt"
  end

  test "hide excluded filter removes non-violations", %{conn: conn} do
    communication_fixture(%{violation_status: "violation", body: "spam offer"})
    communication_fixture(%{violation_status: "excluded", body: "friend hello"})

    {:ok, _view, html} = live(conn, ~p"/communications")
    assert html =~ "spam offer"
    refute html =~ "friend hello"
  end

  test "exclude sender marks all communications from the same number", %{conn: conn} do
    first =
      communication_fixture(%{
        from_number: "8001112222",
        timestamp: ~N[2026-05-21 09:14:00],
        violation_status: "pending",
        body: "spam 1"
      })

    communication_fixture(%{
      from_number: "8001112222",
      violation_status: "violation",
      body: "spam 2"
    })

    communication_fixture(%{
      from_number: "8009990000",
      violation_status: "pending",
      body: "other"
    })

    {:ok, view, _html} = live(conn, ~p"/communications")

    view
    |> element("#exclude-sender-#{first.id}")
    |> render_click()

    html = render(view)
    refute html =~ "spam 1"
    refute html =~ "spam 2"
    assert html =~ "other"

    assert html =~
             "Marked 2 communication(s) from 8001112222 as not a violation; sender saved for future imports"

    assert Enforcement.count_communications(hide_excluded: true) == 1
  end

  test "filters communications by linked case workflow phase", %{conn: conn} do
    {:ok, intake_case} =
      Enforcement.create_case(%{
        company_name: "Intake",
        status: "new",
        workflow_step: "intake",
        letter_draft: ""
      })

    {:ok, sent_case} =
      Enforcement.create_case(%{
        company_name: "Sent",
        status: "sent",
        workflow_step: "sent",
        letter_draft: ""
      })

    communication_fixture(%{case_id: intake_case.id, body: "intake only"})
    communication_fixture(%{case_id: sent_case.id, body: "sent only"})

    {:ok, view, html} = live(conn, ~p"/communications?workflow=sent")

    assert html =~ "sent only"
    refute html =~ "intake only"

    html =
      view
      |> form("#display-filters", %{
        "filters" => %{
          "violations_only" => "false",
          "include_excluded" => "false",
          "group_by_sender" => "true",
          "include_spam" => "true",
          "workflow" => "triage"
        }
      })
      |> render_submit()

    assert html =~ "intake only"
    refute html =~ "sent only"
  end

  test "filters communications by search query", %{conn: conn} do
    case_record = case_fixture()
    communication_fixture(%{case_id: case_record.id, body: "special search token"})
    communication_fixture(%{case_id: case_record.id, body: "ordinary message"})

    {:ok, view, html} = live(conn, ~p"/communications?q=search+token")

    assert html =~ "special search token"
    refute html =~ "ordinary message"

    html =
      view
      |> form("#communications-search", %{q: ""})
      |> render_change()

    assert html =~ "special search token"
    assert html =~ "ordinary message"
  end

  test "sorts and filters grouped senders by communication count", %{conn: conn} do
    communication_fixture(%{
      from_number: "8005552001",
      body: "solo sender token",
      violation_status: "pending"
    })

    for i <- 1..3 do
      communication_fixture(%{
        from_number: "8005552002",
        body: "repeat sender token #{i}",
        violation_status: "pending"
      })
    end

    {:ok, view, html} = live(conn, ~p"/communications")
    assert html =~ "8005552001"
    assert html =~ "8005552002"
    assert html =~ "Min. count"

    html =
      view
      |> form("#display-filters", %{
        "filters" => %{
          "violations_only" => "false",
          "include_excluded" => "false",
          "group_by_sender" => "true",
          "include_spam" => "true",
          "min_comms" => "2"
        }
      })
      |> render_submit()

    refute html =~ "8005552001"
    assert html =~ "8005552002"

    {:ok, view, _html} = live(conn, ~p"/communications")

    html =
      view
      |> element("#sort-inbox-communications")
      |> render_click()

    {many_at, _} = :binary.match(html, "8005552002")
    {one_at, _} = :binary.match(html, "8005552001")
    assert many_at < one_at
  end

  test "search includes excluded messages", %{conn: conn} do
    case_record = case_fixture()

    communication_fixture(%{
      case_id: case_record.id,
      body: "Hey ELLA, this is Tina with Sandium.",
      violation_status: "excluded"
    })

    {:ok, _view, html} = live(conn, ~p"/communications?q=tina")

    assert html =~ "Tina with Sandium"
  end

  defp patch_query(view) do
    view |> assert_patch() |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()
  end
end
