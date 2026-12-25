// ShamOrder v4.1 — Edge Function: admin_create_employee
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

serve(async (req) => {
  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "Method not allowed" }), {
      status: 405,
      headers: { "Content-Type": "application/json" },
    });
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
  if (!supabaseUrl || !serviceKey || !anonKey) {
    return new Response(
      JSON.stringify({ error: "Server configuration missing" }),
      { status: 500, headers: { "Content-Type": "application/json" } },
    );
  }

  const authHeader = req.headers.get("Authorization") ?? "";
  if (!authHeader.startsWith("Bearer ")) {
    return new Response(JSON.stringify({ error: "Unauthorized" }), {
      status: 401,
      headers: { "Content-Type": "application/json" },
    });
  }

  // 1) Verify caller identity via JWT
  const callerClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authHeader } },
  });
  const { data: userData, error: userErr } = await callerClient.auth.getUser();
  if (userErr || !userData?.user) {
    return new Response(JSON.stringify({ error: "Invalid session" }), {
      status: 401,
      headers: { "Content-Type": "application/json" },
    });
  }

  const admin = createClient(supabaseUrl, serviceKey);

  // 2) Confirm caller is an active admin in public.profiles
  const { data: callerProfile, error: callerErr } = await admin
    .from("profiles")
    .select("id, role, is_active")
    .eq("id", userData.user.id)
    .single();

  if (
    callerErr ||
    !callerProfile ||
    callerProfile.role !== "admin" ||
    !callerProfile.is_active
  ) {
    return new Response(
      JSON.stringify({ error: "Forbidden: admin role required" }),
      { status: 403, headers: { "Content-Type": "application/json" } },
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
    return new Response(JSON.stringify({ error: "Invalid JSON payload" }), {
      status: 400,
      headers: { "Content-Type": "application/json" },
    });
  }

  const fullName = (body.full_name ?? "").trim();
  const phone = (body.phone ?? "").trim();
  const email = (body.email ?? "").trim().toLowerCase();
  const password = body.password ?? "";
  const role = (body.role ?? "").trim();

  if (fullName.length < 2) {
    return new Response(
      JSON.stringify({ error: "الاسم الكامل مطلوب (حرفان على الأقل)." }),
      { status: 400, headers: { "Content-Type": "application/json" } },
    );
  }
  if (!/^\+9639[0-9]{8}$/.test(phone)) {
    return new Response(
      JSON.stringify({ error: "رقم الهاتف السوري يجب أن يكون بصيغة +9639XXXXXXXX." }),
      { status: 400, headers: { "Content-Type": "application/json" } },
    );
  }
  if (!email.includes("@")) {
    return new Response(
      JSON.stringify({ error: "البريد الإلكتروني غير صالح." }),
      { status: 400, headers: { "Content-Type": "application/json" } },
    );
  }
  if (password.length < 8) {
    return new Response(
      JSON.stringify({ error: "كلمة السر يجب أن تكون 8 أحرف على الأقل." }),
      { status: 400, headers: { "Content-Type": "application/json" } },
    );
  }
  if (!ALLOWED_EMPLOYEE_ROLES.has(role)) {
    return new Response(
      JSON.stringify({ error: "الدور غير مسموح به لإنشاء موظف." }),
      { status: 400, headers: { "Content-Type": "application/json" } },
    );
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
    return new Response(
      JSON.stringify({ error: createErr?.message ?? "Failed to create auth user" }),
      { status: 400, headers: { "Content-Type": "application/json" } },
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
    return new Response(
      JSON.stringify({ error: profileErr.message }),
      { status: 400, headers: { "Content-Type": "application/json" } },
    );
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

  return new Response(
    JSON.stringify({
      ok: true,
      id: newUserId,
      full_name: fullName,
      phone,
      role,
    }),
    { status: 201, headers: { "Content-Type": "application/json" } },
  );
});
