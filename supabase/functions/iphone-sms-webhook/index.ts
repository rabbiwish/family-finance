import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.49.1';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

const OTP_PATTERN =
  /\b(otp|one[\s-]*time|verification\s*code|verify\s*code|secret\s*pin|login\s*code|do\s*not\s*share|passcode)\b/i;

function jsonResponse(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  if (req.method !== 'POST') {
    return jsonResponse({ error: 'Method not allowed' }, 405);
  }

  try {
    const url = new URL(req.url);
    let token = (url.searchParams.get('t') ?? url.searchParams.get('token') ?? '').trim();
    let sender = (url.searchParams.get('sender') ?? '').trim();
    let message = '';

    const contentType = (req.headers.get('content-type') ?? '').toLowerCase();
    if (contentType.includes('application/json')) {
      const data = await req.json().catch(() => ({}));
      if (!token && typeof data.token === 'string') token = data.token.trim();
      if (!sender && typeof data.sender === 'string') sender = data.sender.trim();
      message = String(data.message ?? data.text ?? data.body ?? '').trim();
    } else if (contentType.includes('application/x-www-form-urlencoded')) {
      const params = new URLSearchParams(await req.text());
      if (!token) token = (params.get('token') ?? params.get('t') ?? '').trim();
      if (!sender) sender = (params.get('sender') ?? '').trim();
      message = (params.get('message') ?? params.get('text') ?? params.get('body') ?? '').trim();
    } else {
      const rawText = (await req.text()).trim();
      if (rawText.startsWith('{')) {
        try {
          const data = JSON.parse(rawText);
          if (!token && typeof data.token === 'string') token = data.token.trim();
          if (!sender && typeof data.sender === 'string') sender = data.sender.trim();
          message = String(data.message ?? data.text ?? data.body ?? '').trim();
        } catch {
          message = rawText;
        }
      } else {
        message = rawText;
      }
    }

    if (!token) {
      return jsonResponse({ error: 'Missing webhook token' }, 401);
    }
    if (!message) {
      return jsonResponse({ error: 'Empty SMS message' }, 400);
    }

    if (OTP_PATTERN.test(message)) {
      return jsonResponse({ status: 'ignored_otp', message: 'OTP/PIN message ignored' }, 200);
    }

    const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
    const admin = createClient(supabaseUrl, serviceRoleKey);

    // 1. Validate webhook token
    const { data: tokenRow, error: tokenErr } = await admin
      .from('sms_webhook_tokens')
      .select('id, family_id, member_id, auto_post, is_active')
      .eq('token', token)
      .eq('is_active', true)
      .maybeSingle();

    if (tokenErr || !tokenRow) {
      return jsonResponse({ error: 'Invalid or inactive webhook token' }, 401);
    }

    const familyId = tokenRow.family_id as string;
    const memberId = tokenRow.member_id as string;
    const autoPost = Boolean(tokenRow.auto_post);

    // 2. 5-minute duplicate guard
    const fiveMinAgo = new Date(Date.now() - 5 * 60 * 1000).toISOString();
    const { data: dupRow } = await admin
      .from('pending_sms_entries')
      .select('id')
      .eq('family_id', familyId)
      .eq('raw_message', message)
      .gte('created_at', fiveMinAgo)
      .limit(1)
      .maybeSingle();

    if (dupRow) {
      return jsonResponse({ status: 'duplicate_ignored', id: dupRow.id }, 200);
    }

    // 3. Load active family accounts & member display name
    const [{ data: accRows }, { data: memberRow }] = await Promise.all([
      admin
        .from('accounts')
        .select('id, name, account_type, subtype')
        .eq('family_id', familyId)
        .eq('is_archived', false)
        .eq('is_system', false),
      admin
        .from('family_members')
        .select('display_name')
        .eq('id', memberId)
        .maybeSingle(),
    ]);
    const ownerName = String(memberRow?.display_name ?? '').trim();

    const accounts = (accRows ?? []) as Array<{
      id: string;
      name: string;
      account_type: string;
      subtype: string;
    }>;

    const codeToId: Record<string, string> = {};
    const wallets: string[] = [];
    const expenses: string[] = [];
    const incomes: string[] = [];

    let wIdx = 1;
    let eIdx = 1;
    let iIdx = 1;

    for (const a of accounts) {
      if (
        (a.account_type === 'ASSET' && ['CASH', 'BANK', 'MFS'].includes(a.subtype)) ||
        (a.account_type === 'LIABILITY' && a.subtype === 'CREDIT_CARD')
      ) {
        const code = `W${wIdx++}`;
        codeToId[code] = a.id;
        wallets.push(`${code}:${a.name}`);
      } else if (a.account_type === 'EXPENSE') {
        const code = `E${eIdx++}`;
        codeToId[code] = a.id;
        expenses.push(`${code}:${a.name}`);
      } else if (a.account_type === 'INCOME') {
        const code = `I${iIdx++}`;
        codeToId[code] = a.id;
        incomes.push(`${code}:${a.name}`);
      }
    }

    // 4. Load Gemini API keys (Multi-Key Failover Pool -> env fallback, skipping cooling keys first)
    const { data: keyRows } = await admin
      .from('app_ai_api_keys')
      .select('id, api_key, cooldown_until')
      .eq('is_active', true)
      .order('priority_order', { ascending: true });

    const nowMs = Date.now();
    const readyKeys: Array<{ id: string | null; key: string }> = [];
    const coolingKeys: Array<{ id: string | null; key: string }> = [];
    for (const r of keyRows ?? []) {
      const cdMs = r.cooldown_until ? Date.parse(String(r.cooldown_until)) : 0;
      const item = { id: r.id as string, key: r.api_key as string };
      if (Number.isFinite(cdMs) && cdMs > nowMs) {
        coolingKeys.push(item);
      } else {
        readyKeys.push(item);
      }
    }
    const envKey = (Deno.env.get('GEMINI_API_KEY') ?? '').trim();
    if (envKey && !readyKeys.some((k) => k.key === envKey) && !coolingKeys.some((k) => k.key === envKey)) {
      readyKeys.push({ id: null, key: envKey });
    }
    const keyCandidates = [...readyKeys, ...coolingKeys];

    const modelName = (Deno.env.get('GEMINI_MODEL') ?? 'gemini-3.5-flash-lite').trim();
    const prompt = `Extract Bangladeshi bank/bKash/MFS transaction from this SMS into strict JSON.
Phone Owner: ${ownerName || 'Unknown'} (prefer this member's wallet when multiple wallets share the same bank/MFS name, e.g. bKash)
Sender: ${sender || 'Unknown'}
SMS: ${message}

Wallets (use code): ${wallets.join(', ')}
Expense Categories (use code): ${expenses.join(', ')}
Income Categories (use code): ${incomes.join(', ')}

Bangladeshi Banking SMS Category Rules (IMPORTANT):
- "paid ... to mobile no. 01..." / "mobile recharge" / "flexiload" / "top-up" / "GP/Robi/Banglalink/Airtel/Teletalk" => MUST pick Mobile Recharge category (মোবাইল রিচার্জ).
- "Lazz Pharma / Tamanna / Pharmacy / Medicine / Hospital / Diagnostic / Ibn Sina / Popular / Square" => Medicine/Health category (ওষুধ ও ফার্মেসি).
- "Swapno / Shwapno / Agora / Meena Bazar / Unimart / Chaldal" => Grocery category (মুদি বাজার).
- "DESCO / DPDC / NESCO / Palli Bidyut / BPDB / WZPDCL" => Electricity Bill (বিদ্যুৎ বিল).
- "Titas / Bakhrabad / Karnaphuli / Gas" => Gas Bill (গ্যাস বিল).
- "WASA" => Water Bill (পানির বিল).
- "Link3 / Carnival / Amber / Dot / ISP / Internet" => Internet Bill (ইন্টারনেট বিল).
- "Foodpanda / KFC / Pizza / Restaurant / Cafe / Coffee" => Restaurant/Dining (রেস্টুরেন্টে খাওয়া).
- "Uber / Pathao / CNG / Bus / Train / Shohoz" => Transport (যাতায়াত).
- If the SMS does not make the category clear (e.g. a plain "debited" or "credited" notice, or an unknown shop), set the category code to "". NEVER guess and never fall back to Miscellaneous: the user will choose.
- If it is not clear which wallet was used, set that wallet code to "".
- Credit Card EMI conversion notices ("converted to 12 EMI", "EMI conversion", "installment plan") are NOT regular income/expense transactions => return {"is_transaction":false}.

Return ONLY valid JSON:
{"is_transaction":true,"tx_kind":"EXPENSE"|"INCOME"|"TRANSFER","amount_taka":number,"fee_taka":number,"from_code":"W1|I1","to_code":"E1|W2","description":"short clean merchant/note","merchant":"shop or company name exactly as written in the SMS, or \"\" if none (never a bank, wallet, branch, person or phone number)"}
If not a financial transaction (e.g. promo/OTP/info), return {"is_transaction":false}.`;

    let parsed: Record<string, unknown> | null = null;
    for (const candidate of keyCandidates) {
      try {
        const gRes = await fetch(
          `https://generativelanguage.googleapis.com/v1beta/models/${modelName}:generateContent?key=${encodeURIComponent(candidate.key)}`,
          {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({
              contents: [{ parts: [{ text: prompt }] }],
              generationConfig: {
                responseMimeType: 'application/json',
                temperature: 0.1,
              },
            }),
          },
        );
        if (!gRes.ok) {
          const errText = await gRes.text().catch(() => '');
          if (candidate.id) {
            try {
              await admin.rpc('record_ai_key_error', {
                p_key_id: candidate.id,
                p_error: `HTTP ${gRes.status}: ${errText.slice(0, 160)}`,
                p_http_status: gRes.status,
              });
            } catch {
              // best-effort telemetry
            }
          }
          continue;
        }
        const gJson = await gRes.json();
        const rawText = gJson?.candidates?.[0]?.content?.parts?.[0]?.text ?? '';
        const cleanJson = rawText.replace(/^```json\s*/i, '').replace(/```$/i, '').trim();
        parsed = JSON.parse(cleanJson);
        if (candidate.id) {
          try {
            await admin.rpc('record_ai_key_usage', { p_key_id: candidate.id });
          } catch {
            // best-effort telemetry
          }
        }
        break;
      } catch {
        continue;
      }
    }

    if (parsed && parsed.is_transaction === false) {
      return jsonResponse({ status: 'ignored_non_tx' }, 200);
    }

    const txKindRaw = String(parsed?.tx_kind ?? 'EXPENSE').toUpperCase();
    const txKind = ['EXPENSE', 'INCOME', 'TRANSFER'].includes(txKindRaw) ? txKindRaw : 'EXPENSE';
    const amountTaka = Number(parsed?.amount_taka ?? 0);
    const feeTaka = Number(parsed?.fee_taka ?? 0);
    const amountPaisa = Number.isFinite(amountTaka) && amountTaka > 0 ? Math.round(amountTaka * 100) : 0;
    const feePaisa = Number.isFinite(feeTaka) && feeTaka > 0 ? Math.round(feeTaka * 100) : 0;

    const fromCode = String(parsed?.from_code ?? '').trim();
    const toCode = String(parsed?.to_code ?? '').trim();
    let fromAccountId = codeToId[fromCode] ?? null;
    let toAccountId = codeToId[toCode] ?? null;
    const merchant = String(parsed?.merchant ?? '').trim().slice(0, 80);
    const description = String(parsed?.description ?? sender ?? 'SMS Transaction').trim().slice(0, 140);
    // Today in Bangladesh (UTC+6), not UTC: the two differ until 6 AM.
    const todayStr = new Date(Date.now() + 6 * 60 * 60 * 1000).toISOString().slice(0, 10);

    // The category this family last chose for the shop wins over the AI's.
    if (merchant && txKind !== 'TRANSFER') {
      const { data: knownCategory } = await admin.rpc('_merchant_category', {
        p_family_id: familyId,
        p_merchant: merchant,
        p_tx_kind: txKind,
      });
      if (typeof knownCategory === 'string' && knownCategory) {
        if (txKind === 'INCOME') fromAccountId = knownCategory;
        else toAccountId = knownCategory;
      }
    }

    // A possible second message about the same purchase is never auto-posted.
    // If the check itself fails, leave the message waiting too.
    let maybeDuplicate = false;
    if (autoPost && amountPaisa > 0) {
      const { data: dup, error: dupErr } = await admin.rpc('_message_duplicate', {
        p_family_id: familyId,
        p_tx_kind: txKind,
        p_amount_paisa: amountPaisa,
        p_entry_date: todayStr,
      });
      maybeDuplicate = Boolean(dup) || Boolean(dupErr);
    }

    let status = 'PENDING';
    let journalEntryId: string | null = null;

    // 5. Optional 100% hands-free Auto-Post when enabled and accounts matched
    if (autoPost && !maybeDuplicate && amountPaisa > 0 && fromAccountId && toAccountId && fromAccountId !== toAccountId) {
      const { data: jeRow, error: jeErr } = await admin
        .from('journal_entries')
        .insert({
          family_id: familyId,
          client_tx_id: crypto.randomUUID(),
          entry_date: todayStr,
          tx_kind: txKind,
          description: description,
          created_by_member_id: memberId,
          attributed_member_id: memberId,
        })
        .select('id')
        .single();

      if (!jeErr && jeRow?.id) {
        const entryId = jeRow.id as string;
        const { error: linesErr } = await admin.from('journal_lines').insert([
          { journal_entry_id: entryId, account_id: toAccountId, debit_paisa: amountPaisa, credit_paisa: 0 },
          { journal_entry_id: entryId, account_id: fromAccountId, debit_paisa: 0, credit_paisa: amountPaisa },
        ]);
        if (!linesErr) {
          status = 'AUTO_POSTED';
          journalEntryId = entryId;
        }
      }
    }

    const { data: savedRow, error: saveErr } = await admin
      .from('pending_sms_entries')
      .insert({
        family_id: familyId,
        member_id: memberId,
        sender: sender || 'iPhone SMS',
        raw_message: message,
        tx_kind: txKind,
        amount_paisa: amountPaisa,
        fee_paisa: feePaisa,
        from_account_id: fromAccountId,
        to_account_id: toAccountId,
        description,
        merchant,
        entry_date: todayStr,
        status,
        journal_entry_id: journalEntryId,
      })
      .select('id, status, tx_kind, amount_paisa, description')
      .single();

    if (saveErr) {
      return jsonResponse({ error: saveErr.message }, 500);
    }

    return jsonResponse({
      status: savedRow.status,
      id: savedRow.id,
      tx_kind: savedRow.tx_kind,
      amount_paisa: savedRow.amount_paisa,
      description: savedRow.description,
    });
  } catch (err) {
    return jsonResponse({ error: String(err) }, 500);
  }
});
