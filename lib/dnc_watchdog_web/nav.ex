defmodule DncWatchdogWeb.Nav do
  @moduledoc false

  use Phoenix.Component

  use Phoenix.VerifiedRoutes,
    endpoint: DncWatchdogWeb.Endpoint,
    router: DncWatchdogWeb.Router,
    statics: DncWatchdogWeb.static_paths()

  import DncWatchdogWeb.CoreComponents, only: [icon: 1]

  def on_mount(:assign_current_path, _params, _session, socket) do
    {:cont,
     Phoenix.LiveView.attach_hook(socket, :current_path, :handle_params, fn _params,
                                                                            url,
                                                                            socket ->
       {:cont, assign(socket, :current_path, URI.parse(url).path)}
     end)}
  end

  def nav_active?(current_path, target) when is_binary(current_path) and is_binary(target) do
    cond do
      target == "/" -> current_path == "/"
      true -> String.starts_with?(current_path, target)
    end
  end

  def nav_active?(_, _), do: false

  attr :navigate, :string, required: true
  attr :current_path, :string, default: "/"
  attr :icon, :string, required: true
  attr :short_label, :string, default: nil
  slot :inner_block, required: true

  def sidebar_link(assigns) do
    assigns = assign(assigns, :active, nav_active?(assigns.current_path, assigns.navigate))

    ~H"""
    <.link
      navigate={@navigate}
      aria-current={@active && "page"}
      class={["sidebar-link", @active && "sidebar-link-active"]}
    >
      <.icon name={@icon} class="h-5 w-5 shrink-0 opacity-80" />
      <span class={@short_label && "hidden lg:inline"}>{render_slot(@inner_block)}</span>
      <span :if={@short_label} class="lg:hidden">{@short_label}</span>
    </.link>
    """
  end
end
