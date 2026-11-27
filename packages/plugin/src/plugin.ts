import type {
  GlobalToPlayerMessages,
  PlayerToGlobalMessages,
  PluginToWebviewMessages,
  StreamOpenPayload,
} from '@ps5/contracts';
import { STREAM_PLAYER_LABEL } from '@ps5/contracts';

type Sidebar = IINA.API.SidebarView;

/** A network URL can contain a stream key, so its name never goes into the OSD. */
export function createLoadedMessage(fileName: string | undefined, path?: string): string {
  if (path !== undefined && /^[a-z][a-z0-9+.-]*:\/\//i.test(path.trim())) return 'PS5 loaded';
  const trimmed = fileName?.trim();
  return trimmed ? `PS5 loaded: ${trimmed}` : 'PS5 loaded';
}

export function isStreamOpenPayload(value: unknown): value is StreamOpenPayload {
  if (typeof value !== 'object' || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.url === 'string' &&
    candidate.url.startsWith('rtmp://127.0.0.1:') &&
    typeof candidate.mediaTitle === 'string' &&
    typeof candidate.lowLatency === 'boolean'
  );
}

function postToSidebar<Name extends keyof PluginToWebviewMessages>(
  sidebar: Sidebar,
  name: Name,
  payload: PluginToWebviewMessages[Name],
): void {
  sidebar.postMessage(name, payload);
}

function postToGlobal<Name extends keyof PlayerToGlobalMessages>(
  api: IINA.IINAGlobal,
  name: Name,
  payload?: PlayerToGlobalMessages[Name],
): void {
  api.global.postMessage(name, payload);
}

function onGlobalMessage<Name extends keyof GlobalToPlayerMessages>(
  api: IINA.IINAGlobal,
  name: Name,
  handler: (payload: unknown) => void,
): void {
  api.global.onMessage(name, handler);
}

function setMpvOption(api: IINA.IINAGlobal, name: string, value: string | number): void {
  try {
    api.mpv.set(name, value);
  } catch (error) {
    api.console.error(`Unable to set the mpv option ${name}: ${String(error)}`);
  }
}

/** The stream window never logs or shows the URL, because it contains the stream key. */
function setupStreamPlayer(api: IINA.IINAGlobal): void {
  onGlobalMessage(api, 'ps5:open', (payload) => {
    if (!isStreamOpenPayload(payload)) {
      api.console.error('The PS5 stream window received an invalid open request.');
      return;
    }
    setMpvOption(api, 'force-media-title', payload.mediaTitle);
    setMpvOption(api, 'cache', 'no');
    setMpvOption(api, 'vd-lavc-threads', 0);
    setMpvOption(api, 'hidpi-window-scale', 'no');
    if (payload.lowLatency) {
      try {
        api.mpv.command('apply-profile', ['low-latency']);
      } catch (error) {
        api.console.error(`Unable to apply the low-latency profile: ${String(error)}`);
      }
    }
    api.console.log('PS5: opening stream');
    api.core.open(payload.url);
  });
  onGlobalMessage(api, 'ps5:stop', () => api.core.stop());
  api.event.on('iina.window-will-close', () => postToGlobal(api, 'ps5:player-closed'));
}

export function setupPlugin(api: IINA.IINAGlobal): void {
  if (api.global.getLabel() === STREAM_PLAYER_LABEL) {
    setupStreamPlayer(api);
    return;
  }

  api.event.on('iina.file-loaded', () => {
    api.core.osd(createLoadedMessage(api.mpv.getString('filename'), api.mpv.getString('path')));
  });

  api.sidebar.onMessage('requestStatus', () => {
    postToSidebar(api.sidebar, 'status', { message: 'PS5 is ready.' });
  });
  api.sidebar.onMessage('closeWindow', () => api.sidebar.hide());

  const loadSidebar = (): void => api.sidebar.loadFile('dist/ui/window/index.html');
  if (api.core.window.loaded) {
    loadSidebar();
  } else {
    api.event.on('iina.window-loaded', loadSidebar);
  }
}
