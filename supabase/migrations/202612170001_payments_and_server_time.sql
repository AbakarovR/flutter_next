-- OilPro: оплаты заказов и время сервера.
-- Применять ПОСЛЕ 202611290001_sync_support.sql.

create table public.payments (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workshops(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  order_id uuid not null,
  amount_kopecks bigint not null check (amount_kopecks > 0),
  method text not null default 'cash'
    check (method in ('cash', 'card', 'transfer', 'other')),
  note text,
  sync_seq bigint not null default 0,
  unique (workspace_id, id),
  foreign key (workspace_id, order_id)
    references public.orders(workspace_id, id) on delete restrict
);

create index payments_workspace_order_idx
  on public.payments (workspace_id, order_id);
create index payments_workspace_sync_idx
  on public.payments (workspace_id, sync_seq);

create trigger payments_prevent_identity_change
  before update on public.payments
  for each row execute function private.prevent_identity_change();

create trigger payments_stamp_sync
  before insert or update on public.payments
  for each row execute function private.stamp_sync();

alter table public.payments enable row level security;
revoke all on table public.payments from anon, authenticated;
grant select, insert, update on table public.payments to authenticated;

create policy payments_member_select on public.payments
  for select to authenticated
  using ((select private.is_workspace_member(workspace_id)));
create policy payments_member_insert on public.payments
  for insert to authenticated
  with check ((select private.is_workspace_member(workspace_id)));
create policy payments_member_update on public.payments
  for update to authenticated
  using ((select private.is_workspace_member(workspace_id)))
  with check ((select private.is_workspace_member(workspace_id)));

-- Время сервера: приложение по нему поправляет часы устройства.
create or replace function public.server_time()
returns timestamptz
language sql
stable
security invoker
set search_path = ''
as $$ select now(); $$;

revoke all on function public.server_time() from public, anon;
grant execute on function public.server_time() to authenticated;

-- pull_changes теперь отдаёт и оплаты.
create or replace function public.pull_changes(
  p_workspace_id uuid,
  p_after bigint,
  p_limit integer default 500
)
returns table (tbl text, seq bigint, data jsonb)
language sql
stable
security invoker
set search_path = ''
as $$
  select x.tbl, x.seq, x.data
  from (
    (select 'clients'::text as tbl, t.sync_seq as seq, to_jsonb(t) as data
       from public.clients t
      where t.workspace_id = p_workspace_id and t.sync_seq > p_after
      order by t.sync_seq limit least(p_limit, 1000))
    union all
    (select 'vehicles'::text, t.sync_seq, to_jsonb(t)
       from public.vehicles t
      where t.workspace_id = p_workspace_id and t.sync_seq > p_after
      order by t.sync_seq limit least(p_limit, 1000))
    union all
    (select 'products'::text, t.sync_seq, to_jsonb(t)
       from public.products t
      where t.workspace_id = p_workspace_id and t.sync_seq > p_after
      order by t.sync_seq limit least(p_limit, 1000))
    union all
    (select 'orders'::text, t.sync_seq, to_jsonb(t)
       from public.orders t
      where t.workspace_id = p_workspace_id and t.sync_seq > p_after
      order by t.sync_seq limit least(p_limit, 1000))
    union all
    (select 'order_items'::text, t.sync_seq, to_jsonb(t)
       from public.order_items t
      where t.workspace_id = p_workspace_id and t.sync_seq > p_after
      order by t.sync_seq limit least(p_limit, 1000))
    union all
    (select 'stock_movements'::text, t.sync_seq, to_jsonb(t)
       from public.stock_movements t
      where t.workspace_id = p_workspace_id and t.sync_seq > p_after
      order by t.sync_seq limit least(p_limit, 1000))
    union all
    (select 'payments'::text, t.sync_seq, to_jsonb(t)
       from public.payments t
      where t.workspace_id = p_workspace_id and t.sync_seq > p_after
      order by t.sync_seq limit least(p_limit, 1000))
    union all
    (select 'sales'::text, t.sync_seq, to_jsonb(t)
       from public.sales t
      where t.workspace_id = p_workspace_id and t.sync_seq > p_after
      order by t.sync_seq limit least(p_limit, 1000))
    union all
    (select 'expenses'::text, t.sync_seq, to_jsonb(t)
       from public.expenses t
      where t.workspace_id = p_workspace_id and t.sync_seq > p_after
      order by t.sync_seq limit least(p_limit, 1000))
  ) x
  order by x.seq
  limit least(p_limit, 1000);
$$;

revoke all on function public.pull_changes(uuid, bigint, integer) from public, anon;
grant execute on function public.pull_changes(uuid, bigint, integer) to authenticated;