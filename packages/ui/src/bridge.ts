import type {
  PluginToWebviewMessages,
  StatusPayload,
  WebviewToPluginMessages,
} from '@ps5/contracts';

declare global {
  interface Window {
    iina?: {
      postMessage(name: string, data?: unknown): void;
      onMessage(name: string, handler: (data: unknown) => void): void;
    };
  }
}

type PluginMessageName = keyof PluginToWebviewMessages;
type Listener = (payload: never) => void;

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null;
}

function parseStatus(value: unknown): StatusPayload | undefined {
  return isRecord(value) && typeof value.message === 'string'
    ? { message: value.message }
    : undefined;
}

class PluginBridge {
  private readonly nativeBridge = window.iina;
  private readonly listeners = new Map<PluginMessageName, Set<Listener>>();

  constructor() {
    this.nativeBridge?.onMessage('status', (value) => {
      const payload = parseStatus(value);
      if (payload) this.emit('status', payload);
    });
  }

  subscribe<Name extends PluginMessageName>(
    name: Name,
    handler: (payload: PluginToWebviewMessages[Name]) => void,
  ): () => void {
    const handlers = this.listeners.get(name) ?? new Set<Listener>();
    handlers.add(handler as Listener);
    this.listeners.set(name, handlers);
    return () => handlers.delete(handler as Listener);
  }

  post<Name extends keyof WebviewToPluginMessages>(
    name: Name,
    payload: WebviewToPluginMessages[Name],
  ): void {
    if (this.nativeBridge) {
      this.nativeBridge.postMessage(name, payload);
      return;
    }

    this.handlePreviewMessage(name);
  }

  private emit<Name extends PluginMessageName>(
    name: Name,
    payload: PluginToWebviewMessages[Name],
  ): void {
    for (const handler of this.listeners.get(name) ?? []) {
      handler(payload as never);
    }
  }

  private handlePreviewMessage(name: keyof WebviewToPluginMessages): void {
    if (name === 'requestStatus') {
      queueMicrotask(() => this.emit('status', { message: 'PS5 preview is ready.' }));
    }
  }
}

export const pluginBridge = new PluginBridge();
