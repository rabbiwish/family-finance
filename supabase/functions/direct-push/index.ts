import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const corsHeaders: Record<string, string> = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers':
    'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

interface ServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
  token_uri?: string;
}

function jsonResponse(payload: unknown, status = 200): Response {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

function base64UrlEncode(bytes: Uint8Array): string {
  let binary = '';
  for (let i = 0; i < bytes.length; i++) {
    binary += String.fromCharCode(bytes[i]);
  }
  return btoa(binary)
    .replace(/\+/g, '-')
    .replace(/\//g, '_')
    .replace(/=+$/g, '');
}

function base64UrlEncodeText(text: string): string {
  return base64UrlEncode(new TextEncoder().encode(text));
}

function pemToArrayBuffer(pem: string): ArrayBuffer {
  const cleaned = pem
    .replace(/-----BEGIN PRIVATE KEY-----/g, '')
    .replace(/-----END PRIVATE KEY-----/g, '')
    .replace(/\s+/g, '');
  const binary = atob(cleaned);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes.buffer;
}

async function getGoogleFcmAccessToken(
  sa: ServiceAccount,
): Promise<string> {
  const nowSec = Math.floor(Date.now() / 1000);
  const tokenUri = sa.token_uri || 'https://oauth2.googleapis.com/token';

  const header = base64UrlEncodeText(
    JSON.stringify({ alg: 'RS256', typ: 'JWT' }),
  );
  const claim = base64UrlEncodeText(
    JSON.stringify({
      iss: sa.client_email,
      scope: 'https://www.googleapis.com/auth/firebase.messaging',
      aud: tokenUri,
      iat: nowSec,
      exp: nowSec + 3600,
    }),
  );
  const unsigned = `${header}.${claim}`;

  const cryptoKey = await crypto.subtle.importKey(
    'pkcs8',
    pemToArrayBuffer(sa.private_key),
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
    false,
    ['sign'],
  );

  const sigBuffer = await crypto.subtle.sign(
    'RSASSA-PKCS1-v1_5',
    cryptoKey,
    new TextEncoder().encode(unsigned),
  );
  const jwt = `${unsigned}.${base64UrlEncode(new Uint8Array(sigBuffer))}`;

  const form = new URLSearchParams({
    grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
    assertion: jwt,
  });
  const tokenRes = await fetch(tokenUri, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: form.toString(),
  });
  const tokenJson = await tokenRes.json();
  if (!tokenRes.ok || !tokenJson.access_token) {
    throw new Error(
      `OAuth token failed (${tokenRes.status}): ${JSON.stringify(tokenJson)}`,
    );
  }
  return tokenJson.access_token as string;
}

// Called by the database (`_send_direct_pushes`, via pg_net) after it queued
// rows in `direct_push_queue`. There is no user JWT and no input: the function
// only sends fresh rows nobody has claimed yet, so a repeated or forged call
// cannot send anything new. A row with a token goes to that device (test
// button); one without goes to the person's web devices (date reminders).
interface QueueRow {
  id: string;
  user_id: string;
  token_id: string | null;
  kind: string;
  title: string;
  body: string;
  action_route: string;
}
interface TokenRow {
  id: string;
  user_id: string;
  token: string;
  platform: string;
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return jsonResponse({ error: 'Method not allowed' }, 405);

  const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
  const saRaw = Deno.env.get('FIREBASE_SERVICE_ACCOUNT_JSON') ?? '';
  if (!supabaseUrl || !serviceKey || !saRaw.trim()) {
    return jsonResponse({ error: 'Server is not configured' }, 500);
  }
  const db = createClient(supabaseUrl, serviceKey);

  const { data: claimed, error: claimErr } = await db
    .from('direct_push_queue')
    .update({ claimed_at: new Date().toISOString() })
    .is('claimed_at', null)
    .gte('created_at', new Date(Date.now() - 30 * 60 * 1000).toISOString())
    .select('id, user_id, token_id, kind, title, body, action_route');
  if (claimErr) {
    console.error('direct push claim failed', claimErr.message);
    return jsonResponse({ error: 'Claim failed' }, 500);
  }
  const rows = (claimed ?? []) as QueueRow[];
  if (rows.length === 0) return jsonResponse({ claimed: 0 });

  const { data: tokenRows, error: tokenErr } = await db
    .from('device_push_tokens')
    .select('id, user_id, token, platform')
    .eq('is_active', true)
    .in('user_id', [...new Set(rows.map((r) => r.user_id))]);
  if (tokenErr) {
    console.error('direct push tokens failed', tokenErr.message);
    return jsonResponse({ error: 'Token lookup failed' }, 500);
  }
  const tokens = (tokenRows ?? []) as TokenRow[];

  let endpoint = '';
  let accessToken = '';
  try {
    const sa = JSON.parse(saRaw) as ServiceAccount;
    endpoint = `https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`;
    accessToken = await getGoogleFcmAccessToken(sa);
  } catch (e) {
    console.error('direct push FCM login failed', e);
    return jsonResponse({ error: 'FCM login failed' }, 500);
  }

  const send = async (row: QueueRow, to: TokenRow): Promise<boolean> => {
    const res = await fetch(endpoint, {
      method: 'POST',
      headers: { Authorization: `Bearer ${accessToken}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        message: {
          token: to.token,
          notification: { title: row.title, body: row.body },
          data: { notification_id: row.id, category: row.kind, action_route: row.action_route },
          android: {
            priority: 'HIGH',
            notification: { channel_id: 'family_finance_alerts', sound: 'default' },
          },
          webpush: { headers: { Urgency: 'high', TTL: '43200' } },
        },
      }),
    });
    if (res.ok) return true;
    const text = await res.text();
    console.error('direct push rejected', res.status, text.slice(0, 300));
    if (text.includes('UNREGISTERED') || res.status === 404) {
      await db.from('device_push_tokens').update({ is_active: false }).eq('id', to.id);
    }
    return false;
  };

  let sent = 0;
  let failed = 0;
  for (const row of rows) {
    const targets = tokens.filter((t) =>
      row.token_id ? t.id === row.token_id : t.user_id === row.user_id && t.platform === 'web'
    );
    const results = await Promise.all(targets.map((t) => send(row, t).catch(() => false)));
    const ok = results.filter(Boolean).length;
    sent += ok;
    failed += results.length - ok;
    await db
      .from('direct_push_queue')
      .update({ sent_count: ok, failed_count: results.length - ok })
      .eq('id', row.id);
  }
  return jsonResponse({ claimed: rows.length, sent, failed });
});
