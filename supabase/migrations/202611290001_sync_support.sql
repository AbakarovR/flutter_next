-- OilPro: поддержка синхронизации. Применять ПОСЛЕ 202610270001_initial_schema.sql.
-- Что делает:
--   1) расширяет список видов товара под приложение;
--   2) разрешает отрицательный остаток (физический факт нельзя отклонить);
--   3) добавляет sync_seq и защиту «старая версия не затирает новую»;
--   4) pull_changes: все изменения мастерской одним запросом;
--   5) create_workshop: безопасное создание мастерской с лимитом.

-- 1. Виды товара: те же значения, что ProductKind в приложении.
alter table public.products drop constraint if exists products_kind_check;
alter table public.products add constraint products_kind_check check (kind in (
  'oil', 'filter', 'fluid', 'gearOil', 'other',
  'oilFilter', 'airFilter', 'cabinFilter', 'antifreeze', 'tosol',
  'distilledWater', 'washerFluid', 'brakeFluid',
  'sparkPlug', 'ignitionCoil', 'ignitionModule'
));

-- 2. Отрицательный остаток разрешён: приложение само не даёт продать
-- сверх остатка, а если две кассы продали последний литр, сервер примет
-- оба движения, и остаток покажет минус для проверки.
alter table public.products drop constraint if exists products_stock_milli_check;

create or replace function private.apply_stock_movement()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.products
  set stock_milli = stock_milli + new.delta_milli,
      updated_at = greatest(updated_at, now())
  where workspace_id = new.workspace_id
    and id = new.product_id;

  if not found then
    raise exception using
      errcode = '23503',
      message = 'Product for this stock movement does not exist';
  end if;

  return new;
end;
$$;

-- 3. Курсор синхронизации и защита от перезаписи новых данных старыми.
create sequence if not exists private.sync_seq;

create or replace function private.stamp_sync()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- Часы устройств могут врать: время из будущего обрезаем по серверному.
  new.updated_at := least(new.updated_at, now());

  -- Версия старее хранимой: молча пропускаем изменение (побеждает новая).
  if tg_op = 'UPDATE' and new.updated_at < old.updated_at then
    return null;
  end if;

  new.sync_seq := nextval('private.sync_seq');
  return new;
end;
$$;

revoke all on function private.stamp_sync() from public, anon, authenticated;

do $$
declare
  t text;
begin
  foreach t in array array[
    'clients', 'vehicles', 'products', 'orders', 'order_items',
    'stock_movements', 'sales', 'expenses'
  ] loop
    execute format(
      'alter table public.%I add column if not exists sync_seq bigint not null default 0', t);
    execute format(
      'update public.%I set sync_seq = nextval(''private.sync_seq'') where sync_seq = 0', t);
    execute format(
      'create index if not exists %I on public.%I (workspace_id, sync_seq)',
      t || '_workspace_sync_idx', t);
    execute format('drop trigger if exists %I on public.%I', t || '_stamp_sync', t);
    execute format(
      'create trigger %I before insert or update on public.%I '
      'for each row execute function private.stamp_sync()',
      t || '_stamp_sync', t);
  end loop;
end;
$$;

-- 4. Все изменения мастерской одним запросом, по возрастанию sync_seq.
-- Клиент передаёт последний полученный номер (с небольшим запасом назад)
-- и повторяет вызов, пока не вернётся меньше p_limit строк.
-- security invoker: права и RLS проверяются от имени вызывающего.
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

-- 5. Мастерскую создаёт только эта функция: так не нужен INSERT ... RETURNING
-- под RLS (членство появляется триггером уже после вставки), и можно
-- ограничить число мастерских на пользователя.
create or replace function public.create_workshop(p_name text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := (select auth.uid());
  v_id uuid;
begin
  if v_user is null then
    raise exception using errcode = '28000', message = 'Not authenticated';
  end if;

  if (select count(*) from public.workshops
       where created_by = v_user and deleted_at is null) >= 5 then
    raise exception using errcode = '23514',
      message = 'Workshop limit reached';
  end if;

  insert into public.workshops (name, created_by)
  values (trim(p_name), v_user)
  returning id into v_id;

  return v_id;
end;
$$;

revoke all on function public.create_workshop(text) from public, anon;
grant execute on function public.create_workshop(text) to authenticated;

drop policy if exists workshops_creator_insert on public.workshops;
revoke insert on table public.workshops from authenticated;