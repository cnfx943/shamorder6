// ShamOrder v9 — Edge Function: admin_create_employee
// Securely allows an authenticated Admin to create a new employee account
// (courier, store_owner, store_employee, accountant).
// SUPABASE_SERVICE_ROLE_KEY stays strictly server-side (never shipped in Flutter).

import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const ALLOWED_EMPLOYEE_ROLES = new Set([
  "courier",
  "store_owner",
  "store_employee",
  "accountant",
]);

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function jsonResponse(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
  });
}

serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: CORS_HEADERS });
  }
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
  if (!supabaseUrl || !serviceKey || !anonKey) {
    return jsonResponse({ error: "Server configuration missing" }, 500);
  }

  const authHeader = req.headers.get("Authorization") ?? "";
  if (!authHeader.startsWith("Bearer ")) {
    return jsonResponse({ error: "Unauthorized" }, 401);
  }

  // 1) Verify caller identity via JWT
  const callerClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authHeader } },
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const { data: userData, error: userErr } = await callerClient.auth.getUser();
  if (userErr || !userData?.user) {
    return jsonResponse({ error: userErr?.message ?? "Invalid session" }, 401);
  }

  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  // 2) Confirm caller is an active admin in public.profiles
  // First try via callerClient (RLS allows reading own row via id = auth.uid())
  let callerProfile: { id: string; role: string; is_active: boolean } | null = null;
  let lastErr: string | null = null;

  const selfRes = await callerClient
    .from("profiles")
    .select("id, role, is_active")
    .eq("id", userData.user.id)
    .maybeSingle();

  if (selfRes.data) {
    callerProfile = selfRes.data;
  } else {
    lastErr = selfRes.error?.message ?? null;
    const adminRes = await admin
      .from("profiles")
      .select("id, role, is_active")
      .eq("id", userData.user.id)
      .maybeSingle();
    if (adminRes.data) {
      callerProfile = adminRes.data;
    } else if (adminRes.error) {
      lastErr = adminRes.error.message;
    }
  }

  if (!callerProfile) {
    return jsonResponse(
      {
        error: lastErr
          ? `Profile lookup failed: ${lastErr}`
          : `Forbidden: profile not found for user ${userData.user.id}`,
      },
      403,
    );
  }

  if (callerProfile.role !== "admin" || !callerProfile.is_active) {
    return jsonResponse(
      {
        error: `Forbidden: admin role required (current role=${callerProfile.role}, active=${callerProfile.is_active})`,
      },
      403,
    );
  }

  let body: {
    full_name?: string;
    phone?: string;
    email?: string;
    password?: string;
    role?: string;
  };
  try {
    body = await req.json();
  } catch {
    return jsonResponse({ error: "Invalid JSON payload" }, 400);
  }

  const fullName = (body.full_name ?? "").trim();
  const phone = (body.phone ?? "").trim();
  const email = (body.email ?? "").trim().toLowerCase();
  const password = body.password ?? "";
  const role = (body.role ?? "").trim();

  if (fullName.length < 2) {
    return jsonResponse({ error: "الاسم الكامل مطلوب (حرفان على الأقل)." }, 400);
  }
  if (!/^\+9639[0-9]{8}$/.test(phone)) {
    return jsonResponse(
      { error: "رقم الهاتف السوري يجب أن يكون بصيغة +9639XXXXXXXX." },
      400,
    );
  }
  if (!email.includes("@")) {
    return jsonResponse({ error: "البريد الإلكتروني غير صالح." }, 400);
  }
  if (password.length < 8) {
    return jsonResponse(
      { error: "كلمة السر يجب أن تكون 8 أحرف على الأقل." },
      400,
    );
  }
  if (!ALLOWED_EMPLOYEE_ROLES.has(role)) {
    return jsonResponse({ error: "الدور غير مسموح به لإنشاء موظف." }, 400);
  }

  // 3) Create Auth user using service role
  const { data: created, error: createErr } = await admin.auth.admin.createUser({
    email,
    password,
    email_confirm: true,
    user_metadata: {
      full_name: fullName,
      phone,
    },
  });

  if (createErr || !created?.user) {
    return jsonResponse(
      { error: createErr?.message ?? "Failed to create auth user" },
      400,
    );
  }

  const newUserId = created.user.id;

  // 4) Upsert authoritative profile with requested employee role
  const { error: profileErr } = await admin
    .from("profiles")
    .upsert(
      {
        id: newUserId,
        phone,
        full_name: fullName,
        role,
        is_active: true,
        id_card_status: "missing",
      },
      { onConflict: "id" },
    );

  if (profileErr) {
    await admin.auth.admin.deleteUser(newUserId);
    return jsonResponse({ error: profileErr.message }, 400);
  }

  // 5) Initialize driver rows if courier
  if (role === "courier") {
    await admin.from("driver_profiles").upsert(
      { user_id: newUserId },
      { onConflict: "user_id" },
    );
    await admin.from("driver_balances").upsert(
      { driver_id: newUserId },
      { onConflict: "driver_id" },
    );
  }

  // 6) Audit log (never record the password!)
  await admin.from("audit_logs").insert({
    actor_id: callerProfile.id,
    action: "admin_create_employee",
    target_table: "profiles",
    target_id: newUserId,
    new_data: {
      full_name: fullName,
      phone,
      role,
    },
  });

  return jsonResponse(
    {
      ok: true,
      id: newUserId,
      full_name: fullName,
      phone,
      role,
    },
    201,
  );
});
