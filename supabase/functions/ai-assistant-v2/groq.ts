// Groq (OpenAI chat format) spoken through the Gemini shapes the rest of the
// assistant uses: requests are translated on the way out, chunks on the way in.

type Row = Record<string, unknown>;

export const GROQ_MODELS = ['openai/gpt-oss-120b', 'openai/gpt-oss-20b'];
const GROQ_URL = 'https://api.groq.com/openai/v1/chat/completions';

/** Lets Gemini accept a tool call it did not write itself. */
const FOREIGN_SIGNATURE = 'skip_thought_signature_validator';

/** Gemini schemas say 'OBJECT', JSON Schema says 'object'. */
function lowerTypes(v: unknown): unknown {
  if (Array.isArray(v)) return v.map(lowerTypes);
  if (!v || typeof v !== 'object') return v;
  return Object.fromEntries(
    Object.entries(v as Row).map(([k, x]) => [
      k,
      k === 'type' && typeof x === 'string' ? x.toLowerCase() : lowerTypes(x),
    ]),
  );
}

function toMessages(system: string, contents: Row[]): Row[] {
  const out: Row[] = [{ role: 'system', content: system }];
  let round = 0;
  for (const c of contents) {
    const parts = (c.parts as Row[]) ?? [];
    const text = parts
      .filter((p) => typeof p.text === 'string' && !p.thought)
      .map((p) => p.text)
      .join('');
    const calls = parts.filter((p) => p.functionCall).map((p) => p.functionCall as Row);
    const replies = parts.filter((p) => p.functionResponse).map((p) => p.functionResponse as Row);
    if (calls.length > 0) {
      round++;
      out.push({
        role: 'assistant',
        content: text || null,
        tool_calls: calls.map((f, i) => ({
          id: `call_${round}_${i}`,
          type: 'function',
          function: { name: f.name, arguments: JSON.stringify(f.args ?? {}) },
        })),
      });
    } else if (replies.length > 0) {
      replies.forEach((f, i) =>
        out.push({
          role: 'tool',
          tool_call_id: `call_${round}_${i}`,
          content: JSON.stringify((f.response as Row)?.result ?? null),
        }));
    } else if (text) {
      out.push({ role: c.role === 'model' ? 'assistant' : 'user', content: text });
    }
  }
  return out;
}

export interface GroqAsk {
  model: string;
  apiKey: string;
  system: string;
  contents: Row[];
  tools?: Row[];
  stream: boolean;
  json?: boolean;
  signal: AbortSignal;
}

export function groqRequest(a: GroqAsk): [string, RequestInit] {
  const declarations = (a.tools ?? []).flatMap((t) => (t.functionDeclarations as Row[]) ?? []);
  return [
    GROQ_URL,
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${a.apiKey}` },
      signal: a.signal,
      body: JSON.stringify({
        model: a.model,
        messages: toMessages(a.system, a.contents),
        stream: a.stream,
        temperature: 0.2,
        // Counted against the per-minute limit, so no larger than needed.
        max_completion_tokens: 1500,
        ...(a.model.startsWith('openai/gpt-oss')
          ? { reasoning_effort: 'low', include_reasoning: false }
          : {}),
        ...(a.json ? { response_format: { type: 'json_object' } } : {}),
        ...(declarations.length > 0
          ? {
              tool_choice: 'auto',
              tools: declarations.map((d) => ({
                type: 'function',
                function: {
                  name: d.name,
                  description: d.description,
                  parameters: lowerTypes(d.parameters),
                },
              })),
            }
          : {}),
      }),
    },
  ];
}

const chunk = (parts: Row[]): Row => ({ candidates: [{ content: { role: 'model', parts } }] });

/** Text passes straight through; tool calls are sent once they are complete. */
export async function* groqChunks(events: AsyncGenerator<Row>): AsyncGenerator<Row> {
  const calls = new Map<number, { name: string; args: string }>();
  for await (const e of events) {
    if (e.error) throw new Error(String((e.error as Row).message ?? 'stream error'));
    const delta = ((e.choices as Row[])?.[0]?.delta ?? {}) as Row;
    if (typeof delta.content === 'string' && delta.content) {
      yield chunk([{ text: delta.content }]);
    }
    for (const t of (delta.tool_calls as Row[]) ?? []) {
      const i = Number(t.index ?? 0);
      const f = (t.function ?? {}) as Row;
      const call = calls.get(i) ?? { name: '', args: '' };
      call.name ||= String(f.name ?? '');
      call.args += String(f.arguments ?? '');
      calls.set(i, call);
    }
  }
  if (calls.size === 0) return;
  yield chunk(
    [...calls.entries()]
      .sort(([a], [b]) => a - b)
      .map(([, c], i) => ({
        functionCall: { name: c.name, args: JSON.parse(c.args || '{}') },
        ...(i === 0 ? { thoughtSignature: FOREIGN_SIGNATURE } : {}),
      })),
  );
}

export const groqText = (response: Row): string =>
  String((((response.choices as Row[])?.[0]?.message ?? {}) as Row).content ?? '');

// ---- Speed and Bengali check for the Super Admin. No family data is used.

const SAMPLES: Array<{ say: string; taka: number; kind: string }> = [
  { say: 'বাজারে আড়াই হাজার টাকা খরচ করলাম', taka: 2500, kind: 'EXPENSE' },
  { say: 'বেতন পেলাম দেড় লাখ টাকা', taka: 150000, kind: 'INCOME' },
  { say: 'রিকশা ভাড়া পৌনে দুইশো', taka: 175, kind: 'EXPENSE' },
  { say: 'ওষুধ কিনলাম সাড়ে চারশো টাকার', taka: 450, kind: 'EXPENSE' },
  { say: 'বিকাশ থেকে ব্যাংকে পাঁচ হাজার পাঠালাম', taka: 5000, kind: 'TRANSFER' },
];
export const SAMPLE_COUNT = SAMPLES.length;
export const SAMPLE_SYSTEM =
  'Read each numbered Bengali sentence. Return only JSON: {"items":[{"taka":number,"kind":"EXPENSE|INCOME|TRANSFER"}]} with one item per sentence, in order.';
export const SAMPLE_PROMPT = SAMPLES.map((s, i) => `${i + 1}. ${s.say}`).join('\n');

export function scoreSamples(answer: Row | null): number {
  const items = (answer?.items as Row[]) ?? [];
  return SAMPLES.filter(
    (s, i) => Number(items[i]?.taka) === s.taka && items[i]?.kind === s.kind,
  ).length;
}
