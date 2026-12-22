import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import {
  type ApiKey,
  askJson,
  type Attempt,
  type Backup,
  type Content,
  converse,
  GeminiError,
  Health,
  type Part,
  repairData,
} from './gemini.ts';
import {
  GROQ_MODELS,
  SAMPLE_COUNT,
  SAMPLE_PROMPT,
  SAMPLE_SYSTEM,
  scoreSamples,
} from './groq.ts';
import {
  buildSnapshot,
  Codes,
  instructions,
  type LedgerContext,
  resolveData,
  type Row,
  runTool,
  shiftMonth,
  TOOL_DECLARATIONS,
} from './ledger.ts';

// AI assistant v2 (PLAN #20-#22). Streams server-sent events:
//   {type:'delta',text} {type:'tools',names} {type:'reset'}
//   {type:'done',...payload} {type:'error',code}
// All family data is read as the signed-in user, so RLS applies. It never
// writes ledger data: the app saves an action only after the user confirms.

const cors: Record<string, string> = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const MODELS = [
  'gemini-3.5-flash-lite',
  'gemini-2.5-flash-lite',
  'gemini-3.5-flash',
  'gemini-2.5-flash',
];
const health = new Health();

declare const EdgeRuntime: { waitUntil(p: Promise<unknown>): void } | undefined;

const fail = (code: string, status: number): Response =>
  new Response(JSON.stringify({ error: code }), {
    status,
    headers: { ...cors, 'Content-Type': 'application/json' },
  });

function dhakaToday(): string {
  return new Date(Date.now() + 6 * 3_600_000).toISOString().slice(0, 10);
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return fail('METHOD_NOT_ALLOWED', 405);
  const started = Date.now();
  const auth = req.headers.get('Authorization') ?? '';
  if (!auth.startsWith('Bearer ')) return fail('UNAUTHORIZED', 401);

  let body: Row;
  try {
    body = (await req.json()) as Row;
  } catch {
    return fail('INVALID_JSON', 400);
  }
  const text = String(body.text ?? '').trim().slice(0, 4000);
  const audio = String(body.audio_base64 ?? '').trim();
  const image = String(body.image_base64 ?? '').trim();
  const speedTest = body.action === 'speed_test';
  if (!speedTest && !text && !audio && !image) return fail('EMPTY_MESSAGE', 400);

  const url = Deno.env.get('SUPABASE_URL') ?? '';
  const user = createClient(url, Deno.env.get('SUPABASE_ANON_KEY') ?? '', {
    global: { headers: { Authorization: auth } },
  });
  const admin = createClient(url, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '');

  const [{ data: who }, { data: memberRows }, { data: keyRows }, { data: groqRow }] = await Promise.all([
    user.auth.getUser(auth.slice(7)),
    user
      .from('family_members')
      .select('id, family_id, user_id, display_name, role, families(name, currency_symbol)')
      .eq('is_active', true)
      .order('joined_at'),
    admin
      .from('app_ai_api_keys')
      .select('id, api_key, cooldown_until')
      .eq('is_active', true)
      .order('priority_order'),
    admin
      .from('app_ai_backup_provider')
      .select('api_key, is_active, use_first')
      .eq('provider', 'GROQ')
      .maybeSingle(),
  ]);
  if (!who?.user) return fail('UNAUTHORIZED', 401);

  const seen = new Set<string>();
  const ready: ApiKey[] = [];
  const resting: ApiKey[] = [];
  for (const k of keyRows ?? []) {
    const apiKey = String(k.api_key ?? '').trim();
    if (apiKey.length < 10 || seen.has(apiKey)) continue;
    seen.add(apiKey);
    const cooling = Date.parse(String(k.cooldown_until ?? '')) > started;
    (cooling ? resting : ready).push({ id: String(k.id), apiKey });
  }
  const envKey = (Deno.env.get('GEMINI_API_KEY') ?? '').trim();
  if (envKey.length >= 10 && !seen.has(envKey)) ready.push({ id: null, apiKey: envKey });
  const keys = ready.length > 0 ? ready : resting;
  const groqKey: ApiKey | null = groqRow
    ? { id: 'groq', apiKey: String(groqRow.api_key), provider: 'GROQ' }
    : null;

  if (speedTest) {
    const { data: isAdmin } = await user.rpc('is_app_admin');
    if (isAdmin !== true) return fail('FORBIDDEN', 403);
    const targets: Array<[string, ApiKey]> = [
      ...(keys[0] ? MODELS.slice(0, 2).map((m): [string, ApiKey] => [m, keys[0]]) : []),
      ...(groqKey ? GROQ_MODELS.map((m): [string, ApiKey] => [m, groqKey]) : []),
    ];
    const results = await Promise.all(
      targets.map(async ([model, key]) => {
        const at = Date.now();
        try {
          const answer = await askJson(
            model, key, SAMPLE_SYSTEM,
            [{ role: 'user', parts: [{ text: SAMPLE_PROMPT }] }],
            fetch, 25000,
          );
          return { model, ms: Date.now() - at, correct: scoreSamples(answer) };
        } catch (e) {
          return {
            model,
            ms: Date.now() - at,
            status: e instanceof GeminiError ? e.status : 502,
            error: String((e as Error)?.message ?? e).replace(/\s+/g, ' ').slice(0, 200),
          };
        }
      }),
    );
    return new Response(JSON.stringify({ total: SAMPLE_COUNT, results }), {
      headers: { ...cors, 'Content-Type': 'application/json' },
    });
  }

  const me = (memberRows ?? []).find((m) => m.user_id === who.user.id);
  if (!me) return fail('NO_ACTIVE_FAMILY', 403);
  // Voice and photos stay with Gemini: the backup reads text only.
  const backup: Backup | undefined =
    groqKey && groqRow?.is_active && !audio && !image
      ? { key: groqKey, first: groqRow.use_first === true }
      : undefined;
  if (keys.length === 0 && !backup) return fail('GEMINI_API_KEY_NOT_CONFIGURED', 503);

  const familyId = String(me.family_id);
  const family = (Array.isArray(me.families) ? me.families[0] : me.families) as Row;
  const today = /^\d{4}-\d{2}-\d{2}$/.test(String(body.today)) ? String(body.today) : dhakaToday();
  const month = today.slice(0, 7);
  const bengali = body.locale !== 'en';
  const requestId = crypto.randomUUID();
  const attempts: Attempt[] = [];

  const rpc = async (name: string, params: Row): Promise<unknown> => {
    const { data, error } = await user.rpc(name, params);
    if (error) throw new Error(`${name}: ${error.message}`);
    return data;
  };
  const select = async (table: string): Promise<Row[]> => {
    let q = user.from(table).select('*').eq('family_id', familyId);
    if (table === 'shopping_lists') q = q.eq('status', 'OPEN');
    if (table === 'dream_goals') q = q.eq('is_archived', false);
    const { data, error } = await q.limit(300);
    if (error) throw new Error(`${table}: ${error.message}`);
    return (data ?? []) as Row[];
  };
  const ctx: LedgerContext = { familyId, today, codes: new Codes(), rpc, select };

  const encoder = new TextEncoder();
  let open = true;
  const stream = new ReadableStream<Uint8Array>({
    cancel() {
      open = false;
    },
    start(controller) {
      const send = (event: Row) => {
        if (!open) return;
        try {
          controller.enqueue(encoder.encode(`data: ${JSON.stringify(event)}\n\n`));
        } catch {
          open = false;
        }
      };

      const work = (async () => {
        let firstTokenMs: number | null = null;
        let ok = false;
        let model: string | null = null;
        let tools: string[] = [];
        let errorCode: string | null = null;
        try {
          const [accountRes, dash, prev, budgets, recent, dues, goals, used] = await Promise.all([
            user
              .from('accounts')
              .select('id, name, account_type, subtype, owner_member_id')
              .eq('family_id', familyId)
              .eq('is_archived', false)
              .eq('is_system', false)
              .order('sort_order')
              .limit(300),
            rpc('get_dashboard_summary', { p_family_id: familyId, p_year_month: month }),
            rpc('get_dashboard_summary', { p_family_id: familyId, p_year_month: shiftMonth(month, -1) }),
            rpc('get_monthly_budgets', { p_family_id: familyId, p_year_month: month }),
            rpc('assistant_search_entries', { p_family_id: familyId, p_limit: 10 }),
            rpc('list_personal_dues', { p_family_id: familyId }),
            select('dream_goals'),
            backup
              ? rpc('assistant_totals', {
                  p_family_id: familyId,
                  p_from: `${shiftMonth(month, -5)}-01`,
                  p_to: today,
                  p_group: 'CATEGORY',
                })
              : null,
          ]);
          if (accountRes.error) throw new Error(accountRes.error.message);

          const rules = instructions({
            family: String(family?.name ?? ''),
            caller: String(me.display_name ?? ''),
            role: String(me.role ?? 'MEMBER'),
            symbol: String(family?.currency_symbol ?? '৳'),
            today,
            weekday: new Date(`${today}T00:00:00Z`).toLocaleDateString('en-US', {
              weekday: 'long',
              timeZone: 'UTC',
            }),
            bengali,
          });
          const snapshot = buildSnapshot(ctx, {
            accounts: (accountRes.data ?? []) as Row[],
            members: (memberRows ?? []).filter((m) => m.family_id === familyId) as Row[],
            callerId: String(me.id),
            dash: (dash ?? {}) as Row,
            prev: (prev ?? {}) as Row,
            budgets: (budgets ?? {}) as Row,
            recent: (recent ?? {}) as Row,
            dues: (dues ?? []) as Row[],
            goals,
            usedNames: used
              ? new Set(((used as Row).groups as Row[]).map((g) => String(g.label)))
              : undefined,
            question: text,
          });
          const system = `${rules}\n\n${snapshot.full}`;
          const compactSystem = `${rules}\n\n${snapshot.short}`;

          const contents: Content[] = [];
          for (const h of (Array.isArray(body.history) ? (body.history as Row[]) : []).slice(-8)) {
            const t = String(h?.text ?? '').trim().slice(0, 900);
            const role = h?.role === 'user' ? 'user' : 'model';
            if (!t || (contents.length === 0 && role === 'model')) continue;
            contents.push({ role, parts: [{ text: t }] });
          }
          const parts: Part[] = [];
          if (audio) {
            parts.push({
              inlineData: { mimeType: String(body.audio_mime_type || 'audio/wav'), data: audio },
            });
          }
          if (image) {
            parts.push({
              inlineData: { mimeType: String(body.image_mime_type || 'image/jpeg'), data: image },
            });
          }
          parts.push({
            text:
              text ||
              (audio
                ? 'This is my voice message. Fill "transcript" and answer it.'
                : 'This is a receipt or bill photo. Prepare the matching entry.'),
          });
          contents.push({ role: 'user', parts });

          const heavy = Boolean(audio || image);
          const preferred = (Deno.env.get('GEMINI_MODEL') ?? '').trim();
          const result = await converse({
            system,
            contents,
            tools: [{ functionDeclarations: TOOL_DECLARATIONS }],
            models: [...new Set([preferred, ...MODELS].filter(Boolean))],
            keys,
            caller: { fetchFn: fetch, health, attempts },
            runTool: (c) => runTool(ctx, c.name, c.args),
            onDelta: (t) => {
              firstTokenMs ??= Date.now() - started;
              send({ type: 'delta', text: t });
            },
            onReset: () => send({ type: 'reset' }),
            onTools: (names) => send({ type: 'tools', names }),
            hedgeMs: heavy ? 7000 : backup ? 2500 : 3500,
            firstChunkMs: heavy ? 22000 : 14000,
            stallMs: 10000,
            totalMs: heavy ? 55000 : 45000,
            maxToolRounds: 3,
            backup,
            compactSystem,
          });
          model = result.model;
          tools = result.tools;
          let data = result.data;
          if (!data) {
            attempts.push({ model, key: 0, ms: 0, outcome: 'data_missing' });
            data = await repairData(
              result,
              result.key.provider === 'GROQ' ? compactSystem : system,
              fetch,
              8000,
            );
          }
          const payload = resolveData(ctx, data);
          if (!result.text && (payload.actions as Row[]).length === 0) {
            throw new GeminiError('empty answer', 502);
          }
          ok = true;
          send({
            type: 'done',
            request_id: requestId,
            model,
            reply_text: result.text,
            incomplete: !data,
            ...payload,
          });
        } catch (e) {
          const statuses = attempts.map((a) => a.status);
          errorCode = !(e instanceof GeminiError)
            ? 'SERVER_ERROR'
            : statuses.length > 0 && statuses.every((x) => x === 429)
              ? 'AI_QUOTA'
              : statuses.some((x) => x === 401 || x === 403)
                ? 'AI_KEY_REJECTED'
                : statuses.length > 0 && statuses.every((x) => x === 400 || x === 404)
                  ? 'AI_REQUEST_REJECTED'
                  : 'AI_BUSY';
          if (errorCode === 'SERVER_ERROR') {
            console.error('ai-assistant-v2', requestId, (e as Error)?.message);
          }
          send({ type: 'error', code: errorCode, request_id: requestId });
        } finally {
          if (open) {
            try {
              controller.close();
            } catch {
              // The client left already.
            }
          }
          open = false;
        }

        // Housekeeping after the answer has been delivered.
        const winner = attempts.filter((a) => a.outcome === 'first_token').at(-1);
        const usedKey = winner ? keys[winner.key - 1] : undefined;
        const bad = attempts.find(
          (a) => a.status === 401 || a.status === 403 || (!ok && a.status === 429),
        );
        const groqBad = attempts.find(
          (a) => a.key === keys.length + 1 && ['error', 'timeout'].includes(a.outcome),
        );
        const badKey = bad ? keys[bad.key - 1] : undefined;
        await Promise.allSettled([
          admin.from('ai_assistant_events').insert({
            id: requestId,
            family_id: familyId,
            user_id: who.user.id,
            input_kind: audio ? 'VOICE' : image ? 'PHOTO' : 'TEXT',
            ok,
            model,
            first_token_ms: firstTokenMs,
            total_ms: Date.now() - started,
            tools,
            attempts,
            error_code: errorCode,
          }),
          backup && attempts.some((a) => a.key === keys.length + 1)
            ? admin
                .from('app_ai_backup_provider')
                .update(
                  groqBad
                    ? {
                        last_error: `HTTP ${groqBad.status ?? ''}: ${groqBad.detail ?? groqBad.outcome}`.slice(0, 220),
                        last_error_at: new Date().toISOString(),
                      }
                    : { last_used_at: new Date().toISOString() },
                )
                .eq('provider', 'GROQ')
            : null,
          usedKey?.id ? admin.rpc('record_ai_key_usage', { p_key_id: usedKey.id }) : null,
          badKey?.id && badKey !== usedKey
            ? admin.rpc('record_ai_key_error', {
                p_key_id: badKey.id,
                p_error: `HTTP ${bad!.status}: ${bad!.detail ?? ''}`,
                p_http_status: bad!.status,
              })
            : null,
        ]);
      })();
      if (typeof EdgeRuntime !== 'undefined') EdgeRuntime.waitUntil(work);
    },
  });

  return new Response(stream, {
    headers: {
      ...cors,
      'Content-Type': 'text/event-stream; charset=utf-8',
      'Cache-Control': 'no-cache',
      'X-Accel-Buffering': 'no',
    },
  });
});
