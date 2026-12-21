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

interface HistoryTurn {
  role: 'user' | 'assistant';
  text: string;
}

interface AssistantRequestBody {
  text?: string;
  audio_base64?: string;
  audio_mime_type?: string;
  image_base64?: string;
  image_mime_type?: string;
  history?: HistoryTurn[];
  today?: string;
  locale?: string;
}

const RESPONSE_SCHEMA = {
  type: 'OBJECT',
  properties: {
    transcript: { type: 'STRING' },
    reply_text: { type: 'STRING' },
    highlights: {
      type: 'ARRAY',
      items: {
        type: 'OBJECT',
        properties: {
          label: { type: 'STRING' },
          value: { type: 'STRING' },
          tone: { type: 'STRING', enum: ['neutral', 'success', 'danger', 'info'] },
        },
        required: ['label', 'value', 'tone'],
      },
    },
    actions: {
      type: 'ARRAY',
      items: {
        type: 'OBJECT',
        properties: {
          action_type: {
            type: 'STRING',
            enum: [
              'TRANSACTION',
              'SHOPPING_LIST',
              'PROJECT',
              'PERSONAL_DUE',
              'DREAM_GOAL',
            ],
          },
          title: { type: 'STRING' },
          tx_kind: { type: 'STRING', enum: ['EXPENSE', 'INCOME', 'TRANSFER'] },
          amount_paisa: { type: 'INTEGER' },
          fee_paisa: { type: 'INTEGER' },
          from_code: { type: 'STRING' },
          to_code: { type: 'STRING' },
          cat_code: { type: 'STRING' },
          member_code: { type: 'STRING' },
          entry_date: { type: 'STRING' },
          note: { type: 'STRING' },
          due_action: {
            type: 'STRING',
            enum: ['LEND', 'BORROW', 'COLLECT', 'REPAY'],
          },
          person_name: { type: 'STRING' },
          emoji: { type: 'STRING' },
          shopping_items: {
            type: 'ARRAY',
            items: {
              type: 'OBJECT',
              properties: {
                name: { type: 'STRING' },
                quantity: { type: 'STRING' },
                cat_code: { type: 'STRING' },
                estimated_paisa: { type: 'INTEGER' },
              },
              required: ['name', 'quantity', 'cat_code', 'estimated_paisa'],
            },
          },
        },
        required: [
          'action_type',
          'title',
          'tx_kind',
          'amount_paisa',
          'fee_paisa',
          'from_code',
          'to_code',
          'cat_code',
          'member_code',
          'entry_date',
          'note',
          'due_action',
          'person_name',
          'emoji',
          'shopping_items',
        ],
      },
    },
  },
  required: ['transcript', 'reply_text', 'highlights', 'actions'],
};

function fmtTaka(paisa: number, symbol: string): string {
  const taka = Math.round(paisa / 100);
  return `${symbol}${taka.toLocaleString('en-US')}`;
}

function prevYearMonth(ym: string): string {
  const [yStr, mStr] = ym.split('-');
  let y = Number(yStr);
  let m = Number(mStr) - 1;
  if (m < 1) {
    m = 12;
    y -= 1;
  }
  return `${y}-${String(m).padStart(2, '0')}`;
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
    const supabaseServiceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';

    const userClient = createClient(supabaseUrl, supabaseAnonKey, {
      global: { headers: { Authorization: authHeader } },
    });
    const { data: userData, error: userErr } = await userClient.auth.getUser();
    if (userErr || !userData?.user) {
      return jsonResponse({ error: 'Unauthorized' }, 401);
    }

    const adminClient = supabaseServiceRoleKey
      ? createClient(supabaseUrl, supabaseServiceRoleKey)
      : null;

    if (!adminClient) {
      return jsonResponse({ error: 'SERVICE_ROLE_MISSING' }, 500);
    }

    const body = (await req.json()) as AssistantRequestBody;
    const hasAudio =
      typeof body.audio_base64 === 'string' && body.audio_base64.trim().length > 0;
    const hasImage =
      typeof body.image_base64 === 'string' && body.image_base64.trim().length > 0;
    const hasText = typeof body.text === 'string' && body.text.trim().length > 0;

    if (!hasAudio && !hasImage && !hasText) {
      return jsonResponse({ error: 'Provide text, audio_base64, or image_base64' }, 400);
    }

    const today = body.today || new Date().toISOString().slice(0, 10);
    const currentYm = today.slice(0, 7);
    const lastYm = prevYearMonth(currentYm);
    const lang = body.locale === 'en' ? 'English' : 'Bengali';

    // 1. Resolve user's active family membership
    const { data: memberRow } = await adminClient
      .from('family_members')
      .select('id, family_id, display_name, families(name, currency_symbol)')
      .eq('user_id', userData.user.id)
      .eq('is_active', true)
      .limit(1)
      .maybeSingle();

    if (!memberRow?.family_id) {
      return jsonResponse({ error: 'NO_ACTIVE_FAMILY' }, 403);
    }

    const familyId = String(memberRow.family_id);
    const famInfo = (memberRow.families ?? {}) as Record<string, unknown>;
    const symbol = String(famInfo.currency_symbol ?? '৳');
    const familyName = String(famInfo.name ?? 'Family');
    const callerName = String(memberRow.display_name ?? '');

    // 2. Fetch live family financial snapshot in parallel (RLS-safe via userClient for RPCs)
    const [
      { data: accRows },
      { data: memRows },
      { data: dashCurr },
      { data: dashPrev },
      { data: duesRows },
      { data: goalRows },
      { data: projRows },
      { data: shopRows },
      { data: billRows },
    ] = await Promise.all([
      adminClient
        .from('accounts')
        .select('id, name, account_type, subtype, category_group')
        .eq('family_id', familyId)
        .eq('is_archived', false)
        .eq('is_system', false)
        .order('sort_order', { ascending: true })
        .limit(220),
      adminClient
        .from('family_members')
        .select('id, display_name')
        .eq('family_id', familyId)
        .eq('is_active', true)
        .limit(25),
      userClient.rpc('get_dashboard_summary', {
        p_family_id: familyId,
        p_year_month: currentYm,
      }),
      userClient.rpc('get_dashboard_summary', {
        p_family_id: familyId,
        p_year_month: lastYm,
      }),
      userClient.rpc('list_personal_dues', { p_family_id: familyId }),
      adminClient
        .from('dream_goals')
        .select('title, target_paisa, saved_paisa')
        .eq('family_id', familyId)
        .eq('is_archived', false)
        .limit(12),
      adminClient
        .from('projects')
        .select('name, budget_paisa, status')
        .eq('family_id', familyId)
        .eq('status', 'ACTIVE')
        .limit(12),
      adminClient
        .from('shopping_lists')
        .select('title, shopping_date, status')
        .eq('family_id', familyId)
        .eq('status', 'OPEN')
        .limit(8),
      adminClient
        .from('recurring_bills')
        .select('title, amount_paisa, due_day, is_active')
        .eq('family_id', familyId)
        .eq('is_active', true)
        .limit(15),
    ]);

    const accountByCode = new Map<string, string>();
    const memberByCode = new Map<string, string>();
    const walletLines: string[] = [];
    const expenseLines: string[] = [];
    const incomeLines: string[] = [];
    const memberLines: string[] = [];

    let wIdx = 1;
    let eIdx = 1;
    let iIdx = 1;

    for (const a of accRows ?? []) {
      const id = String(a.id);
      const name = String(a.name ?? '');
      const type = String(a.account_type ?? '');
      const subtype = String(a.subtype ?? '');
      if (
        (type === 'ASSET' && ['CASH', 'BANK', 'MFS'].includes(subtype)) ||
        (type === 'LIABILITY' && subtype === 'CREDIT_CARD')
      ) {
        const code = `W${wIdx++}`;
        accountByCode.set(code, id);
        walletLines.push(`${code}:${name}(${subtype})`);
      } else if (type === 'EXPENSE') {
        const code = `E${eIdx++}`;
        accountByCode.set(code, id);
        expenseLines.push(`${code}:${name}`);
      } else if (type === 'INCOME') {
        const code = `I${iIdx++}`;
        accountByCode.set(code, id);
        incomeLines.push(`${code}:${name}`);
      }
    }

    let mIdx = 1;
    for (const m of memRows ?? []) {
      const code = `M${mIdx++}`;
      memberByCode.set(code, String(m.id));
      memberLines.push(`${code}:${m.display_name}`);
    }

    // Build compact live financial snapshot text for accurate Q&A
    const curr = (dashCurr ?? {}) as Record<string, unknown>;
    const prev = (dashPrev ?? {}) as Record<string, unknown>;
    const currAccounts = Array.isArray(curr.accounts) ? curr.accounts : [];
    const balLines = currAccounts
      .slice(0, 30)
      .map(
        (a: Record<string, unknown>) =>
          `${a.name}: ${fmtTaka(Number(a.balance_paisa ?? 0), symbol)}`,
      )
      .join(', ');

    const catBreakdown = Array.isArray(curr.expense_breakdown)
      ? curr.expense_breakdown
          .slice(0, 15)
          .map(
            (c: Record<string, unknown>) =>
              `${c.name}: ${fmtTaka(Number(c.total_paisa ?? c.amount_paisa ?? 0), symbol)}`,
          )
          .join(', ')
      : '';

    const recentTx = Array.isArray(curr.recent_entries)
      ? curr.recent_entries
          .slice(0, 15)
          .map(
            (t: Record<string, unknown>) =>
              `${t.entry_date} ${t.tx_kind} ${fmtTaka(Number(t.amount_paisa ?? 0), symbol)} ${t.primary_account_name ?? ''} (${t.description ?? ''})`,
          )
          .join('; ')
      : '';

    const duesList = Array.isArray(duesRows)
      ? duesRows
          .filter(
            (d: Record<string, unknown>) =>
              Number(d.receivable_paisa ?? 0) > 0 || Number(d.payable_paisa ?? 0) > 0,
          )
          .slice(0, 20)
          .map((d: Record<string, unknown>) => {
            const rec = Number(d.receivable_paisa ?? 0);
            const pay = Number(d.payable_paisa ?? 0);
            const parts: string[] = [];
            if (rec > 0) parts.push(`Receivable ${fmtTaka(rec, symbol)}`);
            if (pay > 0) parts.push(`Payable ${fmtTaka(pay, symbol)}`);
            return `${d.name}: ${parts.join(', ')}`;
          })
          .join('; ')
      : '';

    const goalsText = (goalRows ?? [])
      .map(
        (g: Record<string, unknown>) =>
          `${g.title}(${fmtTaka(Number(g.saved_paisa ?? 0), symbol)}/${fmtTaka(Number(g.target_paisa ?? 0), symbol)})`,
      )
      .join(', ');

    const projectsText = (projRows ?? [])
      .map(
        (p: Record<string, unknown>) =>
          `${p.name}(Budget ${fmtTaka(Number(p.budget_paisa ?? 0), symbol)})`,
      )
      .join(', ');

    const shopsText = (shopRows ?? [])
      .map((s: Record<string, unknown>) => `${s.title}(${s.shopping_date})`)
      .join(', ');

    const billsText = (billRows ?? [])
      .map(
        (b: Record<string, unknown>) =>
          `${b.title} ${Number(b.amount_paisa ?? 0) > 0 ? fmtTaka(Number(b.amount_paisa), symbol) : 'Variable'} (day ${b.due_day})`,
      )
      .join(', ');

    const historyText = (body.history ?? [])
      .slice(-6)
      .map((h) => `${h.role === 'user' ? 'User' : 'Assistant'}: ${h.text}`)
      .join('\n');

    const systemPrompt = `You are "Family Finance AI Assistant" for "${familyName}" (User: ${callerName}, Currency: ${symbol}, Today: ${today}, Reply Language: ${lang}).
You can BOTH answer live financial questions AND prepare 1-tap structured actions!

LIVE FINANCIAL SNAPSHOT (${currentYm}):
- Net Worth: ${fmtTaka(Number(curr.net_worth_paisa ?? 0), symbol)}
- Liquid Cash/Bank/MFS: ${fmtTaka(Number(curr.liquid_total_paisa ?? 0), symbol)}
- This Month (${currentYm}) Income: ${fmtTaka(Number(curr.monthly_income_paisa ?? 0), symbol)}, Expense: ${fmtTaka(Number(curr.monthly_expense_paisa ?? 0), symbol)}
- Last Month (${lastYm}) Income: ${fmtTaka(Number(prev.monthly_income_paisa ?? 0), symbol)}, Expense: ${fmtTaka(Number(prev.monthly_expense_paisa ?? 0), symbol)}
- Account Balances: ${balLines || 'None'}
- Top Expenses (${currentYm}): ${catBreakdown || 'None'}
- Recent Entries: ${recentTx || 'None'}
- Personal Dues (ধার-দেনা): ${duesList || 'None'}
- Active Projects: ${projectsText || 'None'}
- Open Shopping Lists: ${shopsText || 'None'}
- Dream Goals: ${goalsText || 'None'}
- Recurring Bills: ${billsText || 'None'}

AVAILABLE CODES (use ONLY these codes, "" if unknown):
Wallets: ${walletLines.join(', ')}
Expenses: ${expenseLines.join(', ')}
Incomes: ${incomeLines.join(', ')}
Members: ${memberLines.join(', ')}

INSTRUCTIONS:
1. Reply naturally, concisely, and warmly in ${lang} in \`reply_text\`.
2. If the user asks a question (balance, spending, dues, comparison, advice), answer accurately using LIVE FINANCIAL SNAPSHOT above, populate \`highlights[]\` with 1-4 crisp metric rows, and leave \`actions: []\`.
3. If the user gives a command to create/record something, populate \`actions[]\` (can be multiple in one request!):
   - TRANSACTION: Expense/Income/Transfer. Convert Taka to integer paisa (*100). Spoken Bengali numbers: আড়াই হাজার=250000, দেড় হাজার=150000, সাড়ে চারশো=45000.
   - SHOPPING_LIST: "বাজারের লিস্ট বানাও..." -> set \`title\`, \`entry_date\` (${today}), and \`shopping_items[]\` with \`name\`, \`quantity\` (e.g. "২ কেজি"), \`cat_code\` (best E* code), \`estimated_paisa\`.
   - PROJECT: "প্রজেক্ট বানাও..." -> set \`title\`, \`amount_paisa\` (budget*100), \`note\`.
   - PERSONAL_DUE: "করিমকে ৫ হাজার ধার দিলাম" -> \`due_action\`: LEND (ধার দেওয়া), BORROW (ধার নেওয়া), COLLECT (পাওনা ফেরত পাওয়া), REPAY (দেনা শোধ করা). Set \`person_name\`, \`amount_paisa\`, \`from_code\` (wallet code for cash/bank/bKash), \`entry_date\`, \`note\`.
   - DREAM_GOAL: "ড্রিম গোল বানাও..." -> set \`title\`, \`amount_paisa\` (target*100), \`emoji\`.
4. Always fill all required JSON fields (use "" or 0 or [] when not applicable).
${historyText ? `\nRECENT CHAT:\n${historyText}` : ''}`;

    // 3. Load API key pool (non-cooling keys first)
    const { data: dbKeys } = await adminClient
      .from('app_ai_api_keys')
      .select('id, label, api_key, cooldown_until')
      .eq('is_active', true)
      .order('priority_order', { ascending: true });

    const nowMs = Date.now();
    const readyPool: Array<{ id: string | null; label: string; apiKey: string }> = [];
    const coolingPool: Array<{ id: string | null; label: string; apiKey: string }> = [];
    const seenKeys = new Set<string>();

    for (const row of dbKeys ?? []) {
      const k = String(row.api_key ?? '').trim();
      if (k.length >= 10 && !seenKeys.has(k)) {
        seenKeys.add(k);
        const cdMs = row.cooldown_until ? Date.parse(String(row.cooldown_until)) : 0;
        const entry = {
          id: String(row.id),
          label: String(row.label ?? 'Key'),
          apiKey: k,
        };
        if (Number.isFinite(cdMs) && cdMs > nowMs) {
          coolingPool.push(entry);
        } else {
          readyPool.push(entry);
        }
      }
    }

    const envKey = (Deno.env.get('GEMINI_API_KEY') ?? '').trim();
    if (envKey.length >= 10 && !seenKeys.has(envKey)) {
      readyPool.push({ id: null, label: 'ENV Fallback', apiKey: envKey });
    }

    const keyPool = [...readyPool, ...coolingPool];
    if (keyPool.length === 0) {
      return jsonResponse(
        {
          error: 'GEMINI_API_KEY_NOT_CONFIGURED',
          message: 'No active Gemini API keys configured in Super Admin.',
        },
        503,
      );
    }

    const parts: unknown[] = [{ text: systemPrompt }];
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
      parts.push({ text: `USER MESSAGE:\n${body.text!.trim()}` });
    }

    const configuredModel = (Deno.env.get('GEMINI_MODEL') ?? '').trim();
    const uniqueModels = [
      ...new Set(
        configuredModel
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
            ],
      ),
    ];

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
                  temperature: 0.2,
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
          continue;
        }

        if (geminiRes.status === 404 || geminiRes.status >= 500) {
          lastErrorText = await geminiRes.text().catch(() => '');
          lastStatus = geminiRes.status;
          continue;
        }

        if (!geminiRes.ok) {
          lastErrorText = await geminiRes.text().catch(() => '');
          lastStatus = geminiRes.status;
          if (
            geminiRes.status === 429 ||
            geminiRes.status === 401 ||
            geminiRes.status === 403
          ) {
            keyFailedAuthOrQuota = true;
            if (candidate.id) {
              try {
                await adminClient.rpc('record_ai_key_error', {
                  p_key_id: candidate.id,
                  p_error: `HTTP ${geminiRes.status}: ${lastErrorText.slice(0, 160)}`,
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
          continue;
        }

        if (candidate.id) {
          try {
            await adminClient.rpc('record_ai_key_usage', {
              p_key_id: candidate.id,
            });
          } catch {
            // best-effort telemetry
          }
        }

        const parsed = JSON.parse(textOut);
        const resolveAcc = (c: unknown): string => {
          const code = String(c ?? '').trim().toUpperCase();
          return accountByCode.get(code) ?? '';
        };
        const resolveMem = (c: unknown): string => {
          const code = String(c ?? '').trim().toUpperCase();
          return memberByCode.get(code) ?? '';
        };

        const rawActions = Array.isArray(parsed.actions) ? parsed.actions : [];
        const actions = rawActions.map((a: Record<string, unknown>) => {
          const rawItems = Array.isArray(a.shopping_items) ? a.shopping_items : [];
          return {
            action_type: String(a.action_type ?? 'TRANSACTION'),
            title: String(a.title ?? ''),
            tx_kind: String(a.tx_kind ?? 'EXPENSE'),
            amount_paisa: Number(a.amount_paisa ?? 0),
            fee_paisa: Number(a.fee_paisa ?? 0),
            from_account_id: resolveAcc(a.from_code),
            to_account_id: resolveAcc(a.to_code),
            category_id: resolveAcc(a.cat_code),
            attributed_member_id: resolveMem(a.member_code),
            entry_date: String(a.entry_date || today),
            note: String(a.note ?? ''),
            due_action: String(a.due_action ?? 'LEND'),
            person_name: String(a.person_name ?? ''),
            emoji: String(a.emoji || '🌟'),
            shopping_items: rawItems.map((it: Record<string, unknown>) => ({
              name: String(it.name ?? '').trim(),
              quantity: String(it.quantity ?? '').trim(),
              category_id: resolveAcc(it.cat_code),
              estimated_paisa: Number(it.estimated_paisa ?? 0),
            })),
          };
        });

        return jsonResponse({
          model,
          transcript: String(parsed.transcript ?? '').trim(),
          reply_text: String(parsed.reply_text ?? '').trim(),
          highlights: Array.isArray(parsed.highlights) ? parsed.highlights : [],
          actions,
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
        details: lastErrorText.slice(0, 400),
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
