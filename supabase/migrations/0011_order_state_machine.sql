-- ShamOrder v3.7 — Milestone 5: Database-Level Order State Machine Enforcement

create or replace function public.is_valid_order_transition(
  p_from public.order_status,
  p_to public.order_status
)
returns boolean
language sql
immutable as $$
  select case p_from
    when 'pending_payment' then p_to in ('pending_store', 'rejected', 'cancelled')
    when 'pending_store'   then p_to in ('preparing', 'rejected', 'cancelled')
    when 'preparing'       then p_to in ('ready_for_pickup', 'cancelled')
    when 'ready_for_pickup' then p_to in ('on_the_way', 'cancelled')
    when 'on_the_way'      then p_to in ('delivered', 'ready_for_pickup', 'cancelled')
    else false
  end;
$$;

create or replace function public.enforce_order_state_machine()
returns trigger
language plpgsql as $$
begin
  if new.status is distinct from old.status then
    if not public.is_valid_order_transition(old.status, new.status) then
      raise exception 'Invalid order status transition from % to %', old.status, new.status;
    end if;
  end if;
  return new;
end $$;

drop trigger if exists trg_enforce_order_state_machine on public.orders;
create trigger trg_enforce_order_state_machine
  before update of status on public.orders
  for each row execute function public.enforce_order_state_machine();
