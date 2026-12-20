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
  text?: string;
  today?: string;
  locale?: string;
  accounts?: AccountRef[];
  members?: MemberRef[];
}

const RESPONSE_SCHEMA = {
  type: 'OBJECT',
  properties: {
    transcript: {
      type: 'STRING',
      description: 'Clean transcription of what the user said (or the SMS/text summary).',
    },
    entries: {
      type: 'ARRAY',
      description: 'One or more financial transactions understood from the audio or text.',
      items: {
        type: 'OBJECT',
        properties: {
          tx_kind: {
            type: 'STRING',
            enum: ['EXPENSE', 'INCOME', 'TRANSFER'],
          },
          amount_paisa: {
            type: 'INTEGER',
            description: 'Transaction amount in paisa (1 Taka = 100 paisa). E.g. 450 Taka = 45000.',
          },
          fee_paisa: {
            type: 'INTEGER',
            description: 'Transfer or cash-out fee in paisa (0 if none).',
          },
          from_account_id: {
            type: 'STRING',
            description: 'Exact wallet/bank/MFS/cash/credit-card account UUID for EXPENSE or TRANSFER, or empty string if unknown.',
          },
          to_account_id: {
            type: 'STRING',
            description: 'Exact destination wallet account UUID for INCOME or TRANSFER, or empty string if unknown.',
          },
          category_id: {
            type: 'STRING',
            description: 'Exact expense or income category account UUID from the provided accounts list, or empty string for TRANSFER.',
          },
          attributed_member_id: {
            type: 'STRING',
            description: 'Exact family member UUID if a member name was mentioned, or empty string.',
          },
          entry_date: {
            type: 'STRING',
            description: 'ISO date YYYY-MM-DD resolved relative to today.',
          },
          note: {
            type: 'STRING',
            description: 'Concise natural note/merchant description in Bengali or English.',
          },
          summary: {
            type: 'STRING',
            description: 'Short human-friendly summary of this entry in the requested locale.',
          },
          funding_splits: {
            type: 'ARRAY',
            description: 'Populate ONLY when user explicitly pays from 2+ accounts (split payment). Sum of amount_paisa MUST equal total outflow.',
            items: {
              type: 'OBJECT',
              properties: {
                account_id: { type: 'STRING' },
                amount_paisa: { type: 'INTEGER' },
              },
              required: ['account_id', 'amount_paisa'],
            },
          },
        },
        required: [
          'tx_kind',
          'amount_paisa',
          'fee_paisa',
          'from_account_id',
          'to_account_id',
          'category_id',
          'attributed_member_id',
          'entry_date',
          'note',
          'summary',
          'funding_splits',
        ],
      },
    },
  },
  required: ['transcript', 'entries'],
};

function buildPrompt(body: ParseRequestBody): string {
  const today = body.today || new Date().toISOString().slice(0, 10);
  const locale = body.locale === 'en' ? 'English' : 'Bengali';
  const accounts = (body.accounts ?? []).slice(0, 220);
  const members = (body.members ?? []).slice(0, 30);

  const wallets = accounts.filter(
    (a) =>
      a.subtype === 'BANK' ||
      a.subtype === 'MFS' ||
      a.subtype === 'CASH' ||
      a.subtype === 'CREDIT_CARD',
  );
  const expenseCats = accounts.filter((a) => a.type === 'EXPENSE');
  const incomeCats = accounts.filter((a) => a.type === 'INCOME');

  return `You are the AI Accounting Assistant for "Family Finance", a Bangladeshi double-entry family finance app.
Today's local date is: ${today}.
Preferred summary language: ${locale}.

TASK:
Listen carefully to the user's voice audio (or read the pasted Bank/bKash/Nagad SMS or text).
Understand Bangladeshi Bengali, Banglish (mixed Bengali + English), spoken Bengali numbers (e.g. "আড়াই হাজার" = 2500 Taka = 250000 paisa, "সাড়ে চারশো" = 450 Taka = 45000 paisa, "দেড় হাজার" = 1500 Taka = 150000 paisa), and bank/MFS SMS formats.

RULES:
1. Convert every Taka/BDT amount to PAISA (multiply by 100, integer).
2. Always match account IDs and category IDs ONLY from the EXACT UUIDs listed below. Never invent UUIDs.
3. For EXPENSE: set from_account_id = paying wallet UUID (if mentioned), category_id = best matching expense category UUID, to_account_id = "".
4. For INCOME: set to_account_id = receiving wallet UUID (if mentioned), category_id = best matching income category UUID, from_account_id = "".
5. For TRANSFER (including bKash/Nagad Cash Out, ATM withdraw, moving money between two own accounts): set from_account_id = source wallet UUID, to_account_id = destination wallet UUID (for Cash Out / ATM withdraw, pick a CASH wallet), fee_paisa = fee in paisa if mentioned, category_id = "".
6. For SPLIT PAYMENT (when user explicitly splits payment across 2+ accounts, e.g. "ব্র্যাক থেকে ৭ হাজার আর ক্যাশ থেকে ৩ হাজার"): populate funding_splits with exact account_id and amount_paisa summing to total outflow, and set from_account_id to the first split account. Otherwise set funding_splits = [].
7. If the user mentions multiple separate transactions in one breath (e.g. "৪৫০ টাকা কাঁচাবাজার আর ৮০ টাকা রিকশা ভাড়া"), return multiple objects in entries[].
8. In Bank/bKash SMS, NEVER confuse remaining Balance / Avl Bal / Limit / phone numbers (017...) with the transaction amount.
9. Resolve relative dates accurately from today (${today}): "আজ"=today, "গতকাল"=yesterday, "পরশু"=2 days ago. If no date is mentioned, use ${today}.

FAMILY WALLETS (BANK / MFS / CASH / CREDIT_CARD):
${wallets.map((a) => `- ${a.id} | ${a.name} (${a.subtype})`).join('\n')}

EXPENSE CATEGORIES:
${expenseCats.map((a) => `- ${a.id} | ${a.name}${a.group ? ` [${a.group}]` : ''}`).join('\n')}

INCOME CATEGORIES:
${incomeCats.map((a) => `- ${a.id} | ${a.name}${a.group ? ` [${a.group}]` : ''}`).join('\n')}

FAMILY MEMBERS:
${members.map((m) => `- ${m.id} | ${m.name}`).join('\n')}
`;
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

    const geminiKey = (Deno.env.get('GEMINI_API_KEY') ?? '').trim();
    if (!geminiKey) {
      return jsonResponse(
        {
          error: 'GEMINI_API_KEY_NOT_CONFIGURED',
          message:
            'Gemini API key is not configured on the server yet. Add GEMINI_API_KEY in Supabase Edge Function secrets.',
        },
        503,
      );
    }

    const body = (await req.json()) as ParseRequestBody;
    const hasAudio =
      typeof body.audio_base64 === 'string' && body.audio_base64.trim().length > 0;
    const hasText = typeof body.text === 'string' && body.text.trim().length > 0;

    if (!hasAudio && !hasText) {
      return jsonResponse({ error: 'Provide either audio_base64 or text' }, 400);
    }

    const prompt = buildPrompt(body);
    const parts: unknown[] = [{ text: prompt }];

    if (hasAudio) {
      parts.push({
        inline_data: {
          mime_type: body.audio_mime_type || 'audio/mp4',
          data: body.audio_base64!.trim(),
        },
      });
    }
    if (hasText) {
      parts.push({
        text: `USER INPUT TEXT / SMS:\n${body.text!.trim()}`,
      });
    }

    const configuredModel = (Deno.env.get('GEMINI_MODEL') ?? '').trim();
    const candidateModels = configuredModel
      ? [configuredModel, 'gemini-3.5-flash', 'gemini-2.5-flash', 'gemini-2.0-flash']
      : ['gemini-3.5-flash', 'gemini-2.5-flash', 'gemini-2.0-flash'];
    const uniqueModels = [...new Set(candidateModels)];

    let lastErrorText = '';
    let lastStatus = 502;

    for (const model of uniqueModels) {
      const url = `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${encodeURIComponent(geminiKey)}`;
      const geminiRes = await fetch(url, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          contents: [{ role: 'user', parts }],
          generationConfig: {
            temperature: 0.1,
            responseMimeType: 'application/json',
            responseSchema: RESPONSE_SCHEMA,
          },
        }),
      });

      if (geminiRes.status === 404) {
        // Model name not enabled on this API version/key; fall back to next Flash model.
        lastErrorText = await geminiRes.text();
        lastStatus = 404;
        continue;
      }

      if (!geminiRes.ok) {
        lastErrorText = await geminiRes.text();
        lastStatus = geminiRes.status;
        break;
      }

      const geminiJson = await geminiRes.json();
      const textOut: string | undefined =
        geminiJson?.candidates?.[0]?.content?.parts?.[0]?.text;
      if (!textOut) {
        return jsonResponse(
          { error: 'Empty AI response', model, raw: geminiJson },
          502,
        );
      }

      const parsed = JSON.parse(textOut);
      return jsonResponse({
        model,
        transcript: parsed.transcript ?? '',
        entries: Array.isArray(parsed.entries) ? parsed.entries : [],
      });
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
