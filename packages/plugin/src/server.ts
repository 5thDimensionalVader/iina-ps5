import type { Ps5Settings } from './settings';

export interface ServerArgsInput {
  configPath: string;
  runDir: string;
  rawDir: string;
}

/** Arguments for `start-server.sh`. */
export function createServerArgs(settings: Ps5Settings, input: ServerArgsInput): string[] {
  return [
    '--config',
    input.configPath,
    '--run-dir',
    input.runDir,
    '--ip',
    settings.macIp,
    '--dns',
    settings.dnsRedirect ? 'on' : 'off',
    '--upstream',
    settings.upstreamDns.join(','),
    '--hosts',
    settings.twitchHosts.join(','),
    '--port',
    String(settings.rtmpPort),
    '--record',
    settings.recordEnabled ? 'on' : 'off',
    '--record-dir',
    settings.recordDir,
    '--raw-dir',
    input.rawDir,
    '--ffmpeg',
    settings.ffmpegPath,
  ];
}

export type ScriptEvent =
  | { kind: 'ready'; path: string }
  | { kind: 'not-ready'; path: string }
  | { kind: 'recorded'; path: string }
  | { kind: 'listening'; ip: string; port: number }
  | { kind: 'setup-ip'; ip: string }
  | { kind: 'setup-ok' }
  | { kind: 'warn'; message: string }
  | { kind: 'error'; message: string }
  | { kind: 'other' };

function parseKeyValues(text: string): Map<string, string> {
  const values = new Map<string, string>();
  for (const part of text.split(/\s+/)) {
    const separator = part.indexOf('=');
    if (separator > 0) values.set(part.slice(0, separator), part.slice(separator + 1));
  }
  return values;
}

/** Parse one machine-readable line from `start-server.sh` or `setup.sh`. */
export function parseScriptLine(line: string): ScriptEvent {
  const text = line.replace(/\r$/, '');
  const separator = text.indexOf(' ');
  const token = separator === -1 ? text : text.slice(0, separator);
  const rest = separator === -1 ? '' : text.slice(separator + 1).trim();

  switch (token) {
    case 'PS5_READY':
      return rest ? { kind: 'ready', path: rest } : { kind: 'other' };
    case 'PS5_NOT_READY':
      return { kind: 'not-ready', path: rest };
    case 'PS5_RECORDED':
      return rest ? { kind: 'recorded', path: rest } : { kind: 'other' };
    case 'PS5_WARN':
      return { kind: 'warn', message: rest };
    case 'PS5_ERROR':
      return { kind: 'error', message: rest };
    case 'PS5_SERVER': {
      const values = parseKeyValues(rest);
      const port = Number(values.get('port'));
      return rest.startsWith('listening') && Number.isInteger(port)
        ? { kind: 'listening', ip: values.get('ip') ?? '', port }
        : { kind: 'other' };
    }
    case 'PS5_SETUP': {
      if (rest === 'ok') return { kind: 'setup-ok' };
      const ip = parseKeyValues(rest).get('ip');
      return ip !== undefined ? { kind: 'setup-ip', ip } : { kind: 'other' };
    }
    default:
      return { kind: 'other' };
  }
}

/** Turn arbitrary output chunks into whole lines, because a chunk can split a line. */
export function createLineBuffer(onLine: (line: string) => void): (chunk: string) => void {
  let pending = '';
  return (chunk) => {
    pending += chunk;
    const lines = pending.split('\n');
    pending = lines.pop() ?? '';
    for (const line of lines) onLine(line.replace(/\r$/, ''));
  };
}

/** The playback URL contains the stream key. Do not log or display it. */
export function createStreamUrl(port: number, path: string): string {
  return `rtmp://127.0.0.1:${port}/${path}`;
}
