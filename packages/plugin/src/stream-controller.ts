import type { StreamOpenPayload } from '@ps5/contracts';

export interface StreamControllerDeps {
  createPlayer(): number;
  postOpen(playerId: number, payload: StreamOpenPayload): void;
  postStop(playerId: number): void;
  /** Run a task after the current call stack, for example with `setTimeout(task, 0)`. */
  defer(task: () => void): void;
  /** Log a message that never contains the stream URL or path. */
  log(message: string): void;
  logError(context: string, error: unknown): void;
}

/**
 * Tracks the single player window for the stream.
 *
 * IINA registers a new player's message listener with the global entry only after the player has
 * loaded its main entry, so the player cannot announce itself. `createPlayer` returns after the
 * player registered its listeners, so the stream goes to the returned id without a handshake.
 * Every call into IINA runs deferred, because the caller can be an exec output hook.
 */
export function createStreamController(deps: StreamControllerDeps) {
  let playerId: number | undefined;
  let wanted: StreamOpenPayload | undefined;
  let creationScheduled = false;

  function guard(context: string, task: () => void): void {
    try {
      task();
    } catch (error) {
      deps.logError(context, error);
    }
  }

  function openWanted(): void {
    const payload = wanted;
    const id = playerId;
    if (!payload || id === undefined) return;
    guard('Unable to open the stream window', () => deps.postOpen(id, payload));
  }

  function ensurePlayer(): void {
    creationScheduled = false;
    if (!wanted) return;
    guard('Unable to create the stream window', () => {
      if (playerId === undefined) {
        playerId = deps.createPlayer();
        deps.log(`stream window created (id ${playerId})`);
      }
      deps.defer(openWanted);
    });
  }

  return {
    streamStarted(payload: StreamOpenPayload): void {
      wanted = payload;
      if (creationScheduled) return;
      creationScheduled = true;
      deps.defer(ensurePlayer);
    },
    streamEnded(): void {
      wanted = undefined;
      const id = playerId;
      if (id === undefined) return;
      deps.defer(() => guard('Unable to stop the stream window', () => deps.postStop(id)));
    },
    playerClosed(): void {
      playerId = undefined;
    },
  };
}
