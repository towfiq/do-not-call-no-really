// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import topbar from "../vendor/topbar"

const helperInstalled = () =>
  Boolean(window.__DNC_USPS_HELPER__ || document.documentElement?.dataset.dncUspsHelper)

const UspsHelper = {
  mounted() {
    this._onHelperReady = () => this.pushEvent("usps_helper_status", {available: true})
    window.addEventListener("dnc-usps-helper-ready", this._onHelperReady)
    if (helperInstalled()) this._onHelperReady()
    // The flag script can land after mount, so give it a moment before saying
    // the helper is missing.
    this._missingTimer = setTimeout(() => {
      if (!helperInstalled()) this.pushEvent("usps_helper_status", {available: false})
    }, 1500)

    this.handleEvent("open_usps_helper", ({url, tracking_number}) => {
      window.dispatchEvent(
        new CustomEvent("dnc-usps-helper-open", {
          detail: {url, tracking_number}
        })
      )
      window.open(url, "dnc-usps-tracking")
    })

    this.handleEvent("open_sos_search", ({url}) => {
      if (url) window.open(url, "dnc-sos-search")
    })

    this._onHelperError = (event) =>
      this.pushEvent("efile_helper_error", {message: String(event.detail || "")})
    window.addEventListener("dnc-efile-helper-error", this._onHelperError)

    this.handleEvent("open_efile_helper", ({case_id, portal_url}) => {
      window.dispatchEvent(
        new CustomEvent("dnc-efile-helper-open", {
          detail: {case_id, portal_url}
        })
      )
      // Open the portal either way: if the helper is wedged, the tab still
      // appears instead of the click looking like it did nothing.
      window.open(portal_url, "dnc-efileca")
    })
  },
  destroyed() {
    clearTimeout(this._missingTimer)
    window.removeEventListener("dnc-usps-helper-ready", this._onHelperReady)
    window.removeEventListener("dnc-efile-helper-error", this._onHelperError)
  }
}

let csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
let liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken},
  hooks: {UspsHelper}
})

// Show progress bar on live navigation and form submits
topbar.config({barColors: {0: "#29d"}, shadowColor: "rgba(0, 0, 0, .3)"})
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket

