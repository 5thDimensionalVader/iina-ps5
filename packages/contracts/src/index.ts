export interface StatusPayload {
  message: string;
}

export interface PluginToWebviewMessages {
  status: StatusPayload;
}

export interface WebviewToPluginMessages {
  requestStatus: undefined;
  closeWindow: undefined;
}

export type MessageName<TMessages> = Extract<keyof TMessages, string>;

/** Label of the player window that the global entry creates for the PS5 stream. */
export const STREAM_PLAYER_LABEL = 'ps5-stream';

export interface StreamOpenPayload {
  /** Playback URL. It contains the stream key, so never log or display it. */
  url: string;
  mediaTitle: string;
  lowLatency: boolean;
}

export interface GlobalToPlayerMessages {
  'ps5:open': StreamOpenPayload;
  'ps5:stop': undefined;
}

export interface PlayerToGlobalMessages {
  'ps5:player-closed': undefined;
}
