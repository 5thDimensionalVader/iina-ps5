import type {
  GlobalToPlayerMessages,
  PlayerToGlobalMessages,
  StreamOpenPayload,
} from '@ps5/contracts';
import { STREAM_PLAYER_LABEL } from '@ps5/contracts';
import { createMediamtxConfig } from './mediamtx';
import {
  createLineBuffer,
  createServerArgs,
  createStreamUrl,
  parseScriptLine,
  type ScriptEvent,
} from './server';
import { normalizeSettings, type Ps5Settings } from './settings';
import { createStreamController } from './stream-controller';
import removeDnsScript from '../scripts/remove-dns.sh';
import setupScript from '../scripts/setup.sh';
import startServerScript from '../scripts/start-server.sh';

const ZSH = '/bin/zsh';
const BIN_DIR = '@data/bin';
const RUN_DIR = '@data/run';
const RAW_DIR = '@data/recordings/raw';
const CONFIG_PATH = '@data/mediamtx.yml';
const PID_PATH = `${RUN_DIR}/server.pid`;
const SETUP_SCRIPT = `${BIN_DIR}/setup.sh`;
const START_SCRIPT = `${BIN_DIR}/start-server.sh`;
const REMOVE_DNS_SCRIPT = `${BIN_DIR}/remove-dns.sh`;

const { console, file, menu, preferences, utils } = iina;

let serverRunning = false;
let setupRunning = false;
let removeDnsRunning = false;
let stopRequested = false;

function loadSettings(): Ps5Settings {
  return normalizeSettings((key) => preferences.get(key));
}

function postToPlayer<Name extends keyof GlobalToPlayerMessages>(
  playerId: number,
  name: Name,
  payload: GlobalToPlayerMessages[Name],
): void {
  iina.global.postMessage(playerId, name, payload);
}

function onPlayerMessage<Name extends keyof PlayerToGlobalMessages>(
  name: Name,
  handler: () => void,
): void {
  iina.global.onMessage(name, handler);
}

function logError(context: string, error: unknown): void {
  console.error(`PS5: ${context}: ${String(error)}`);
  if (error instanceof Error && error.stack) console.error(error.stack);
}

// Exec output callbacks run off the main thread, and an alert built there crashes IINA.
// Defer the alert so it always runs on the main thread.
function notify(message: string): void {
  setTimeout(() => {
    try {
      utils.ask(message);
    } catch (error) {
      logError('Unable to show an alert', error);
    }
  }, 0);
}

const stream = createStreamController({
  createPlayer: () => iina.global.createPlayerInstance({ label: STREAM_PLAYER_LABEL }),
  postOpen: (playerId, payload) => postToPlayer(playerId, 'ps5:open', payload),
  postStop: (playerId) => postToPlayer(playerId, 'ps5:stop', undefined),
  defer: (task) => void setTimeout(task, 0),
  log: (message) => console.log(`PS5: ${message}`),
  logError,
});

onPlayerMessage('ps5:player-closed', () => stream.playerClosed());

async function prepareFiles(recording = false): Promise<void> {
  const directories = [BIN_DIR, RUN_DIR, ...(recording ? [RAW_DIR] : [])].map((path) =>
    utils.resolvePath(path),
  );
  const result = await utils.exec('/bin/mkdir', ['-p', ...directories]);
  if (result.status !== 0) throw new Error('Unable to create the PS5 data folders.');
  file.write(SETUP_SCRIPT, setupScript);
  file.write(START_SCRIPT, startServerScript);
  file.write(REMOVE_DNS_SCRIPT, removeDnsScript);
  // Keep Spotlight out of the raw folder, because its name holds the stream key.
  if (recording) file.write(`${RAW_DIR}/.metadata_never_index`, '');
}

/** Run a script and call `onEvent` for each complete output line. Output is never logged. */
async function runScript(
  scriptPath: string,
  args: string[],
  onEvent: (event: ScriptEvent) => void,
): Promise<number> {
  const onLine = createLineBuffer((line) => onEvent(parseScriptLine(line)));
  const result = await utils.exec(ZSH, [utils.resolvePath(scriptPath), ...args], null, onLine);
  return result.status;
}

async function runSetup(): Promise<void> {
  if (setupRunning) return notify('PS5 setup is already running.');
  setupRunning = true;
  let ip = '';
  let errorMessage: string | undefined;
  const warnings: string[] = [];
  try {
    await prepareFiles();
    const status = await runScript(
      SETUP_SCRIPT,
      ['--run-dir', utils.resolvePath(RUN_DIR)],
      (event) => {
        if (event.kind === 'setup-ip') ip = event.ip;
        if (event.kind === 'warn') warnings.push(event.message);
        if (event.kind === 'error') errorMessage = event.message;
      },
    );
    if (status !== 0) {
      notify(`PS5 setup failed. ${errorMessage ?? `The script exited with status ${status}.`}`);
      return;
    }
    const dnsInstruction = ip
      ? `On the PS5, set Primary DNS to ${ip} and Secondary DNS to 1.1.1.1.`
      : 'Set the PS5 Primary DNS to the IP address of this Mac and Secondary DNS to 1.1.1.1.';
    notify(
      [
        'PS5 setup is complete.',
        dnsInstruction,
        ...warnings,
        'Then choose Start PS5 Receiver.',
      ].join(' '),
    );
  } catch (error) {
    notify(`PS5 setup failed. ${String(error)}`);
  } finally {
    setupRunning = false;
  }
}

async function runRemoveDns(): Promise<void> {
  if (removeDnsRunning) return notify('The PS5 DNS service removal is already running.');
  removeDnsRunning = true;
  let errorMessage: string | undefined;
  try {
    await prepareFiles();
    const status = await runScript(
      REMOVE_DNS_SCRIPT,
      ['--run-dir', utils.resolvePath(RUN_DIR)],
      (event) => {
        if (event.kind === 'error') errorMessage = event.message;
      },
    );
    if (status !== 0) {
      notify(
        `The PS5 DNS service was not removed. ${errorMessage ?? `The script exited with status ${status}.`}`,
      );
      return;
    }
    notify('The PS5 DNS service is removed. Run PS5 Setup to install it again.');
  } catch (error) {
    notify(`The PS5 DNS service was not removed. ${String(error)}`);
  } finally {
    removeDnsRunning = false;
  }
}

async function startServer(): Promise<void> {
  if (serverRunning) return notify('The PS5 receiver is already running.');
  serverRunning = true;
  stopRequested = false;
  const settings = loadSettings();
  let errorMessage: string | undefined;

  try {
    await prepareFiles(settings.recordEnabled);
    const rawDir = utils.resolvePath(RAW_DIR);
    file.write(
      CONFIG_PATH,
      createMediamtxConfig({
        rtmpPort: settings.rtmpPort,
        ...(settings.recordEnabled ? { record: { rawDir } } : {}),
      }),
    );
    const args = createServerArgs(settings, {
      configPath: utils.resolvePath(CONFIG_PATH),
      runDir: utils.resolvePath(RUN_DIR),
      rawDir,
    });
    const status = await runScript(START_SCRIPT, args, (event) => {
      switch (event.kind) {
        case 'ready':
          stream.streamStarted(buildOpenPayload(settings, event.path));
          break;
        case 'not-ready':
          stream.streamEnded();
          break;
        case 'recorded':
          console.log('PS5: recording saved');
          notify(`Saved the PS5 recording: ${event.path}`);
          break;
        case 'listening':
          console.log(`PS5 receiver is listening on port ${event.port}.`);
          break;
        case 'warn':
          notify(`PS5 receiver warning. ${event.message}`);
          break;
        case 'error':
          errorMessage = event.message;
          break;
        default:
          break;
      }
    });
    if (status !== 0 && !stopRequested) {
      notify(
        `The PS5 receiver stopped. ${errorMessage ?? `The script exited with status ${status}.`}`,
      );
    }
  } catch (error) {
    notify(`The PS5 receiver could not start. ${String(error)}`);
  } finally {
    serverRunning = false;
    stream.streamEnded();
  }
}

function buildOpenPayload(settings: Ps5Settings, path: string): StreamOpenPayload {
  return {
    url: createStreamUrl(settings.rtmpPort, path),
    mediaTitle: settings.mediaTitle,
    lowLatency: settings.lowLatency,
  };
}

async function stopServer(): Promise<void> {
  const pid = file.exists(PID_PATH) ? file.read(PID_PATH)?.trim() : undefined;
  if (!serverRunning || !pid || !/^\d+$/.test(pid)) {
    return notify('The PS5 receiver is not running.');
  }
  stopRequested = true;
  const result = await utils.exec('/bin/kill', ['-TERM', pid]);
  if (result.status !== 0) {
    stopRequested = false;
    notify('The PS5 receiver did not stop. Quit IINA to stop it.');
  }
}

menu.addItem(menu.item('Start PS5 Receiver', () => void startServer()));
menu.addItem(menu.item('Stop PS5 Receiver', () => void stopServer()));
menu.addItem(menu.separator());
menu.addItem(menu.item('Run PS5 Setup', () => void runSetup()));
menu.addItem(menu.item('Remove PS5 DNS Service', () => void runRemoveDns()));

if (loadSettings().autoStart) void startServer();
