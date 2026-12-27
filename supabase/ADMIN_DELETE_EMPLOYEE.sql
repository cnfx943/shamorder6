-- =========================================================
-- تحديث shamorder: السماح للمدير بحذف / إلغاء صلاحية الموظف بأمان
-- يُنفّذ مرة واحدة في: Supabase Dashboard → SQL Editor
-- =========================================================

create or replace function public.admin_delete_employee(p_employee_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_target public.profiles%rowtype;
begin
  perform public.require_role('admin');

  if p_employee_id = v_uid then
    raise exception 'لا يمكنك حذف حساب المدير الحالي الذي تستخدمه.';
  end if;

  select * into v_target from public.profiles where id = p_employee_id for update;
  if not found then
    raise exception 'الموظف غير موجود.';
  end if;

  if v_target.role = 'admin' then
    raise exception 'لا يمكن حذف حساب مدير آخر من هنا.';
  end if;

  -- إزالة صلاحية الموظف وإيقاف حسابه فوراً (مع الحفاظ على سجل الطلبات والمحاسبة السابقة)
  update public.profiles
  set role = 'customer',
      is_active = false,
      is_on_duty = false,
      updated_at = now()
  where id = p_employee_id;

  update public.driver_profiles
  set is_online = false,
      updated_at = now()
  where user_id = p_employee_id;

  perform public.write_audit_log(
    v_uid, 'admin_delete_employee', 'profiles', p_employee_id::text,
    jsonb_build_object('role', v_target.role, 'is_active', v_target.is_active, 'full_name', v_target.full_name),
    jsonb_build_object('role', 'customer', 'is_active', false)
  );

  return jsonb_build_object('ok', true, 'id', p_employee_id);
end $$;

revoke all on function public.admin_delete_employee(uuid) from public, anon;
grant execute on function public.admin_delete_employee(uuid) to authenticated;
