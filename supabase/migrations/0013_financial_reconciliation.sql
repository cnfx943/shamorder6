-- ShamOrder v3.7 — Milestone 7: Financial Correctness, Zero-Amount Guard & Reconciliation

create unique index if not exists idx_fin_tx_unique_receipt_ref
  on public.financial_transactions (lower(regexp_replace(receipt_ref, '\s+', '', 'g')))
  where receipt_ref is not null and btrim(receipt_ref) <> '';

-- Zero-amount safe complete_delivery with require_role & audit_logs
create or replace function public.complete_delivery(p_order_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_ord public.orders%rowtype;
begin
  perform public.require_role('courier', 'admin');

  select * into v_ord from public.orders where id = p_order_id for update;
  if not found or v_ord.status <> 'on_the_way' or v_ord.assigned_driver_id <> v_uid then
    raise exception 'Forbidden or invalid order state';
  end if;

  update public.orders set status = 'delivered', delivered_at = now() where id = p_order_id;
  update public.delivery_assignments
  set status = 'completed', ended_at = now()
  where order_id = p_order_id and driver_id = v_uid and status = 'accepted';

  if v_ord.payment_method = 'cash_on_delivery' then
    update public.payments
    set status = 'cash_collected', collected_by_driver_id = v_uid, collected_at = now()
    where order_id = p_order_id;

    insert into public.driver_balances (driver_id, wallet_balance_syp, cash_due_syp)
    values (v_uid, 0, v_ord.total_syp)
    on conflict (driver_id) do update
      set cash_due_syp = public.driver_balances.cash_due_syp + excluded.cash_due_syp,
          updated_at = now();

    if v_ord.total_syp > 0 then
      insert into public.financial_transactions (driver_id, order_id, tx_type, amount_syp, note, created_by)
      values (v_uid, p_order_id, 'cod_collected', v_ord.total_syp, 'COD collected on delivery', v_uid);
    end if;
  end if;

  insert into public.store_balances (store_id, payable_balance_syp, total_earned_syp, total_commission_syp)
  values (v_ord.store_id, v_ord.store_net_syp, v_ord.store_net_syp, v_ord.commission_syp)
  on conflict (store_id) do update
    set payable_balance_syp = public.store_balances.payable_balance_syp + excluded.payable_balance_syp,
        total_earned_syp = public.store_balances.total_earned_syp + excluded.total_earned_syp,
        total_commission_syp = public.store_balances.total_commission_syp + excluded.total_commission_syp,
        updated_at = now();

  if v_ord.store_net_syp > 0 then
    insert into public.financial_transactions (store_id, order_id, tx_type, amount_syp, note, created_by)
    values (v_ord.store_id, p_order_id, 'store_order_credit', v_ord.store_net_syp, 'Store net credit for delivered order', v_uid);
  end if;
  if v_ord.commission_syp > 0 then
    insert into public.financial_transactions (store_id, order_id, tx_type, amount_syp, note, created_by)
    values (v_ord.store_id, p_order_id, 'platform_commission', v_ord.commission_syp, 'Platform commission for delivered order', v_uid);
  end if;

  insert into public.order_history (order_id, actor_id, from_status, to_status, note)
  values (p_order_id, v_uid, 'on_the_way', 'delivered', 'Order delivered');

  perform public.write_audit_log(
    v_uid, 'complete_delivery', 'orders', p_order_id::text,
    jsonb_build_object('status', 'on_the_way'),
    jsonb_build_object('status', 'delivered', 'store_net_syp', v_ord.store_net_syp, 'commission_syp', v_ord.commission_syp)
  );

  return jsonb_build_object('order_id', p_order_id, 'status', 'delivered');
end $$;
revoke all on function public.complete_delivery(uuid) from public, anon;
grant execute on function public.complete_delivery(uuid) to authenticated;

-- Hardened settlement RPCs with require_role, receipt checks & audit logs
create or replace function public.settle_driver_cash(
  p_driver_id uuid,
  p_amount_syp bigint,
  p_receipt_ref text,
  p_idempotency_key uuid
)
returns bigint
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_bal public.driver_balances%rowtype;
  v_clean_ref text := btrim(coalesce(p_receipt_ref, ''));
begin
  perform public.require_role('admin', 'accountant');
  if p_amount_syp <= 0 or p_idempotency_key is null or char_length(v_clean_ref) < 2 then
    raise exception 'Invalid settlement arguments';
  end if;

  select * into v_bal from public.driver_balances where driver_id = p_driver_id for update;
  if exists (select 1 from public.financial_transactions where idempotency_key = p_idempotency_key) then
    return coalesce(v_bal.cash_due_syp, 0);
  end if;
  if not found or v_bal.cash_due_syp < p_amount_syp then
    raise exception 'Insufficient cash_due_syp balance';
  end if;

  update public.driver_balances
  set cash_due_syp = cash_due_syp - p_amount_syp, updated_at = now()
  where driver_id = p_driver_id
  returning cash_due_syp into v_bal.cash_due_syp;

  insert into public.financial_transactions (idempotency_key, driver_id, tx_type, amount_syp, receipt_ref, note, created_by)
  values (p_idempotency_key, p_driver_id, 'driver_cash_settlement', -p_amount_syp, v_clean_ref, 'Driver COD cash settlement', v_uid);

  perform public.write_audit_log(
    v_uid, 'settle_driver_cash', 'driver_balances', p_driver_id::text, null,
    jsonb_build_object('amount_syp', p_amount_syp, 'receipt_ref', v_clean_ref, 'new_cash_due_syp', v_bal.cash_due_syp)
  );
  return v_bal.cash_due_syp;
end $$;
revoke all on function public.settle_driver_cash(uuid, bigint, text, uuid) from public, anon;
grant execute on function public.settle_driver_cash(uuid, bigint, text, uuid) to authenticated;

create or replace function public.topup_driver_balance(
  p_driver_id uuid,
  p_amount_syp bigint,
  p_note text,
  p_idempotency_key uuid
)
returns bigint
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_allow boolean;
  v_new_bal bigint;
begin
  perform public.require_role('admin', 'accountant');
  if p_amount_syp <= 0 or p_idempotency_key is null then
    raise exception 'Invalid topup arguments';
  end if;

  if exists (select 1 from public.financial_transactions where idempotency_key = p_idempotency_key) then
    select wallet_balance_syp into v_new_bal from public.driver_balances where driver_id = p_driver_id;
    return coalesce(v_new_bal, 0);
  end if;

  select allow_topup into v_allow from public.driver_profiles where user_id = p_driver_id;
  if not coalesce(v_allow, false) then
    raise exception 'Top-up is disabled for this driver';
  end if;

  insert into public.driver_balances (driver_id, wallet_balance_syp, cash_due_syp)
  values (p_driver_id, p_amount_syp, 0)
  on conflict (driver_id) do update
    set wallet_balance_syp = public.driver_balances.wallet_balance_syp + excluded.wallet_balance_syp,
        updated_at = now()
  returning wallet_balance_syp into v_new_bal;

  insert into public.financial_transactions (idempotency_key, driver_id, tx_type, amount_syp, note, created_by)
  values (p_idempotency_key, p_driver_id, 'driver_topup', p_amount_syp, coalesce(btrim(p_note), 'Driver top-up'), v_uid);

  perform public.write_audit_log(
    v_uid, 'topup_driver_balance', 'driver_balances', p_driver_id::text, null,
    jsonb_build_object('amount_syp', p_amount_syp, 'new_wallet_balance_syp', v_new_bal)
  );
  return v_new_bal;
end $$;
revoke all on function public.topup_driver_balance(uuid, bigint, text, uuid) from public, anon;
grant execute on function public.topup_driver_balance(uuid, bigint, text, uuid) to authenticated;

create or replace function public.settle_store_balance(
  p_store_id uuid,
  p_amount_syp bigint,
  p_receipt_ref text,
  p_idempotency_key uuid
)
returns bigint
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_bal public.store_balances%rowtype;
  v_clean_ref text := btrim(coalesce(p_receipt_ref, ''));
begin
  perform public.require_role('admin', 'accountant');
  if p_amount_syp <= 0 or p_idempotency_key is null or char_length(v_clean_ref) < 2 then
    raise exception 'Invalid store settlement arguments';
  end if;

  select * into v_bal from public.store_balances where store_id = p_store_id for update;
  if exists (select 1 from public.financial_transactions where idempotency_key = p_idempotency_key) then
    return coalesce(v_bal.payable_balance_syp, 0);
  end if;
  if not found or v_bal.payable_balance_syp < p_amount_syp then
    raise exception 'Insufficient store payable_balance_syp';
  end if;

  update public.store_balances
  set payable_balance_syp = payable_balance_syp - p_amount_syp, updated_at = now()
  where store_id = p_store_id
  returning payable_balance_syp into v_bal.payable_balance_syp;

  insert into public.financial_transactions (idempotency_key, store_id, tx_type, amount_syp, receipt_ref, note, created_by)
  values (p_idempotency_key, p_store_id, 'store_settlement', -p_amount_syp, v_clean_ref, 'Store balance settlement', v_uid);

  perform public.write_audit_log(
    v_uid, 'settle_store_balance', 'store_balances', p_store_id::text, null,
    jsonb_build_object('amount_syp', p_amount_syp, 'receipt_ref', v_clean_ref, 'new_payable_balance_syp', v_bal.payable_balance_syp)
  );
  return v_bal.payable_balance_syp;
end $$;
revoke all on function public.settle_store_balance(uuid, bigint, text, uuid) from public, anon;
grant execute on function public.settle_store_balance(uuid, bigint, text, uuid) to authenticated;

-- Reconciliation RPCs (admin/accountant only)
create or replace function public.reconcile_driver_balances()
returns table (
  driver_id uuid,
  cash_due_table bigint,
  cash_due_ledger bigint,
  cash_drift bigint,
  wallet_table bigint,
  wallet_ledger bigint,
  wallet_drift bigint
)
language plpgsql
stable
security definer
set search_path = public as $$
begin
  perform public.require_role('admin', 'accountant');
  return query
  select
    db.driver_id,
    db.cash_due_syp,
    coalesce(sum(ft.amount_syp) filter (where ft.tx_type in ('cod_collected', 'driver_cash_settlement')), 0)::bigint,
    (db.cash_due_syp - coalesce(sum(ft.amount_syp) filter (where ft.tx_type in ('cod_collected', 'driver_cash_settlement')), 0))::bigint,
    db.wallet_balance_syp,
    coalesce(sum(ft.amount_syp) filter (where ft.tx_type in ('driver_topup', 'adjustment')), 0)::bigint,
    (db.wallet_balance_syp - coalesce(sum(ft.amount_syp) filter (where ft.tx_type in ('driver_topup', 'adjustment')), 0))::bigint
  from public.driver_balances db
  left join public.financial_transactions ft on ft.driver_id = db.driver_id
  group by db.driver_id, db.cash_due_syp, db.wallet_balance_syp;
end $$;
revoke all on function public.reconcile_driver_balances() from public, anon;
grant execute on function public.reconcile_driver_balances() to authenticated;

create or replace function public.reconcile_store_balances()
returns table (
  store_id uuid,
  payable_table bigint,
  payable_ledger bigint,
  payable_drift bigint
)
language plpgsql
stable
security definer
set search_path = public as $$
begin
  perform public.require_role('admin', 'accountant');
  return query
  select
    sb.store_id,
    sb.payable_balance_syp,
    coalesce(sum(ft.amount_syp) filter (where ft.tx_type in ('store_order_credit', 'store_settlement')), 0)::bigint,
    (sb.payable_balance_syp - coalesce(sum(ft.amount_syp) filter (where ft.tx_type in ('store_order_credit', 'store_settlement')), 0))::bigint
  from public.store_balances sb
  left join public.financial_transactions ft on ft.store_id = sb.store_id
  group by sb.store_id, sb.payable_balance_syp;
end $$;
revoke all on function public.reconcile_store_balances() from public, anon;
grant execute on function public.reconcile_store_balances() to authenticated;
