export interface Ps5Settings {
  autoStart: boolean;
  rtmpPort: number;
  /** Empty means detect the LAN address automatically. */
  macIp: string;
  dnsRedirect: boolean;
  upstreamDns: string[];
  twitchHosts: string[];
  mediaTitle: string;
  lowLatency: boolean;
  recordEnabled: boolean;
  /** An absolute path, or a path that starts with `~/`. */
  recordDir: string;
  ffmpegPath: string;
}

export const DEFAULT_SETTINGS: Ps5Settings = {
  autoStart: false,
  rtmpPort: 1935,
  macIp: '',
  dnsRedirect: true,
  upstreamDns: ['1.1.1.1', '8.8.8.8'],
  twitchHosts: ['contribute.live-video.net', 'global-contribute.live-video.net', 'live.twitch.tv'],
  mediaTitle: 'PS5',
  lowLatency: true,
  recordEnabled: false,
  recordDir: '~/Movies/PS5',
  ffmpegPath: '/opt/homebrew/opt/ffmpeg-full/bin/ffmpeg',
};

const MAX_PATH_LENGTH = 1024;

const IPV4_PATTERN =
  /^(?:(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)$/;
const HOSTNAME_PATTERN =
  /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*$/;

export function isIpv4(value: string): boolean {
  return IPV4_PATTERN.test(value);
}

function normalizeBoolean(value: unknown, fallback: boolean): boolean {
  return typeof value === 'boolean' ? value : fallback;
}

function normalizePort(value: unknown, fallback: number): number {
  const port =
    typeof value === 'number'
      ? value
      : typeof value === 'string' && /^\s*\d+\s*$/.test(value)
        ? Number(value)
        : Number.NaN;
  return Number.isInteger(port) && port >= 1 && port <= 65_535 ? port : fallback;
}

function splitList(value: unknown): string[] {
  if (typeof value !== 'string') return [];
  return value
    .split(',')
    .map((entry) => entry.trim().toLowerCase())
    .filter((entry) => entry.length > 0);
}

function normalizeList(
  value: unknown,
  isValid: (entry: string) => boolean,
  fallback: string[],
): string[] {
  const entries = [...new Set(splitList(value).filter(isValid))];
  return entries.length > 0 ? entries : [...fallback];
}

function normalizeMediaTitle(value: unknown, fallback: string): string {
  if (typeof value !== 'string') return fallback;
  // Control characters could break the mpv option, so collapse them to spaces.
  // eslint-disable-next-line no-control-regex
  const title = value.replace(/[\u0000-\u001f\u007f]+/g, ' ').trim();
  return title.length > 0 && title.length <= 100 ? title : fallback;
}

/** Accept an absolute path or a `~/` path with no control characters and no `..` segment. */
function normalizePath(value: unknown, fallback: string, allowHome: boolean): string {
  if (typeof value !== 'string') return fallback;
  const path = value.trim();
  if (path.length === 0 || path.length > MAX_PATH_LENGTH) return fallback;
  // eslint-disable-next-line no-control-regex
  if (/[\u0000-\u001f\u007f]/.test(path)) return fallback;
  if (!path.startsWith('/') && !(allowHome && path.startsWith('~/'))) return fallback;
  if (path.split('/').includes('..')) return fallback;
  return path;
}

/** Read each preference through `read`, then validate it and fall back to the default. */
export function normalizeSettings(read: (key: string) => unknown): Ps5Settings {
  const defaults = DEFAULT_SETTINGS;
  const macIp = typeof read('mac_ip') === 'string' ? (read('mac_ip') as string).trim() : '';

  return {
    autoStart: normalizeBoolean(read('auto_start'), defaults.autoStart),
    rtmpPort: normalizePort(read('rtmp_port'), defaults.rtmpPort),
    macIp: isIpv4(macIp) ? macIp : defaults.macIp,
    dnsRedirect: normalizeBoolean(read('dns_redirect'), defaults.dnsRedirect),
    upstreamDns: normalizeList(read('upstream_dns'), isIpv4, defaults.upstreamDns),
    twitchHosts: normalizeList(
      read('twitch_hosts'),
      (host) => host.length <= 253 && HOSTNAME_PATTERN.test(host),
      defaults.twitchHosts,
    ),
    mediaTitle: normalizeMediaTitle(read('media_title'), defaults.mediaTitle),
    lowLatency: normalizeBoolean(read('low_latency'), defaults.lowLatency),
    recordEnabled: normalizeBoolean(read('record_enabled'), defaults.recordEnabled),
    recordDir: normalizePath(read('record_dir'), defaults.recordDir, true),
    ffmpegPath: normalizePath(read('ffmpeg_path'), defaults.ffmpegPath, false),
  };
}
