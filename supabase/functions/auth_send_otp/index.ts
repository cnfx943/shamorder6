// ShamOrder v3.7 — Edge Function: auth_send_otp
// Enforces Syrian E.164 phone validation and server-side rate limiting
// (max 3 requests / 15 min per phone, 10 / 15 min per IP hash).
// Provider credentials MUST be configured via `supabase secrets set`.

import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const SYRIAN_PHONE_RE = /^\+9639[0-9]{8}$/;

async function sha256Hex(value: string): Promise<string> {
  const bytes = new TextEncoder().encode(value);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

serve(async (req) => {
  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "Method not allowed" }), {
      status: 405,
      headers: { "Content-Type": "application/json" },
    });
  }

  let body: { phone?: string };
  try {
    body = await req.json();
  } catch {
    return new Response(JSON.stringify({ error: "Invalid JSON payload" }), {
      status: 400,
      headers: { "Content-Type": "application/json" },
    });
  }

  const phone = (body.phone ?? "").trim();
  if (!SYRIAN_PHONE_RE.test(phone)) {
    return new Response(
      JSON.stringify({ error: "Invalid Syrian phone number format (+9639XXXXXXXX)" }),
      { status: 400, headers: { "Content-Type": "application/json" } },
    );
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  const smsProviderUrl = Deno.env.get("SMS_PROVIDER_URL") ?? "";
  const smsProviderKey = Deno.env.get("SMS_PROVIDER_API_KEY") ?? "";
  if (!supabaseUrl || !serviceKey) {
    return new Response(JSON.stringify({ error: "Server configuration missing" }), {
      status: 500,
      headers: { "Content-Type": "application/json" },
    });
  }

  const admin = createClient(supabaseUrl, serviceKey);
  const ip = req.headers.get("x-forwarded-for")?.split(",")[0]?.trim() ?? "unknown";
  const ipHash = await sha256Hex(`${ip}:${phone.slice(0, 7)}`);
  const windowStart = new Date(Date.now() - 15 * 60 * 1000).toISOString();

  const { count: phoneCount } = await admin
    .from("otp_request_logs")
    .select("id", { count: "exact", head: true })
    .eq("phone", phone)
    .gte("requested_at", windowStart);

  if ((phoneCount ?? 0) >= 3) {
    return new Response(JSON.stringify({ error: "Rate limit exceeded. Try again in 15 minutes." }), {
      status: 429,
      headers: { "Content-Type": "application/json" },
    });
  }

  const { count: ipCount } = await admin
    .from("otp_request_logs")
    .select("id", { count: "exact", head: true })
    .eq("ip_hash", ipHash)
    .gte("requested_at", windowStart);

  if ((ipCount ?? 0) >= 10) {
    return new Response(JSON.stringify({ error: "Too many requests from this network." }), {
      status: 429,
      headers: { "Content-Type": "application/json" },
    });
  }

  await admin.from("otp_request_logs").insert({ phone, ip_hash: ipHash });

  if (!smsProviderUrl || !smsProviderKey) {
    return new Response(
      JSON.stringify({
        queued: false,
        error: "SMS provider secrets not configured yet (SMS_PROVIDER_URL / SMS_PROVIDER_API_KEY).",
      }),
      { status: 503, headers: { "Content-Type": "application/json" } },
    );
  }

  // Forward OTP dispatch to configured Syrian SMS gateway without leaking account existence
  const otpRes = await admin.auth.signInWithOtp({ phone });
  if (otpRes.error) {
    return new Response(JSON.stringify({ error: "Could not send verification code." }), {
      status: 502,
      headers: { "Content-Type": "application/json" },
    });
  }

  return new Response(JSON.stringify({ ok: true }), {
    status: 200,
    headers: { "Content-Type": "application/json" },
  });
});
