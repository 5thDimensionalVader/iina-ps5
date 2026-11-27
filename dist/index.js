"use strict";
(() => {
  // packages/contracts/src/index.ts
  var STREAM_PLAYER_LABEL = "ps5-stream";

  // packages/plugin/src/plugin.ts
  function createLoadedMessage(fileName, path) {
    if (path !== void 0 && /^[a-z][a-z0-9+.-]*:\/\//i.test(path.trim())) return "PS5 loaded";
    const trimmed = fileName?.trim();
    return trimmed ? `PS5 loaded: ${trimmed}` : "PS5 loaded";
  }
  function isStreamOpenPayload(value) {
    if (typeof value !== "object" || value === null) return false;
    const candidate = value;
    return typeof candidate.url === "string" && candidate.url.startsWith("rtmp://127.0.0.1:") && typeof candidate.mediaTitle === "string" && typeof candidate.lowLatency === "boolean";
  }
  function postToSidebar(sidebar, name, payload) {
    sidebar.postMessage(name, payload);
  }
  function postToGlobal(api, name, payload) {
    api.global.postMessage(name, payload);
  }
  function onGlobalMessage(api, name, handler) {
    api.global.onMessage(name, handler);
  }
  function setMpvOption(api, name, value) {
    try {
      api.mpv.set(name, value);
    } catch (error) {
      api.console.error(`Unable to set the mpv option ${name}: ${String(error)}`);
    }
  }
  function setupStreamPlayer(api) {
    onGlobalMessage(api, "ps5:open", (payload) => {
      if (!isStreamOpenPayload(payload)) {
        api.console.error("The PS5 stream window received an invalid open request.");
        return;
      }
      setMpvOption(api, "force-media-title", payload.mediaTitle);
      setMpvOption(api, "cache", "no");
      setMpvOption(api, "vd-lavc-threads", 0);
      setMpvOption(api, "hidpi-window-scale", "no");
      if (payload.lowLatency) {
        try {
          api.mpv.command("apply-profile", ["low-latency"]);
        } catch (error) {
          api.console.error(`Unable to apply the low-latency profile: ${String(error)}`);
        }
      }
      api.console.log("PS5: opening stream");
      api.core.open(payload.url);
    });
    onGlobalMessage(api, "ps5:stop", () => api.core.stop());
    api.event.on("iina.window-will-close", () => postToGlobal(api, "ps5:player-closed"));
  }
  function setupPlugin(api) {
    if (api.global.getLabel() === STREAM_PLAYER_LABEL) {
      setupStreamPlayer(api);
      return;
    }
    api.event.on("iina.file-loaded", () => {
      api.core.osd(createLoadedMessage(api.mpv.getString("filename"), api.mpv.getString("path")));
    });
    api.sidebar.onMessage("requestStatus", () => {
      postToSidebar(api.sidebar, "status", { message: "PS5 is ready." });
    });
    api.sidebar.onMessage("closeWindow", () => api.sidebar.hide());
    const loadSidebar = () => api.sidebar.loadFile("dist/ui/window/index.html");
    if (api.core.window.loaded) {
      loadSidebar();
    } else {
      api.event.on("iina.window-loaded", loadSidebar);
    }
  }

  // packages/plugin/src/index.ts
  setupPlugin(iina);
})();
