// ShamOrder v4.0 — Edge Function: admin_set_employee_password
// Securely allows an authenticated Admin to reset an employee's password.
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
    return new Response(JSON.stringify({ error: "Server configuration missing" }), {
      status: 500,
      headers: { "Content-Type": "application/json" },
    });
  }

  const authHeader = req.headers.get("Authorization") ?? "";
  if (!authHeader.startsWith("Bearer ")) {
    return new Response(JSON.stringify({ error: "Unauthorized" }), {
      status: 401,
      headers: { "Content-Type": "application/json" },
    });
  }

  // 1) Verify caller identity via their JWT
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

  if (callerErr || !callerProfile || callerProfile.role !== "admin" || !callerProfile.is_active) {
    return new Response(JSON.stringify({ error: "Forbidden: admin role required" }), {
      status: 403,
      headers: { "Content-Type": "application/json" },
    });
  }

  let body: { user_id?: string; new_password?: string };
  try {
    body = await req.json();
  } catch {
    return new Response(JSON.stringify({ error: "Invalid JSON payload" }), {
      status: 400,
      headers: { "Content-Type": "application/json" },
    });
  }

  const targetUserId = (body.user_id ?? "").trim();
  const newPassword = body.new_password ?? "";

  if (!targetUserId || newPassword.length < 8) {
    return new Response(
      JSON.stringify({ error: "user_id is required and new_password must be at least 8 characters." }),
      { status: 400, headers: { "Content-Type": "application/json" } },
    );
  }

  // 3) Confirm target user is an employee (never reset another admin or customer here)
  const { data: targetProfile, error: targetErr } = await admin
    .from("profiles")
    .select("id, role, full_name")
    .eq("id", targetUserId)
    .single();

  if (targetErr || !targetProfile || !ALLOWED_EMPLOYEE_ROLES.has(targetProfile.role)) {
    return new Response(JSON.stringify({ error: "Target employee profile not found" }), {
      status: 404,
      headers: { "Content-Type": "application/json" },
    });
  }

  // 4) Perform password update via service role admin API
  const { error: updateErr } = await admin.auth.admin.updateUserById(targetUserId, {
    password: newPassword,
  });

  if (updateErr) {
    return new Response(JSON.stringify({ error: updateErr.message }), {
      status: 500,
      headers: { "Content-Type": "application/json" },
    });
  }

  // 5) Audit log (never record the password!)
  await admin.from("audit_logs").insert({
    actor_id: callerProfile.id,
    action: "admin_change_employee_password",
    target_type: "profiles",
    target_id: targetUserId,
    metadata: { employee_role: targetProfile.role },
  });

  return new Response(JSON.stringify({ ok: true, user_id: targetUserId }), {
    status: 200,
    headers: { "Content-Type": "application/json" },
  });
});
