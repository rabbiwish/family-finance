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

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  if (req.method !== 'POST') {
    return jsonResponse({ error: 'Method not allowed' }, 405);
  }

  const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY') ?? '';
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
  const authHeader = req.headers.get('Authorization') ?? '';

  if (!supabaseUrl || !anonKey || !serviceKey) {
    return jsonResponse(
      { error: 'Supabase environment secrets missing' },
      500,
    );
  }
  if (!authHeader.startsWith('Bearer ')) {
    return jsonResponse({ error: 'Missing Authorization bearer token' }, 401);
  }

  const callerClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authHeader } },
  });

  const { data: userData, error: userErr } = await callerClient.auth.getUser();
  if (userErr || !userData?.user) {
    return jsonResponse({ error: 'Unauthorized session' }, 401);
  }

  const { data: isAdmin, error: adminErr } =
    await callerClient.rpc('is_app_admin');
  if (adminErr || isAdmin !== true) {
    return jsonResponse({ error: 'Forbidden: Super admin required' }, 403);
  }

  let bodyJson: Record<string, unknown>;
  try {
    bodyJson = (await req.json()) as Record<string, unknown>;
  } catch {
    return jsonResponse({ error: 'Invalid JSON request body' }, 400);
  }

  const title = String(bodyJson.title ?? '').trim();
  const body = String(bodyJson.body ?? '').trim();
  const category = String(bodyJson.category ?? 'ANNOUNCEMENT').toUpperCase();
  const targetType = String(bodyJson.target_type ?? 'ALL').toUpperCase();
  const targetId = bodyJson.target_id ? String(bodyJson.target_id).trim() : null;
  const actionRoute = bodyJson.action_route
    ? String(bodyJson.action_route).trim()
    : null;

  if (!title || !body) {
    return jsonResponse({ error: 'title and body are required' }, 400);
  }
  if (!['ALL', 'FAMILY', 'USER'].includes(targetType)) {
    return jsonResponse({ error: 'Invalid target_type' }, 400);
  }
  if ((targetType === 'FAMILY' || targetType === 'USER') && !targetId) {
    return jsonResponse(
      { error: 'target_id is required for FAMILY/USER target' },
      400,
    );
  }

  const serviceClient = createClient(supabaseUrl, serviceKey);

  // 1) Persist in-app notification row first
  const { data: inserted, error: insertErr } = await serviceClient
    .from('app_notifications')
    .insert({
      title,
      body,
      category,
      target_type: targetType,
      target_id: targetId,
      action_route: actionRoute || null,
      created_by: userData.user.id,
    })
    .select('id')
    .single();

  if (insertErr || !inserted) {
    return jsonResponse(
      { error: insertErr?.message ?? 'Failed to insert notification' },
      500,
    );
  }

  const notificationId = inserted.id as string;

  // 2) Fetch active target FCM tokens
  let tokenQuery = serviceClient
    .from('device_push_tokens')
    .select('id, token, platform')
    .eq('is_active', true);

  if (targetType === 'FAMILY' && targetId) {
    tokenQuery = tokenQuery.eq('family_id', targetId);
  } else if (targetType === 'USER' && targetId) {
    tokenQuery = tokenQuery.eq('user_id', targetId);
  }

  const { data: tokenRows, error: tokenErr } = await tokenQuery;
  if (tokenErr) {
    return jsonResponse({ error: tokenErr.message }, 500);
  }

  const tokens = (tokenRows ?? []) as Array<{
    id: string;
    token: string;
    platform: string;
  }>;

  const saRaw = Deno.env.get('FIREBASE_SERVICE_ACCOUNT_JSON') ?? '';
  let fcmConfigured = false;
  let sent = 0;
  let failed = 0;
  const staleTokenIds: string[] = [];

  if (saRaw.trim().length > 0 && tokens.length > 0) {
    try {
      const sa = JSON.parse(saRaw) as ServiceAccount;
      if (sa.project_id && sa.client_email && sa.private_key) {
        fcmConfigured = true;
        const accessToken = await getGoogleFcmAccessToken(sa);
        const fcmEndpoint =
          `https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`;

        const chunkSize = 20;
        for (let i = 0; i < tokens.length; i += chunkSize) {
          const batch = tokens.slice(i, i + chunkSize);
          const results = await Promise.allSettled(
            batch.map(async (row) => {
              const res = await fetch(fcmEndpoint, {
                method: 'POST',
                headers: {
                  Authorization: `Bearer ${accessToken}`,
                  'Content-Type': 'application/json',
                },
                body: JSON.stringify({
                  message: {
                    token: row.token,
                    notification: { title, body },
                    data: {
                      notification_id: notificationId,
                      category,
                      action_route: actionRoute ?? '/notifications',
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
                        title,
                        body,
                        icon: '/family-finance/icons/Icon-192.png',
                        badge: '/family-finance/icons/Icon-192.png',
                      },
                    },
                  },
                }),
              });
              if (res.ok) {
                return { ok: true, id: row.id, stale: false };
              }
              const errText = await res.text();
              const isStale =
                errText.includes('UNREGISTERED') ||
                errText.includes('NOT_FOUND') ||
                res.status === 404;
              return { ok: false, id: row.id, stale: isStale };
            }),
          );

          for (const item of results) {
            if (item.status === 'fulfilled' && item.value.ok) {
              sent++;
            } else {
              failed++;
              if (item.status === 'fulfilled' && item.value.stale) {
                staleTokenIds.push(item.value.id);
              }
            }
          }
        }
      }
    } catch (fcmErr) {
      console.error('FCM dispatch error:', fcmErr);
      failed = tokens.length;
    }
  } else if (saRaw.trim().length > 0) {
    fcmConfigured = true;
  }

  if (staleTokenIds.length > 0) {
    await serviceClient
      .from('device_push_tokens')
      .update({ is_active: false })
      .in('id', staleTokenIds);
  }

  await serviceClient
    .from('app_notifications')
    .update({
      push_sent_count: sent,
      push_failed_count: failed,
    })
    .eq('id', notificationId);

  return jsonResponse({
    notification_id: notificationId,
    targeted_tokens: tokens.length,
    sent,
    failed,
    fcm_configured: fcmConfigured,
  });
});
