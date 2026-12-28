create or replace function private.guard_order_status()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare v_net bigint;
begin
  if (old.status = 'completed' and new.status = 'draft')
     or (old.deleted_at is null and new.deleted_at is not null) then
    select coalesce(sum(delta_milli), 0) into v_net
      from public.stock_movements
     where workspace_id = old.workspace_id and order_id = old.id;
    if v_net < 0 then
      new.status := old.status;
      new.completed_at := old.completed_at;
      new.deleted_at := old.deleted_at;
    end if;
  end if;
  return new;
end;
$$;
revoke all on function private.guard_order_status() from public, anon, authenticated;
drop trigger if exists orders_guard_status on public.orders;
create trigger orders_guard_status before update on public.orders
for each row execute function private.guard_order_status();

create or replace function private.sync_order_status()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare v_net bigint;
begin
  if new.order_id is null then return new; end if;
  select coalesce(sum(delta_milli), 0) into v_net
    from public.stock_movements
   where workspace_id = new.workspace_id and order_id = new.order_id;
  if v_net < 0 then
    update public.orders
       set status = 'completed',
           completed_at = coalesce(completed_at, new.created_at),
           updated_at = greatest(updated_at, now())
     where workspace_id = new.workspace_id and id = new.order_id
       and status <> 'completed';
  elsif v_net = 0 then
    update public.orders
       set status = 'draft', completed_at = null,
           updated_at = greatest(updated_at, now())
     where workspace_id = new.workspace_id and id = new.order_id
       and status <> 'draft';
  end if;
  return new;
end;
$$;
revoke all on function private.sync_order_status() from public, anon, authenticated;
drop trigger if exists stock_movements_sync_order on public.stock_movements;
create trigger stock_movements_sync_order after insert on public.stock_movements
for each row execute function private.sync_order_status();

create or replace function public.reserve_order(
  p_workspace_id uuid, p_order_id uuid, p_total bigint, p_movements jsonb
) returns void language plpgsql security definer set search_path = ''
as $$
declare
  v_status text;
  v_short record;
begin
  if not private.is_workspace_member(p_workspace_id) then
    raise exception using errcode = '42501', message = 'Access denied';
  end if;

  select status into v_status from public.orders
   where workspace_id = p_workspace_id and id = p_order_id
     and deleted_at is null for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Order is not synced yet';
  end if;

  if not exists (
    select 1 from jsonb_array_elements(p_movements) m
     where not exists (
       select 1 from public.stock_movements s
        where s.workspace_id = p_workspace_id and s.id = (m->>'id')::uuid)
  ) then return; end if;

  if v_status = 'completed' then
    raise exception using errcode = 'P0001',
      message = 'Заказ уже проведён на другом устройстве.';
  end if;

  if exists (
    select 1
      from (select (m->>'product_id')::uuid as product_id,
                   -(m->>'delta_milli')::bigint as qty
              from jsonb_array_elements(p_movements) m) want
      full join (select product_id, sum(qty_milli)::bigint as qty
                   from public.order_items
                  where workspace_id = p_workspace_id and order_id = p_order_id
                    and deleted_at is null and product_id is not null
                  group by product_id) have using (product_id)
     where want.qty is distinct from have.qty
  ) then
    raise exception using errcode = 'P0001',
      message = 'Состав заказа отличается от облачного. Синхронизируйте и повторите.';
  end if;

  perform 1 from public.products
    where workspace_id = p_workspace_id
      and id in (select (m->>'product_id')::uuid
                   from jsonb_array_elements(p_movements) m)
    order by id for update;

  select p.name, p.stock_milli into v_short
    from jsonb_array_elements(p_movements) m
    join public.products p
      on p.workspace_id = p_workspace_id and p.id = (m->>'product_id')::uuid
   where p.stock_milli < -(m->>'delta_milli')::bigint
   limit 1;
  if found then
    raise exception using errcode = 'P0001',
      message = format('Недостаточно товара «%s»: в облаке осталось %s.',
        v_short.name, trim_scale(v_short.stock_milli / 1000.0));
  end if;

  insert into public.stock_movements
    (id, workspace_id, product_id, kind, delta_milli, note, order_id)
  select (m->>'id')::uuid, p_workspace_id, (m->>'product_id')::uuid, 'sale',
         (m->>'delta_milli')::bigint, 'Заказ-наряд', p_order_id
    from jsonb_array_elements(p_movements) m;

  update public.orders
     set status = 'completed', completed_at = now(),
         total_kopecks = p_total, updated_at = now()
   where workspace_id = p_workspace_id and id = p_order_id;
end;
$$;
revoke all on function public.reserve_order(uuid, uuid, bigint, jsonb) from public, anon;
grant execute on function public.reserve_order(uuid, uuid, bigint, jsonb) to authenticated;

create or replace function public.reserve_sale(
  p_workspace_id uuid, p_sale_id uuid, p_movement_id uuid,
  p_product_id uuid, p_qty bigint, p_price bigint, p_note text default null
) returns void language plpgsql security definer set search_path = ''
as $$
declare v_product record;
begin
  if not private.is_workspace_member(p_workspace_id) then
    raise exception using errcode = '42501', message = 'Access denied';
  end if;

  select name, cost_kopecks, stock_milli into v_product from public.products
   where workspace_id = p_workspace_id and id = p_product_id
     and deleted_at is null for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Product is not synced yet';
  end if;

  if exists (select 1 from public.stock_movements
              where workspace_id = p_workspace_id and id = p_movement_id) then
    return;
  end if;

  if v_product.stock_milli < p_qty then
    raise exception using errcode = 'P0001',
      message = format('Недостаточно товара «%s»: в облаке осталось %s.',
        v_product.name, trim_scale(v_product.stock_milli / 1000.0));
  end if;

  insert into public.sales
    (id, workspace_id, product_id, title, qty_milli, price_kopecks,
     cost_kopecks, note)
  values (p_sale_id, p_workspace_id, p_product_id, v_product.name, p_qty,
          p_price, v_product.cost_kopecks, nullif(trim(p_note), ''));

  insert into public.stock_movements
    (id, workspace_id, product_id, kind, delta_milli, note)
  values (p_movement_id, p_workspace_id, p_product_id, 'sale', -p_qty,
          'Продажа без заказа');
end;
$$;
revoke all on function public.reserve_sale(uuid, uuid, uuid, uuid, bigint, bigint, text) from public, anon;
grant execute on function public.reserve_sale(uuid, uuid, uuid, uuid, bigint, bigint, text) to authenticated;