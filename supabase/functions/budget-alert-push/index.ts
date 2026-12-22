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

// Called by the database trigger `_budget_alert_after_line` (via pg_net) right
// after a budget alert notification row is created. No user JWT: the request
// only names a notification id, and the function sends a push only for a
// fresh (<= 10 min) FAMILY or USER 'ALERT' or 'REMINDER' notification (budget alerts, monthly summary) that has not been pushed yet,
// so a repeated or forged call cannot send anything new.
Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  if (req.method !== 'POST') {
    return jsonResponse({ error: 'Method not allowed' }, 405);
  }

  const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
  if (!supabaseUrl || !serviceKey) {
    return jsonResponse({ error: 'Supabase environment secrets missing' }, 500);
  }

  let notificationId = '';
  try {
    const body = (await req.json()) as Record<string, unknown>;
    notificationId = String(body.notification_id ?? '').trim();
  } catch {
    return jsonResponse({ error: 'Invalid JSON request body' }, 400);
  }
  if (!/^[0-9a-f-]{36}$/i.test(notificationId)) {
    return jsonResponse({ error: 'notification_id is required' }, 400);
  }

  const db = createClient(supabaseUrl, serviceKey);

  // Claim the notification: only a fresh, unpushed family alert qualifies.
  const freshSince = new Date(Date.now() - 10 * 60 * 1000).toISOString();
  const { data: claimed, error: claimErr } = await db
    .from('app_notifications')
    .update({ push_failed_count: -1 })
    .eq('id', notificationId)
    .in('category', ['ALERT', 'REMINDER'])
    .in('target_type', ['FAMILY', 'USER'])
    .eq('push_sent_count', 0)
    .eq('push_failed_count', 0)
    .gte('created_at', freshSince)
    .select('id, title, body, category, target_type, target_id, action_route')
    .maybeSingle();
  if (claimErr) {
    return jsonResponse({ error: claimErr.message }, 500);
  }
  if (!claimed) {
    return jsonResponse({ skipped: true });
  }

  const { data: tokenRows, error: tokenErr } = await db
    .from('device_push_tokens')
    .select('id, token')
    .eq('is_active', true)
    .eq(claimed.target_type === 'USER' ? 'user_id' : 'family_id', claimed.target_id);
  if (tokenErr) {
    return jsonResponse({ error: tokenErr.message }, 500);
  }
  const tokens = (tokenRows ?? []) as Array<{ id: string; token: string }>;

  let sent = 0;
  let failed = 0;
  const stale: string[] = [];
  const saRaw = Deno.env.get('FIREBASE_SERVICE_ACCOUNT_JSON') ?? '';
  if (saRaw.trim() && tokens.length > 0) {
    try {
      const sa = JSON.parse(saRaw) as ServiceAccount;
      const accessToken = await getGoogleFcmAccessToken(sa);
      const endpoint =
        `https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`;
      const results = await Promise.allSettled(
        tokens.map(async (row) => {
          const res = await fetch(endpoint, {
            method: 'POST',
            headers: {
              Authorization: `Bearer ${accessToken}`,
              'Content-Type': 'application/json',
            },
            body: JSON.stringify({
              message: {
                token: row.token,
                notification: { title: claimed.title, body: claimed.body },
                data: {
                  notification_id: notificationId,
                  category: String(claimed.category ?? 'ALERT'),
                  action_route: claimed.action_route ?? '/planning?tab=0',
                },
                android: {
                  priority: 'HIGH',
                  notification: {
                    channel_id: 'family_finance_alerts',
                    sound: 'default',
                  },
                },
                webpush: {
                  notification: {
                    title: claimed.title,
                    body: claimed.body,
                    icon: '/family-finance/icons/Icon-192.png',
                  },
                },
              },
            }),
          });
          if (res.ok) return { ok: true, id: row.id, stale: false };
          const txt = await res.text();
          return {
            ok: false,
            id: row.id,
            stale: txt.includes('UNREGISTERED') || res.status === 404,
          };
        }),
      );
      for (const r of results) {
        if (r.status === 'fulfilled' && r.value.ok) {
          sent++;
        } else {
          failed++;
          if (r.status === 'fulfilled' && r.value.stale) stale.push(r.value.id);
        }
      }
    } catch (e) {
      console.error('budget alert FCM error', e);
      failed = tokens.length;
    }
  }

  if (stale.length > 0) {
    await db.from('device_push_tokens').update({ is_active: false }).in('id', stale);
  }
  await db
    .from('app_notifications')
    .update({ push_sent_count: sent, push_failed_count: failed })
    .eq('id', notificationId);

  return jsonResponse({ notification_id: notificationId, tokens: tokens.length, sent, failed });
});
