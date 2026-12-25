// ShamOrder v3.9 Verified — Edge Function: notify_push
// Triggered by Supabase Database Webhook on INSERT into public.notifications.
// Security fixes:
// 1) Fail-CLOSED when NOTIFY_WEBHOOK_SECRET is missing (HTTP 500)
// 2) Constant-time comparison on x-webhook-secret header (HTTP 401 on mismatch)
// 3) FCM OAuth2 access-token refresh via FCM_SERVICE_ACCOUNT_JSON (no stale static tokens)

import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

function timingSafeEqualStr(a: string, b: string): boolean {
  const enc = new TextEncoder();
  const ab = enc.encode(a);
  const bb = enc.encode(b);
  if (ab.length !== bb.length) return false;
  let diff = 0;
  for (let i = 0; i < ab.length; i++) {
    diff |= ab[i] ^ bb[i];
  }
  return diff === 0;
}

function base64UrlEncode(data: Uint8Array | string): string {
  const bytes = typeof data === "string" ? new TextEncoder().encode(data) : data;
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function pemToArrayBuffer(pem: string): ArrayBuffer {
  const clean = pem
    .replace(/-----BEGIN PRIVATE KEY-----/g, "")
    .replace(/-----END PRIVATE KEY-----/g, "")
    .replace(/\s+/g, "");
  const raw = atob(clean);
  const bytes = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
  return bytes.buffer;
}

let cachedToken: { token: string; expiresAtMs: number } | null = null;

async function getFcmAccessToken(): Promise<{ projectId: string; accessToken: string } | null> {
  const serviceJsonRaw = Deno.env.get("FCM_SERVICE_ACCOUNT_JSON") ?? "";
  if (!serviceJsonRaw) return null;

  const svc = JSON.parse(serviceJsonRaw) as {
    project_id: string;
    client_email: string;
    private_key: string;
    token_uri?: string;
  };
  if (!svc.project_id || !svc.client_email || !svc.private_key) {
    throw new Error("Incomplete FCM_SERVICE_ACCOUNT_JSON");
  }

  const nowMs = Date.now();
  if (cachedToken && cachedToken.expiresAtMs - 60_000 > nowMs) {
    return { projectId: svc.project_id, accessToken: cachedToken.token };
  }

  const iat = Math.floor(nowMs / 1000);
  const exp = iat + 3600;
  const header = base64UrlEncode(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claim = base64UrlEncode(
    JSON.stringify({
      iss: svc.client_email,
      scope: "https://www.googleapis.com/auth/firebase.messaging",
      aud: svc.token_uri ?? "https://oauth2.googleapis.com/token",
      iat,
      exp,
    }),
  );
  const unsigned = `${header}.${claim}`;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToArrayBuffer(svc.private_key),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    new TextEncoder().encode(unsigned),
  );
  const assertion = `${unsigned}.${base64UrlEncode(new Uint8Array(sig))}`;

  const tokenRes = await fetch(svc.token_uri ?? "https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });
  if (!tokenRes.ok) {
    throw new Error(`FCM OAuth token exchange failed: ${tokenRes.status}`);
  }
  const tokenJson = (await tokenRes.json()) as { access_token: string; expires_in?: number };
  cachedToken = {
    token: tokenJson.access_token,
    expiresAtMs: nowMs + (tokenJson.expires_in ?? 3600) * 1000,
  };
  return { projectId: svc.project_id, accessToken: cachedToken.token };
}

serve(async (req) => {
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405 });
  }

  // FAIL-CLOSED webhook secret check
  const webhookSecret = Deno.env.get("NOTIFY_WEBHOOK_SECRET") ?? "";
  if (!webhookSecret) {
    return new Response(
      JSON.stringify({ error: "Server misconfiguration: NOTIFY_WEBHOOK_SECRET is required" }),
      { status: 500, headers: { "Content-Type": "application/json" } },
    );
  }
  const providedSecret = req.headers.get("x-webhook-secret") ?? "";
  if (!timingSafeEqualStr(providedSecret, webhookSecret)) {
    return new Response("Unauthorized", { status: 401 });
  }

  let payload: {
    record?: {
      id: string;
      user_id: string;
      title: string;
      body: string;
      data?: Record<string, unknown>;
    };
  };
  try {
    payload = await req.json();
  } catch {
    return new Response("Invalid JSON", { status: 400 });
  }

  const record = payload.record;
  if (!record?.user_id) {
    return new Response(JSON.stringify({ skipped: true }), {
      status: 200,
      headers: { "Content-Type": "application/json" },
    });
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  if (!supabaseUrl || !serviceKey) {
    return new Response("Missing Supabase env", { status: 500 });
  }

  const admin = createClient(supabaseUrl, serviceKey);
  const { data: tokens } = await admin
    .from("device_tokens")
    .select("id, fcm_token")
    .eq("user_id", record.user_id);

  if (!tokens || tokens.length === 0) {
    return new Response(JSON.stringify({ delivered: 0 }), {
      status: 200,
      headers: { "Content-Type": "application/json" },
    });
  }

  let fcmAuth: { projectId: string; accessToken: string } | null = null;
  try {
    fcmAuth = await getFcmAccessToken();
  } catch (err) {
    return new Response(JSON.stringify({ error: String(err) }), {
      status: 502,
      headers: { "Content-Type": "application/json" },
    });
  }

  if (!fcmAuth) {
    return new Response(
      JSON.stringify({
        delivered: 0,
        error: "FCM_SERVICE_ACCOUNT_JSON secret is not configured yet.",
      }),
      { status: 503, headers: { "Content-Type": "application/json" } },
    );
  }

  let delivered = 0;
  for (const row of tokens) {
    const res = await fetch(
      `https://fcm.googleapis.com/v1/projects/${fcmAuth.projectId}/messages:send`,
      {
        method: "POST",
        headers: {
          Authorization: `Bearer ${fcmAuth.accessToken}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          message: {
            token: row.fcm_token,
            notification: {
              title: record.title,
              body: record.body,
            },
            data: Object.fromEntries(
              Object.entries(record.data ?? {}).map(([k, v]) => [k, String(v)]),
            ),
          },
        }),
      },
    );

    if (res.ok) {
      delivered++;
    } else if (res.status === 404 || res.status === 410) {
      await admin.from("device_tokens").delete().eq("id", row.id);
    }
  }

  return new Response(JSON.stringify({ delivered }), {
    status: 200,
    headers: { "Content-Type": "application/json" },
  });
});
