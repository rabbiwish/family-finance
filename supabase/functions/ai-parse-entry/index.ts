import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const corsHeaders: Record<string, string> = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers':
    'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

function jsonResponse(payload: unknown, status = 200): Response {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

interface AccountRef {
  id: string;
  name: string;
  type: string;
  subtype: string;
  group?: string | null;
}

interface MemberRef {
  id: string;
  name: string;
}

interface ParseRequestBody {
  audio_base64?: string;
  audio_mime_type?: string;
  image_base64?: string;
  image_mime_type?: string;
  text?: string;
  today?: string;
  locale?: string;
  accounts?: AccountRef[];
  members?: MemberRef[];
}

const RESPONSE_SCHEMA = {
  type: 'OBJECT',
  properties: {
    transcript: { type: 'STRING' },
    entries: {
      type: 'ARRAY',
      items: {
        type: 'OBJECT',
        properties: {
          tx_kind: { type: 'STRING', enum: ['EXPENSE', 'INCOME', 'TRANSFER'] },
          amount_paisa: { type: 'INTEGER' },
          fee_paisa: { type: 'INTEGER' },
          from_code: { type: 'STRING' },
          to_code: { type: 'STRING' },
          cat_code: { type: 'STRING' },
          member_code: { type: 'STRING' },
          entry_date: { type: 'STRING' },
          note: { type: 'STRING' },
          summary: { type: 'STRING' },
          splits: {
            type: 'ARRAY',
            items: {
              type: 'OBJECT',
              properties: {
                code: { type: 'STRING' },
                amount_paisa: { type: 'INTEGER' },
              },
              required: ['code', 'amount_paisa'],
            },
          },
        },
        required: [
          'tx_kind',
          'amount_paisa',
          'fee_paisa',
          'from_code',
          'to_code',
          'cat_code',
          'member_code',
          'entry_date',
          'note',
          'summary',
          'splits',
        ],
      },
    },
  },
  required: ['transcript', 'entries'],
};

interface CodeMaps {
  prompt: string;
  accountByCode: Map<string, string>;
  memberByCode: Map<string, string>;
}

/**
 * Replaces 36-char UUIDs with ultra-compact codes (`W1`, `E1`, `I1`, `M1`)
 * to cut prompt & output tokens by ~70% for 1-2s latency.
 */
function buildCompactPrompt(body: ParseRequestBody): CodeMaps {
  const today = body.today || new Date().toISOString().slice(0, 10);
  const locale = body.locale === 'en' ? 'English' : 'Bengali';
  const accounts = (body.accounts ?? []).slice(0, 220);
  const members = (body.members ?? []).slice(0, 30);

  const accountByCode = new Map<string, string>();
  const memberByCode = new Map<string, string>();

  const walletLines: string[] = [];
  const expenseGroups = new Map<string, string[]>();
  const incomeLines: string[] = [];
  const memberLines: string[] = [];

  let wIdx = 1;
  let eIdx = 1;
  let iIdx = 1;

  for (const a of accounts) {
    if (
      a.subtype === 'BANK' ||
      a.subtype === 'MFS' ||
      a.subtype === 'CASH' ||
      a.subtype === 'CREDIT_CARD'
    ) {
      const code = `W${wIdx++}`;
      accountByCode.set(code, a.id);
      walletLines.push(`${code}:${a.name}(${a.subtype})`);
    } else if (a.type === 'EXPENSE') {
      const code = `E${eIdx++}`;
      accountByCode.set(code, a.id);
      const group = (a.group ?? '').trim() || 'Other';
      const lines = expenseGroups.get(group) ?? [];
      lines.push(`${code}:${a.name}`);
      expenseGroups.set(group, lines);
    } else if (a.type === 'INCOME') {
      const code = `I${iIdx++}`;
      accountByCode.set(code, a.id);
      incomeLines.push(`${code}:${a.name}`);
    }
  }

  let mIdx = 1;
  for (const m of members) {
    const code = `M${mIdx++}`;
    memberByCode.set(code, m.id);
    memberLines.push(`${code}:${m.name}`);
  }

  const prompt = `Family Finance BD accounting parser. Today=${today}. Lang=${locale}.
Understand Bengali, Banglish, English voice/SMS/receipt photos & spoken Bengali numbers (আড়াই হাজার=250000, সাড়ে চারশো=45000).
Rules:
- Convert Taka to integer paisa (*100). Never use SMS Balance/phone or receipt VAT/change/cash-tendered as amount; for receipts ALWAYS use the final Net Payable / Grand Total.
- For receipt photos: set transcript to the shop/merchant name + short summary, note to "Merchant — key items", and pick the best matching Expense category code.
- Return ONLY codes from lists below ("" if unknown).
- cat_code must match WHAT was bought or paid for. If nothing fits, return "" (the user will choose). Never pick a transport category unless a fare, ride or fuel is mentioned.
- Grocery / গ্রোসারি / মুদি / বাজার / household supplies => the grocery category (মুদি বাজার); fresh vegetables, fish or meat => কাঁচাবাজার.
- EXPENSE: from_code=W*, cat_code=E*, to_code="".
- INCOME: to_code=W*, cat_code=I*, from_code="".
- TRANSFER (Cash Out/ATM/between wallets): from_code=W*, to_code=W* (CASH for Cash Out), fee_paisa=fee*100, cat_code="".
- Split payment (2+ wallets): fill splits=[{code,amount_paisa}] summing to outflow, from_code=first split. Else splits=[].
- Multiple expenses in one sentence -> multiple entries[].
- Dates from ${today}: আজ=${today}, গতকাল=yesterday, পরশু=-2d. Default=${today}.

Wallets: ${walletLines.join(', ')}
Expenses by group:
${[...expenseGroups].map(([group, lines]) => `[${group}] ${lines.join(', ')}`).join('\n')}
Incomes: ${incomeLines.join(', ')}
Members: ${memberLines.join(', ')}`;

  return { prompt, accountByCode, memberByCode };
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  if (req.method !== 'POST') {
    return jsonResponse({ error: 'Method not allowed' }, 405);
  }

  try {
    const authHeader = req.headers.get('Authorization') ?? '';
    if (!authHeader.startsWith('Bearer ')) {
      return jsonResponse({ error: 'Missing Authorization header' }, 401);
    }

    const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
    const supabaseAnonKey = Deno.env.get('SUPABASE_ANON_KEY') ?? '';
    const supabase = createClient(supabaseUrl, supabaseAnonKey, {
      global: { headers: { Authorization: authHeader } },
    });

    const { data: userData, error: userErr } = await supabase.auth.getUser();
    if (userErr || !userData?.user) {
      return jsonResponse({ error: 'Unauthorized' }, 401);
    }

    const supabaseServiceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
    const adminClient = supabaseServiceRoleKey
      ? createClient(supabaseUrl, supabaseServiceRoleKey)
      : null;

    interface KeyCandidate {
      id: string | null;
      label: string;
      apiKey: string;
      usageCount: number;
      isCoolingDown: boolean;
    }

    const readyPool: KeyCandidate[] = [];
    const coolingPool: KeyCandidate[] = [];
    const seenKeys = new Set<string>();
    const nowMs = Date.now();

    if (adminClient) {
      const { data: dbKeys } = await adminClient
        .from('app_ai_api_keys')
        .select('id, label, api_key, usage_count, cooldown_until')
        .eq('is_active', true)
        .order('priority_order', { ascending: true });

      if (Array.isArray(dbKeys)) {
        for (const row of dbKeys) {
          const k = String(row.api_key ?? '').trim();
          if (k.length >= 10 && !seenKeys.has(k)) {
            seenKeys.add(k);
            const cdMs = row.cooldown_until ? Date.parse(String(row.cooldown_until)) : 0;
            const isCoolingDown = Number.isFinite(cdMs) && cdMs > nowMs;
            const entry: KeyCandidate = {
              id: String(row.id),
              label: String(row.label ?? 'Key'),
              apiKey: k,
              usageCount: Number(row.usage_count ?? 0),
              isCoolingDown,
            };
            if (isCoolingDown) {
              coolingPool.push(entry);
            } else {
              readyPool.push(entry);
            }
          }
        }
      }
    }

    const envGeminiKey = (Deno.env.get('GEMINI_API_KEY') ?? '').trim();
    if (envGeminiKey.length >= 10 && !seenKeys.has(envGeminiKey)) {
      seenKeys.add(envGeminiKey);
      readyPool.push({
        id: null,
        label: 'ENV Fallback',
        apiKey: envGeminiKey,
        usageCount: 0,
        isCoolingDown: false,
      });
    }

    const keyPool: KeyCandidate[] = [...readyPool, ...coolingPool];

    if (keyPool.length === 0) {
      return jsonResponse(
        {
          error: 'GEMINI_API_KEY_NOT_CONFIGURED',
          message: 'No active Gemini API keys configured in Super Admin.',
        },
        503,
      );
    }

    const body = (await req.json()) as ParseRequestBody;
    const hasAudio =
      typeof body.audio_base64 === 'string' && body.audio_base64.trim().length > 0;
    const hasImage =
      typeof body.image_base64 === 'string' && body.image_base64.trim().length > 0;
    const hasText = typeof body.text === 'string' && body.text.trim().length > 0;

    if (!hasAudio && !hasImage && !hasText) {
      return jsonResponse({ error: 'Provide audio_base64, image_base64, or text' }, 400);
    }

    const { prompt, accountByCode, memberByCode } = buildCompactPrompt(body);
    const parts: unknown[] = [{ text: prompt }];

    if (hasAudio) {
      parts.push({
        inline_data: {
          mime_type: body.audio_mime_type || 'audio/wav',
          data: body.audio_base64!.trim(),
        },
      });
    }
    if (hasImage) {
      parts.push({
        inline_data: {
          mime_type: body.image_mime_type || 'image/jpeg',
          data: body.image_base64!.trim(),
        },
      });
    }
    if (hasText) {
      parts.push({ text: `INPUT:\n${body.text!.trim()}` });
    }

    const configuredModel = (Deno.env.get('GEMINI_MODEL') ?? '').trim();
    const candidateModels = configuredModel
      ? [
          configuredModel,
          'gemini-3.5-flash-lite',
          'gemini-2.5-flash-lite',
          'gemini-3.5-flash',
          'gemini-2.5-flash',
        ]
      : [
          'gemini-3.5-flash-lite',
          'gemini-2.5-flash-lite',
          'gemini-3.5-flash',
          'gemini-2.5-flash',
        ];
    const uniqueModels = [...new Set(candidateModels)];

    let lastErrorText = '';
    let lastStatus = 502;

    for (const candidate of keyPool) {
      let keyFailedAuthOrQuota = false;

      for (const model of uniqueModels) {
        const url = `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${encodeURIComponent(candidate.apiKey)}`;
        let geminiRes: Response;
        try {
          const controller = new AbortController();
          const timer = setTimeout(() => controller.abort(), 18000);
          try {
            geminiRes = await fetch(url, {
              method: 'POST',
              headers: { 'Content-Type': 'application/json' },
              signal: controller.signal,
              body: JSON.stringify({
                contents: [{ role: 'user', parts }],
                generationConfig: {
                  temperature: 0.1,
                  responseMimeType: 'application/json',
                  responseSchema: RESPONSE_SCHEMA,
                },
              }),
            });
          } finally {
            clearTimeout(timer);
          }
        } catch (fetchErr) {
          lastErrorText = `Network/timeout on ${model}: ${String(fetchErr).slice(0, 140)}`;
          lastStatus = 504;
          // Try next fallback model / next key seamlessly
          continue;
        }

        if (geminiRes.status === 404 || geminiRes.status >= 500) {
          lastErrorText = await geminiRes.text().catch(() => '');
          lastStatus = geminiRes.status;
          // Try next fallback model on 404 or transient 500/503 overload
          continue;
        }

        if (!geminiRes.ok) {
          lastErrorText = await geminiRes.text().catch(() => '');
          lastStatus = geminiRes.status;
          // On 429 (quota exhausted) or 401/403 (key invalid/blocked),
          // record error on this key and immediately fail over to next key!
          if (
            geminiRes.status === 429 ||
            geminiRes.status === 401 ||
            geminiRes.status === 403
          ) {
            keyFailedAuthOrQuota = true;
            if (adminClient && candidate.id) {
              const shortErr = `HTTP ${geminiRes.status}: ${lastErrorText.slice(0, 160)}`;
              try {
                await adminClient.rpc('record_ai_key_error', {
                  p_key_id: candidate.id,
                  p_error: shortErr,
                  p_http_status: geminiRes.status,
                });
              } catch {
                // best-effort telemetry
              }
            }
            break;
          }
          continue;
        }

        const geminiJson = await geminiRes.json();
        const textOut: string | undefined =
          geminiJson?.candidates?.[0]?.content?.parts?.[0]?.text;
        if (!textOut) {
          return jsonResponse({ error: 'Empty AI response', model }, 502);
        }

        // Record successful usage & daily quota on this key (best-effort).
        if (adminClient && candidate.id) {
          try {
            await adminClient.rpc('record_ai_key_usage', {
              p_key_id: candidate.id,
            });
          } catch {
            // best-effort telemetry
          }
        }

        const parsed = JSON.parse(textOut);
        const rawEntries = Array.isArray(parsed.entries) ? parsed.entries : [];

        const entries = rawEntries.map((e: Record<string, unknown>) => {
          const resolveAcc = (c: unknown): string => {
            const code = String(c ?? '').trim().toUpperCase();
            return accountByCode.get(code) ?? '';
          };
          const resolveMem = (c: unknown): string => {
            const code = String(c ?? '').trim().toUpperCase();
            return memberByCode.get(code) ?? '';
          };
          const rawSplits = Array.isArray(e.splits) ? e.splits : [];
          const funding_splits = rawSplits
            .map((s: Record<string, unknown>) => ({
              account_id: resolveAcc(s.code),
              amount_paisa: Number(s.amount_paisa ?? 0),
            }))
            .filter((s) => s.account_id.length > 0 && s.amount_paisa > 0);

          return {
            tx_kind: e.tx_kind ?? 'EXPENSE',
            amount_paisa: Number(e.amount_paisa ?? 0),
            fee_paisa: Number(e.fee_paisa ?? 0),
            from_account_id: resolveAcc(e.from_code),
            to_account_id: resolveAcc(e.to_code),
            category_id: resolveAcc(e.cat_code),
            attributed_member_id: resolveMem(e.member_code),
            entry_date: String(e.entry_date ?? ''),
            note: String(e.note ?? ''),
            summary: String(e.summary ?? ''),
            funding_splits,
          };
        });

        return jsonResponse({
          model,
          key_label: candidate.label,
          transcript: parsed.transcript ?? '',
          entries,
        });
      }

      if (!keyFailedAuthOrQuota && lastStatus < 500) {
        break;
      }
    }

    return jsonResponse(
      {
        error: 'GEMINI_REQUEST_FAILED',
        status: lastStatus,
        details: lastErrorText.slice(0, 600),
      },
      502,
    );
  } catch (err) {
    return jsonResponse(
      {
        error: 'INTERNAL_ERROR',
        message: err instanceof Error ? err.message : String(err),
      },
      500,
    );
  }
});
