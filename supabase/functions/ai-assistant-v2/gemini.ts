// Fast, resilient Gemini streaming: hedged starts, per-model health memory,
// mid-answer recovery and a text / DATA splitter. No Deno-only APIs, so it is
// unit tested with Node (supabase/functions/tests).

import { GROQ_MODELS, groqChunks, groqRequest, groqText } from './groq.ts';

export const DATA_MARK = '###DATA###';

export type Part = Record<string, unknown>;
export interface Content {
  role: string;
  parts: Part[];
}
export interface ApiKey {
  id: string | null;
  apiKey: string;
  provider?: 'GROQ';
}
/** A second provider for text questions; `first` puts it ahead of Gemini. */
export interface Backup {
  key: ApiKey;
  first: boolean;
}
export interface Attempt {
  model: string;
  key: number;
  ms: number;
  outcome: string;
  status?: number;
  detail?: string;
}
export interface Candidate {
  model: string;
  key: ApiKey;
  keyIndex: number;
}
export interface Timing {
  hedgeMs: number;
  firstChunkMs: number;
  stallMs: number;
  deadlineAt: number;
}

export class GeminiError extends Error {
  status: number;
  constructor(message: string, status: number) {
    super(message);
    this.status = status;
  }
}

/** Remembers, while this server instance is warm, what failed recently. */
export class Health {
  private until = new Map<string, number>();
  private noThinking = new Set<string>();

  private static slot(model: string, key: ApiKey): string {
    return `${model}|${key.id ?? 'env'}`;
  }
  cool(model: string, key: ApiKey, ms: number, now = Date.now()): void {
    this.until.set(Health.slot(model, key), now + ms);
  }
  ok(model: string, key: ApiKey): void {
    this.until.delete(Health.slot(model, key));
  }
  isCool(model: string, key: ApiKey, now = Date.now()): boolean {
    return (this.until.get(Health.slot(model, key)) ?? 0) > now;
  }
  thinkingAllowed(model: string): boolean {
    return !this.noThinking.has(model);
  }
  disableThinking(model: string): void {
    this.noThinking.add(model);
  }
}

/** Every model on a rotating key, healthy pairs first. */
export function buildCandidates(
  models: string[],
  keys: ApiKey[],
  health: Health,
  now = Date.now(),
  backup?: Backup,
): Candidate[] {
  const all: Candidate[] = [];
  for (let k = 0; k < keys.length; k++) {
    models.forEach((model, m) => {
      const keyIndex = (m + k) % keys.length;
      all.push({ model, key: keys[keyIndex], keyIndex });
    });
  }
  if (backup) {
    const [best, small] = GROQ_MODELS.map((model) => ({
      model,
      key: backup.key,
      keyIndex: keys.length,
    }));
    all.splice(backup.first ? 0 : 1, 0, best);
    all.splice(3, 0, small);
  }
  const healthy = all.filter((c) => !health.isCool(c.model, c.key, now));
  const cooling = all.filter((c) => health.isCool(c.model, c.key, now));
  return [...healthy, ...cooling];
}

export function thinkingConfig(model: string): Record<string, unknown> | undefined {
  if (/gemini-2\.5/.test(model)) return { thinkingBudget: 0 };
  if (/gemini-[3-9]/.test(model)) return { thinkingLevel: 'minimal' };
  return undefined;
}

/** Parses an SSE byte stream into JSON objects, whatever the chunk borders. */
export async function* sseJson(
  body: ReadableStream<Uint8Array>,
): AsyncGenerator<Record<string, unknown>> {
  const reader = body.getReader();
  const decoder = new TextDecoder();
  let buffer = '';
  try {
    while (true) {
      const { done, value } = await reader.read();
      buffer += done ? decoder.decode() + '\n' : decoder.decode(value, { stream: true });
      let nl = buffer.indexOf('\n');
      while (nl >= 0) {
        const line = buffer.slice(0, nl).trim();
        buffer = buffer.slice(nl + 1);
        if (line.startsWith('data:')) {
          const raw = line.slice(5).trim();
          if (raw && raw !== '[DONE]') {
            yield JSON.parse(raw) as Record<string, unknown>;
          }
        }
        nl = buffer.indexOf('\n');
      }
      if (done) return;
    }
  } finally {
    reader.cancel().catch(() => {});
  }
}

function partsOf(chunk: Record<string, unknown>): Part[] {
  const cands = chunk.candidates as Array<Record<string, unknown>> | undefined;
  const content = cands?.[0]?.content as Record<string, unknown> | undefined;
  return (content?.parts as Part[] | undefined) ?? [];
}

function withTimeout<T>(p: Promise<T>, ms: number, label: string): Promise<T> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  const timeout = new Promise<never>((_, reject) => {
    timer = setTimeout(() => reject(new GeminiError(label, 504)), Math.max(0, ms));
  });
  return Promise.race([p, timeout]).finally(() => clearTimeout(timer));
}

export interface OpenStream {
  candidate: Candidate;
  first: Part[];
  rest: AsyncGenerator<Record<string, unknown>>;
  abort: () => void;
}

export interface Caller {
  fetchFn: typeof fetch;
  health: Health;
  attempts: Attempt[];
}

const endpoint = (model: string, method: string) =>
  `https://generativelanguage.googleapis.com/v1beta/models/${model}:${method}`;

const allowsTools = (body: Record<string, unknown>): boolean =>
  (body.toolConfig as { functionCallingConfig?: { mode?: string } } | undefined)
    ?.functionCallingConfig?.mode !== 'NONE';

/** Opens one stream and waits until it has produced real content. */
async function openStream(
  c: Candidate,
  body: Record<string, unknown>,
  caller: Caller,
  timing: Timing,
  controller: AbortController,
  compactSystem?: string,
): Promise<OpenStream> {
  const started = Date.now();
  const note = (outcome: string, status?: number, detail?: string) =>
    caller.attempts.push({
      model: c.model,
      key: c.keyIndex + 1,
      ms: Date.now() - started,
      outcome,
      ...(status ? { status } : {}),
      ...(detail ? { detail: detail.replace(/\s+/g, ' ').slice(0, 180) } : {}),
    });
  try {
    const budget = Math.min(timing.firstChunkMs, timing.deadlineAt - started);
    return await withTimeout(
      (async () => {
        for (let round = 0; round < 2; round++) {
          const groq = c.key.provider === 'GROQ';
          const thinking = !groq && caller.health.thinkingAllowed(c.model)
            ? thinkingConfig(c.model)
            : undefined;
          const res = await caller.fetchFn(...(groq
            ? groqRequest({
                model: c.model,
                apiKey: c.key.apiKey,
                system: compactSystem ?? '',
                contents: body.contents as Record<string, unknown>[],
                tools: allowsTools(body) ? (body.tools as Record<string, unknown>[]) : [],
                stream: true,
                signal: controller.signal,
              })
            : [`${endpoint(c.model, 'streamGenerateContent')}?alt=sse`,
            {
              method: 'POST',
              headers: {
                'Content-Type': 'application/json',
                'x-goog-api-key': c.key.apiKey,
              },
              signal: controller.signal,
              body: JSON.stringify({
                ...body,
                generationConfig: {
                  ...(body.generationConfig as Record<string, unknown>),
                  ...(thinking ? { thinkingConfig: thinking } : {}),
                },
              }),
            }] as [string, RequestInit]));
          if (res.status === 400 && thinking) {
            await res.text().catch(() => '');
            caller.health.disableThinking(c.model);
            continue;
          }
          if (!res.ok || !res.body) {
            throw new GeminiError(await res.text().catch(() => ''), res.status || 502);
          }
          const rest = groq ? groqChunks(sseJson(res.body)) : sseJson(res.body);
          while (true) {
            const next = await rest.next();
            if (next.done) throw new GeminiError('empty answer', 502);
            const parts = partsOf(next.value).filter(
              (p) => p.functionCall || (typeof p.text === 'string' && p.text && !p.thought),
            );
            if (parts.length > 0) {
              caller.health.ok(c.model, c.key);
              note('first_token');
              return { candidate: c, first: partsOf(next.value), rest, abort: () => controller.abort() };
            }
          }
        }
        throw new GeminiError('rejected request', 400);
      })(),
      budget,
      'no answer in time',
    );
  } catch (e) {
    const status = e instanceof GeminiError ? e.status : 502;
    if (controller.signal.aborted) {
      note('cancelled');
    } else {
      controller.abort();
      note(status === 504 ? 'timeout' : 'error', status, String((e as Error)?.message ?? e));
      const cool = status === 404 ? 3_600_000 : status === 429 || status === 413 ? 60_000 : status === 401 || status === 403 ? 600_000 : 45_000;
      if (status !== 400) caller.health.cool(c.model, c.key, cool);
    }
    throw e;
  }
}

/**
 * Starts the first candidate; if it is silent for `hedgeMs`, starts the next
 * one beside it; if it fails, starts the next at once. First to speak wins.
 */
export function raceStream(
  queue: Candidate[],
  body: Record<string, unknown>,
  caller: Caller,
  timing: Timing,
  compactSystem?: string,
): Promise<OpenStream> {
  return new Promise((resolve, reject) => {
    const running = new Set<AbortController>();
    let settled = false;
    let hedge: ReturnType<typeof setTimeout> | undefined;
    let lastError: unknown = new GeminiError('no model available', 503);

    const launch = () => {
      clearTimeout(hedge);
      if (settled) return;
      const c = Date.now() < timing.deadlineAt ? queue.shift() : undefined;
      if (!c) {
        if (running.size === 0) {
          settled = true;
          reject(lastError);
        }
        return;
      }
      const controller = new AbortController();
      running.add(controller);
      openStream(c, body, caller, timing, controller, compactSystem).then(
        (stream) => {
          running.delete(controller);
          if (settled) {
            controller.abort();
            return;
          }
          settled = true;
          clearTimeout(hedge);
          running.forEach((other) => other.abort());
          resolve(stream);
        },
        (e) => {
          running.delete(controller);
          if (settled) return;
          lastError = e;
          launch();
        },
      );
      if (queue.length > 0) hedge = setTimeout(launch, timing.hedgeMs);
    };
    launch();
  });
}

/** Separates the visible reply from the trailing `###DATA###{json}`. */
export class ReplySplitter {
  private pending = '';
  private marked = false;
  text = '';
  data = '';

  push(chunk: string): string {
    if (this.marked) {
      this.data += chunk;
      return '';
    }
    this.pending += chunk;
    const at = this.pending.indexOf(DATA_MARK);
    let out: string;
    if (at >= 0) {
      out = this.pending.slice(0, at);
      this.data = this.pending.slice(at + DATA_MARK.length);
      this.marked = true;
      this.pending = '';
    } else {
      let keep = Math.min(DATA_MARK.length - 1, this.pending.length);
      while (keep > 0 && !DATA_MARK.startsWith(this.pending.slice(-keep))) keep--;
      out = this.pending.slice(0, this.pending.length - keep);
      this.pending = this.pending.slice(this.pending.length - keep);
    }
    this.text += out;
    return out;
  }

  finish(): string {
    const out = this.marked ? '' : this.pending;
    this.pending = '';
    this.text += out;
    return out;
  }
}

/** Reads the first balanced JSON object, tolerating fences and extra text. */
export function parseData(raw: string): Record<string, unknown> | null {
  const start = raw.indexOf('{');
  if (start < 0) return null;
  let depth = 0;
  let inString = false;
  for (let i = start; i < raw.length; i++) {
    const ch = raw[i];
    if (inString) {
      if (ch === '\\') i++;
      else if (ch === '"') inString = false;
    } else if (ch === '"') inString = true;
    else if (ch === '{') depth++;
    else if (ch === '}' && --depth === 0) {
      try {
        const v = JSON.parse(raw.slice(start, i + 1));
        return v && typeof v === 'object' ? (v as Record<string, unknown>) : null;
      } catch {
        return null;
      }
    }
  }
  return null;
}

export interface ToolCall {
  name: string;
  args: Record<string, unknown>;
}
export interface ConversationInput {
  system: string;
  contents: Content[];
  tools: unknown[];
  models: string[];
  keys: ApiKey[];
  caller: Caller;
  runTool: (call: ToolCall) => Promise<unknown>;
  onDelta: (text: string) => void;
  onReset: () => void;
  onTools: (names: string[]) => void;
  hedgeMs: number;
  firstChunkMs: number;
  stallMs: number;
  totalMs: number;
  maxToolRounds: number;
  backup?: Backup;
  /** Shorter system text for the backup's small per-minute limit. */
  compactSystem?: string;
}
export interface ConversationResult {
  text: string;
  data: Record<string, unknown> | null;
  model: string;
  key: ApiKey;
  tools: string[];
  contents: Content[];
}

/** Full exchange: stream, run read-only tools, stream again, split the data. */
export async function converse(input: ConversationInput): Promise<ConversationResult> {
  const deadlineAt = Date.now() + input.totalMs;
  const contents = [...input.contents];
  const usedTools: string[] = [];
  let recoveries = 0;
  let winner: Candidate | undefined;

  for (let round = 0; ; round++) {
    const allowTools = round < input.maxToolRounds;
    const body = {
      systemInstruction: { parts: [{ text: input.system }] },
      contents,
      tools: input.tools,
      toolConfig: { functionCallingConfig: { mode: allowTools ? 'AUTO' : 'NONE' } },
      generationConfig: { temperature: 0.2, maxOutputTokens: 4096 },
    };
    let queue = buildCandidates(
      input.models, input.keys, input.caller.health, Date.now(), input.backup,
    );
    if (winner && !input.caller.health.isCool(winner.model, winner.key)) {
      // Thought signatures belong to the model that wrote them: stay with it.
      const w = winner;
      queue = [w, ...queue.filter((c) => c.model !== w.model || c.keyIndex !== w.keyIndex)];
    }
    const stream = await raceStream(queue, body, input.caller, {
      hedgeMs: input.hedgeMs,
      firstChunkMs: input.firstChunkMs,
      stallMs: input.stallMs,
      deadlineAt,
    }, input.compactSystem);
    winner = stream.candidate;
    const splitter = new ReplySplitter();
    const modelParts: Part[] = [];
    const take = (parts: Part[]) => {
      for (const p of parts) {
        modelParts.push(p);
        if (typeof p.text === 'string' && !p.thought) {
          const out = splitter.push(p.text);
          if (out) input.onDelta(out);
        }
      }
    };

    try {
      take(stream.first);
      while (true) {
        const next = await withTimeout(
          stream.rest.next(),
          Math.min(input.stallMs, deadlineAt - Date.now()),
          'answer stopped midway',
        );
        if (next.done) break;
        take(partsOf(next.value));
      }
    } catch (e) {
      stream.abort();
      input.caller.attempts.push({
        model: stream.candidate.model,
        key: stream.candidate.keyIndex + 1,
        ms: 0,
        outcome: 'broken_midway',
        detail: String((e as Error)?.message ?? e).slice(0, 180),
      });
      input.caller.health.cool(stream.candidate.model, stream.candidate.key, 45_000);
      if (recoveries++ >= 1 || Date.now() >= deadlineAt) throw e;
      input.onReset();
      round--;
      continue;
    }

    const calls = modelParts
      .filter((p) => p.functionCall)
      .map((p) => p.functionCall as { id?: string; name: string; args?: Record<string, unknown> });
    if (calls.length > 0 && allowTools) {
      input.onReset();
      input.onTools(calls.map((c) => c.name));
      usedTools.push(...calls.map((c) => c.name));
      const results = await Promise.all(
        calls.map(async (c) => {
          try {
            return await input.runTool({ name: c.name, args: c.args ?? {} });
          } catch (e) {
            return { error: String((e as Error)?.message ?? e).slice(0, 200) };
          }
        }),
      );
      // Parts go back exactly as received: they carry thought signatures.
      contents.push({ role: 'model', parts: modelParts });
      contents.push({
        role: 'user',
        parts: calls.map((c, i) => ({
          functionResponse: {
            ...(c.id ? { id: c.id } : {}),
            name: c.name,
            response: { result: results[i] },
          },
        })),
      });
      continue;
    }

    const tail = splitter.finish();
    if (tail) input.onDelta(tail);
    contents.push({ role: 'model', parts: modelParts });
    return {
      text: splitter.text.trim(),
      data: parseData(splitter.data),
      model: stream.candidate.model,
      key: stream.candidate.key,
      tools: usedTools,
      contents,
    };
  }
}

/** One short JSON-only question to one model. Throws with the real reason. */
export async function askJson(
  model: string,
  key: ApiKey,
  system: string,
  contents: Content[],
  fetchFn: typeof fetch,
  timeoutMs: number,
): Promise<Record<string, unknown> | null> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  const groq = key.provider === 'GROQ';
  try {
    const res = await fetchFn(...(groq
      ? groqRequest({
          model, apiKey: key.apiKey, system, contents: contents as unknown as Record<string, unknown>[],
          stream: false, json: true, signal: controller.signal,
        })
      : [endpoint(model, 'generateContent'), {
          method: 'POST',
          headers: { 'Content-Type': 'application/json', 'x-goog-api-key': key.apiKey },
          signal: controller.signal,
          body: JSON.stringify({
            systemInstruction: { parts: [{ text: system }] },
            contents,
            generationConfig: { temperature: 0, responseMimeType: 'application/json' },
          }),
        }] as [string, RequestInit]));
    if (!res.ok) throw new GeminiError(await res.text().catch(() => ''), res.status);
    const json = await res.json();
    return parseData(
      groq ? groqText(json) : partsOf(json).map((p) => String(p.text ?? '')).join(''),
    );
  } catch (e) {
    if (controller.signal.aborted) throw new GeminiError('no answer in time', 504);
    throw e;
  } finally {
    clearTimeout(timer);
  }
}

/** Used when the DATA block is missing or broken. */
export async function repairData(
  result: ConversationResult,
  system: string,
  fetchFn: typeof fetch,
  timeoutMs: number,
): Promise<Record<string, unknown> | null> {
  try {
    return await askJson(
      result.model,
      result.key,
      system,
      [
        ...result.contents.filter((c) =>
          c.parts.every((p) => !p.functionCall && !p.functionResponse)),
        { role: 'user', parts: [{ text: 'Return only the DATA JSON object for your last reply.' }] },
      ],
      fetchFn,
      timeoutMs,
    );
  } catch {
    return null;
  }
}
