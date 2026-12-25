-- ShamOrder v3.7 — Milestone 9: Notification Triggers & Device Token Lifecycle

create or replace function public.notify_on_order_history()
returns trigger
language plpgsql
security definer
set search_path = public as $$
declare
  v_ord public.orders%rowtype;
  v_title text;
  v_body text;
  v_store_owner uuid;
begin
  select * into v_ord from public.orders where id = new.order_id;
  if not found then
    return new;
  end if;

  -- Notify customer on key lifecycle updates (zero sensitive PII in payload)
  if new.to_status in ('pending_store', 'preparing', 'ready_for_pickup', 'on_the_way', 'delivered', 'rejected', 'cancelled') then
    v_title := case new.to_status
      when 'pending_store'    then 'تم استلام طلبك'
      when 'preparing'        then 'بدأ المتجر تحضير طلبك'
      when 'ready_for_pickup' then 'طلبك جاهز لاستلام المندوب'
      when 'on_the_way'       then 'المندوب في الطريق إليك'
      when 'delivered'        then 'تم توصيل طلبك بنجاح'
      when 'rejected'         then 'تم رفض الطلب'
      when 'cancelled'        then 'تم إلغاء الطلب'
    end;
    v_body := 'الطلب رقم #' || v_ord.order_no;

    insert into public.notifications (user_id, type, title, body, data)
    values (
      v_ord.customer_id,
      'order_update',
      v_title,
      v_body,
      jsonb_build_object('order_id', v_ord.id, 'order_no', v_ord.order_no, 'status', new.to_status)
    );
  end if;

  -- Notify store owner & managers when a new order enters pending_store
  if new.to_status = 'pending_store' then
    select owner_id into v_store_owner from public.stores where id = v_ord.store_id;
    if v_store_owner is not null then
      insert into public.notifications (user_id, type, title, body, data)
      values (
        v_store_owner,
        'order_update',
        'طلب جديد بانتظار القبول',
        'الطلب رقم #' || v_ord.order_no,
        jsonb_build_object('order_id', v_ord.id, 'order_no', v_ord.order_no, 'status', 'pending_store')
      );
    end if;
    insert into public.notifications (user_id, type, title, body, data)
    select
      se.user_id,
      'order_update',
      'طلب جديد بانتظار القبول',
      'الطلب رقم #' || v_ord.order_no,
      jsonb_build_object('order_id', v_ord.id, 'order_no', v_ord.order_no, 'status', 'pending_store')
    from public.store_employees se
    where se.store_id = v_ord.store_id and se.is_active = true and se.employee_role = 'manager'
      and se.user_id is distinct from v_store_owner;
  end if;

  -- Notify online couriers when an order is ready for pickup (no customer phone/PII)
  if new.to_status = 'ready_for_pickup' then
    insert into public.notifications (user_id, type, title, body, data)
    select
      dp.user_id,
      'assignment_offer',
      'طلب جاهز للاستلام',
      'منطقة ' || v_ord.zone_id || ' — طلب #' || v_ord.order_no,
      jsonb_build_object('order_id', v_ord.id, 'zone_id', v_ord.zone_id)
    from public.driver_profiles dp
    join public.profiles p on p.id = dp.user_id
    where dp.is_online = true and p.is_active = true and p.role = 'courier';
  end if;

  return new;
end $$;

drop trigger if exists trg_notify_on_order_history on public.order_history;
create trigger trg_notify_on_order_history
  after insert on public.order_history
  for each row execute function public.notify_on_order_history();

create or replace function public.unregister_device_token(p_fcm_token text)
returns void
language plpgsql
security definer
set search_path = public as $$
begin
  delete from public.device_tokens
  where user_id = auth.uid() and fcm_token = p_fcm_token;
end $$;
revoke all on function public.unregister_device_token(text) from public, anon;
grant execute on function public.unregister_device_token(text) to authenticated;
