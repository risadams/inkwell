#!/usr/bin/env node
// The Ink strip as a Codex status line.
//
// Codex (0.171+, "Custom status line" in /experimental) polls a stdio MCP server once a
// second and draws the UI tree it returns. This server draws the same strip as
// claude/ink.claude.omp.json: folder and branch, then model and effort, usage and context.
//
// Wire format: newline-delimited JSON-RPC 2.0. The thread snapshot arrives in
// params._meta["com.openai/codex-statusline-state"] on resources/read; the reply is one
// application/json text resource holding the tree. Types are in Codex's create-statusline
// skill (references/statusline.d.ts).
//
// Rules this file works around, from codex-rs/tui/src/ui_tree:
//   - Text is word-wrapped and ASCII spaces collapse, so padding uses U+00A0.
//   - Text has no background; a row does, and its children inherit it. Each chip is a row.
//   - One error or a read over 1s stops polling for good, so resources/read never throws.
//
//   node ink-statusline.mjs --sample   prints the strip as ANSI for a quick look.

import { execFile } from 'node:child_process';
import { homedir } from 'node:os';
import { basename, resolve } from 'node:path';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';

const URI = 'ui://inkwell/ink-strip';
const STATE_KEY = 'com.openai/codex-statusline-state';
const TOOL = {
  name: 'statusline',
  title: 'Ink strip',
  description: 'Folder, branch, model and effort, usage and context, in the Ink palette.',
  inputSchema: { type: 'object', properties: {} },
  annotations: { readOnlyHint: true, openWorldHint: false },
  _meta: { 'openai/ui': { entrypoints: [{ type: 'statusline', resourceUri: URI }] } },
};

// Same values as the palette in claude/ink.claude.omp.json.
const C = {
  ink: '#1a1614',
  paper: '#f4ecdd',
  soft: '#ddd1bb',
  rose: '#e24a8a',
  roseDeep: '#8f0044',
  teal: '#5ba3b8',
  plum: '#b183b5',
  ochre: '#d9a13f',
  well: '#2a211c',
  wellEdge: '#3a2d26',
};

const G = {
  leftCap: '',
  arrowRight: '',
  arrowLeft: '',
  rightCap: '',
  branch: '',
  full: '▰',
  empty: '▱',
};
const NB = ' ';

// --- tree helpers ------------------------------------------------------------------

const text = (color, s) => ({ type: 'text', props: { color }, children: [s] });
const band = (background, children) => ({ type: 'row', props: { gap: 0, background, wrap: 'nowrap' }, children });
// A chip pads its label with non-breaking spaces so the background reaches both ends.
const chip = (bg, fg, label) => band(bg, [text(fg, NB + label.replace(/ /g, NB) + NB)]);
// A powerline glyph sits on the next chip's ground (or the terminal's, when bg is null).
const glyph = (bg, fg, ch) => (bg ? band(bg, [text(fg, ch)]) : text(fg, ch));

// Left side: a leading cap, then chips joined by right arrows, closed by one more arrow.
function leftStrip(segments) {
  if (!segments.length) return null;
  const out = [glyph(null, segments[0].bg, G.leftCap)];
  segments.forEach((s, i) => {
    out.push(chip(s.bg, s.fg, s.label));
    out.push(glyph(segments[i + 1]?.bg ?? null, s.bg, G.arrowRight));
  });
  return band(null, out);
}

// Right side: chips opened by left arrows, closed by a round cap.
function rightStrip(segments) {
  if (!segments.length) return null;
  const out = [];
  segments.forEach((s, i) => {
    out.push(glyph(segments[i - 1]?.bg ?? null, s.bg, G.arrowLeft));
    out.push(chip(s.bg, s.fg, s.label));
  });
  out.push(glyph(null, segments.at(-1).bg, G.rightCap));
  return band(null, out);
}

// --- data --------------------------------------------------------------------------

const gauge = (pct) => {
  const n = Math.max(0, Math.min(5, Math.floor(pct / 20)));
  return G.full.repeat(n) + G.empty.repeat(5 - n);
};
const pct = (n) => Math.max(0, Math.round(n));

// Below 70% the chip keeps its ground; ochre from 70%, paper with rose text from 90%.
function pressure(p, bg, fg) {
  if (p >= 90) return { bg: C.paper, fg: C.roseDeep };
  if (p >= 70) return { bg: C.ochre, fg: C.ink };
  return { bg, fg };
}

function folder(cwd) {
  if (!cwd) return null;
  const home = homedir();
  const norm = (p) => resolve(p).replace(/[\\/]+$/, '').toLowerCase();
  if (home && norm(cwd) === norm(home)) return '~';
  return basename(cwd.replace(/[\\/]+$/, '')) || cwd;
}

function contextUsed(ctx = {}) {
  if (typeof ctx.used_percentage === 'number') return ctx.used_percentage;
  if (ctx.used_tokens != null && ctx.context_window_size) return (100 * ctx.used_tokens) / ctx.context_window_size;
  return null;
}

// The shortest window is the one that bites first: 5h on paid plans, 30d on free.
function usageWindow(account = {}) {
  const limits = Array.isArray(account?.rate_limits) ? account.rate_limits : [];
  const codex = limits.find((l) => l.limit_id === 'codex') ?? limits[0];
  const windows = [codex?.primary_limit, codex?.secondary_limit].filter((w) => w && typeof w.used_percent === 'number');
  if (!windows.length) return null;
  windows.sort((a, b) => (a.window_minutes ?? Infinity) - (b.window_minutes ?? Infinity));
  const w = windows[0];
  const m = w.window_minutes;
  const label = !m ? '' : m % 1440 === 0 ? `${m / 1440}d` : m % 60 === 0 ? `${m / 60}h` : `${m}m`;
  return { label, used: w.used_percent };
}

// --- git, read from cache so a slow repo never holds up a read -----------------------

const gitCache = new Map(); // cwd -> { at, value, pending }
const GIT_TTL_MS = 1500;

function gitStatus(cwd) {
  return new Promise((done) => {
    execFile(
      'git',
      ['--no-optional-locks', 'status', '--porcelain=v2', '--branch', '--untracked-files=normal'],
      { cwd, timeout: 3000, windowsHide: true, maxBuffer: 8 * 1024 * 1024 },
      (err, stdout) => done(err ? null : parseGit(stdout)),
    );
  });
}

export function parseGit(out) {
  const g = { head: '', oid: '', upstream: false, ahead: 0, behind: 0, work: {}, stage: {} };
  const bump = (set, k) => (set[k] = (set[k] ?? 0) + 1);
  for (const line of out.split('\n')) {
    if (line.startsWith('# branch.head ')) g.head = line.slice(14);
    else if (line.startsWith('# branch.oid ')) g.oid = line.slice(13);
    else if (line.startsWith('# branch.upstream ')) g.upstream = true;
    else if (line.startsWith('# branch.ab ')) {
      const [a, b] = line.slice(12).split(' ');
      g.ahead = Math.abs(parseInt(a, 10)) || 0;
      g.behind = Math.abs(parseInt(b, 10)) || 0;
    } else if (line.startsWith('? ')) bump(g.work, '?');
    else if (line.startsWith('u ')) bump(g.work, 'x');
    else if (line.startsWith('1 ') || line.startsWith('2 ')) {
      const [x, y] = [line[2], line[3]];
      const kind = { A: '+', M: '~', T: '~', D: '-', R: '>', C: '+' };
      if (x !== '.') bump(g.stage, kind[x] ?? '~');
      if (y !== '.') bump(g.work, kind[y] ?? '~');
    }
  }
  return g;
}

// Matches oh-my-posh's order: ?untracked +added ~modified -deleted >moved xconflicts.
const counts = (set) => ['?', '+', '~', '-', '>', 'x'].filter((k) => set[k]).map((k) => k + set[k]).join(' ');

function branchLabel(g) {
  let head = g.head === '(detached)' ? g.oid.slice(0, 7) : g.head;
  let s = `${G.branch} ${head}`;
  const work = counts(g.work);
  const stage = counts(g.stage);
  if (work) s += ` ${work}`;
  if (stage) s += ` +${stage}`;
  if (g.upstream) {
    if (g.ahead || g.behind) s += ' ' + [g.ahead && `↑${g.ahead}`, g.behind && `↓${g.behind}`].filter(Boolean).join(' ');
    else s += ' ≡';
  }
  return s;
}

async function gitFor(cwd, waitMs) {
  if (!cwd) return null;
  let entry = gitCache.get(cwd);
  if (!entry) gitCache.set(cwd, (entry = { at: 0, value: null, pending: null }));
  if (!entry.pending && Date.now() - entry.at > GIT_TTL_MS) {
    entry.pending = gitStatus(cwd).then((value) => {
      entry.value = value;
      entry.at = Date.now();
      entry.pending = null;
    });
  }
  // Only the first read of a folder waits, briefly, so the branch shows from the start.
  if (entry.at === 0 && entry.pending && waitMs > 0) {
    await Promise.race([entry.pending, new Promise((r) => setTimeout(r, waitMs))]);
  }
  return entry.value;
}

// --- render ------------------------------------------------------------------------

export function render(state, git) {
  const thread = state?.thread ?? {};
  const left = [];
  const right = [];

  const dir = folder(thread.workspace?.cwd);
  if (dir) left.push({ bg: C.teal, fg: C.ink, label: dir });
  if (git && (git.head || git.oid)) {
    const drift = git.ahead > 0 || git.behind > 0;
    left.push({ bg: drift ? C.ochre : C.plum, fg: C.ink, label: branchLabel(git) });
  }

  const model = thread.model ?? {};
  const name = model.display_name || model.id;
  if (name) right.push({ bg: C.rose, fg: C.ink, label: model.reasoning_level ? `${name} · ${model.reasoning_level}` : name });

  const usage = usageWindow(state?.account);
  if (usage && usage.used > 0) {
    const p = pct(usage.used);
    right.push({ ...pressure(p, C.wellEdge, C.soft), label: `${usage.label} ${gauge(p)} ${p}%`.trim() });
  }

  const ctx = contextUsed(thread.usage?.context);
  if (ctx != null) {
    const p = pct(ctx);
    right.push({ ...pressure(p, C.well, C.soft), label: `${gauge(p)} ${p >= 90 ? 'context ' : ''}${p}%` });
  }

  const groups = [leftStrip(left), rightStrip(right)].filter(Boolean);
  if (!groups.length) return null;
  return { type: 'row', props: { gap: 2, wrap: 'wrap' }, children: groups };
}

// --- MCP ---------------------------------------------------------------------------

let lastGood = null;

async function read(params) {
  if (params?.uri && params.uri !== URI) throw Object.assign(new Error('Unknown resource URI'), { code: -32602 });
  let tree = lastGood;
  try {
    const state = params?._meta?.[STATE_KEY] ?? {};
    const git = await gitFor(state.thread?.workspace?.cwd, 300);
    tree = render(state, git);
    lastGood = tree;
  } catch (err) {
    process.stderr.write(`ink-statusline: ${err?.stack ?? err}\n`);
  }
  return { contents: [{ uri: URI, mimeType: 'application/json', text: JSON.stringify(tree) }] };
}

async function respond(method, params) {
  switch (method) {
    case 'initialize':
      return {
        protocolVersion: '2025-06-18',
        capabilities: { tools: {}, resources: {} },
        serverInfo: { name: 'inkwell', version: '1.0.0' },
      };
    case 'ping':
      return {};
    case 'tools/list':
      return { tools: [TOOL] };
    case 'tools/call':
      if (params?.name !== TOOL.name) throw Object.assign(new Error('Unknown tool name'), { code: -32602 });
      return { content: [{ type: 'text', text: `The Ink strip is drawn from ${URI}. Pick it in /statusline.` }] };
    case 'resources/list':
      return { resources: [{ name: 'ink-strip', uri: URI, mimeType: 'application/json' }] };
    case 'resources/templates/list':
      return { resourceTemplates: [] };
    case 'resources/read':
      return read(params);
    default:
      throw Object.assign(new Error(`Method not found: ${method}`), { code: -32601 });
  }
}

function serve() {
  const send = (msg) => process.stdout.write(JSON.stringify(msg) + '\n');
  createInterface({ input: process.stdin, crlfDelay: Infinity }).on('line', async (line) => {
    if (!line.trim()) return;
    let req;
    try {
      req = JSON.parse(line);
    } catch {
      return send({ jsonrpc: '2.0', id: null, error: { code: -32700, message: 'Parse error' } });
    }
    if (!req || typeof req.method !== 'string') {
      return send({ jsonrpc: '2.0', id: req?.id ?? null, error: { code: -32600, message: 'Invalid request' } });
    }
    if (!('id' in req)) return; // notifications, such as notifications/initialized
    try {
      send({ jsonrpc: '2.0', id: req.id, result: await respond(req.method, req.params ?? {}) });
    } catch (err) {
      send({ jsonrpc: '2.0', id: req.id, error: { code: err.code ?? -32603, message: String(err.message ?? err) } });
    }
  });
}

// --- preview -----------------------------------------------------------------------

// Paint a tree the way Codex would, as 24-bit ANSI, for --sample and the installer's probe.
export function toAnsi(node, bg = null) {
  if (node == null) return '';
  if (typeof node === 'string') return node;
  const rgb = (hex) => [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16)).join(';');
  if (node.type === 'row') {
    const b = node.props?.background ?? bg;
    const sep = node.props?.gap ? ' '.repeat(node.props.gap) : '';
    return node.children.map((c) => toAnsi(c, b)).join(sep);
  }
  const fg = node.props?.color;
  const inner = node.children.map((c) => toAnsi(c, bg)).join('');
  return `${b(bg)}${fg ? `\x1b[38;2;${rgb(fg)}m` : ''}${inner}\x1b[0m`;
  function b(x) {
    return x ? `\x1b[48;2;${rgb(x)}m` : '';
  }
}

export const SAMPLE = {
  app: { cli_version: '0.172.0', display_mode: 'standard' },
  config: { statusline_items: [] },
  account: {
    rate_limits: [
      {
        limit_id: 'codex',
        limit_name: null,
        primary_limit: { used_percent: 73, window_minutes: 300, resets_at: null },
        secondary_limit: { used_percent: 18, window_minutes: 10080, resets_at: null },
      },
    ],
  },
  thread: {
    id: 'sample',
    name: null,
    agent: { state: 'ready' },
    model: { display_name: 'gpt-5.5', provider: 'openai', reasoning_level: 'high' },
    workspace: { cwd: process.cwd() },
    usage: { context: { context_window_size: 400000, used_tokens: 168000, used_percentage: 42 } },
  },
};

const isMain = process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
  if (process.argv.includes('--sample')) {
    const git = await gitStatus(process.cwd());
    process.stdout.write(toAnsi(render(SAMPLE, git)) + '\n');
  } else {
    serve();
  }
}
