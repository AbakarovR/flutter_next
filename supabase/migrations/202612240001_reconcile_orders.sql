create table if not exists private.dirty_orders (
  workspace_id uuid not null,
  order_id uuid not null,
  refused_delete_at timestamptz,
  primary key (workspace_id, order_id)
);

-- Помечаем заказы, состав или движения которых изменились.
create or replace function private.mark_order_dirty()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.order_id is not null then
    insert into private.dirty_orders (workspace_id, order_id)
    values (new.workspace_id, new.order_id)
    on conflict do nothing;
  end if;
  return new;
end;
$$;
revoke all on function private.mark_order_dirty() from public, anon, authenticated;

drop trigger if exists order_items_mark_dirty on public.order_items;
create trigger order_items_mark_dirty after insert or update on public.order_items
for each row execute function private.mark_order_dirty();
drop trigger if exists stock_movements_mark_dirty on public.stock_movements;
create trigger stock_movements_mark_dirty after insert on public.stock_movements
for each row execute function private.mark_order_dirty();

-- Отклонённое удаление запоминаем, чтобы вернуть строки заказа.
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
      if new.deleted_at is not null then
        insert into private.dirty_orders (workspace_id, order_id, refused_delete_at)
        values (old.workspace_id, old.id, new.deleted_at)
        on conflict (workspace_id, order_id)
        do update set refused_delete_at = excluded.refused_delete_at;
      end if;
      new.status := old.status;
      new.completed_at := old.completed_at;
      new.deleted_at := old.deleted_at;
    end if;
  end if;
  return new;
end;
$$;

-- Движения сверки не меняют статус заказа.
create or replace function private.sync_order_status()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare v_net bigint;
begin
  if new.order_id is null or new.note = 'Сверка заказа' then return new; end if;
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

create or replace function public.reconcile_orders(
  p_workspace_id uuid, p_deleted uuid[] default '{}'
) returns void language plpgsql security definer set search_path = ''
as $$
declare v_mark record;
begin
  if not private.is_workspace_member(p_workspace_id) then
    raise exception using errcode = '42501', message = 'Access denied';
  end if;

  -- 1. Офлайн «вернул и удалил»: после движений заказ уже черновик.
  with gone as (
    update public.orders set deleted_at = now(), updated_at = now()
     where workspace_id = p_workspace_id and id = any(p_deleted)
       and status = 'draft' and deleted_at is null
    returning id
  ), items as (
    update public.order_items i set deleted_at = now(), updated_at = now()
      from gone where i.workspace_id = p_workspace_id
       and i.order_id = gone.id and i.deleted_at is null
  )
  update public.payments p set deleted_at = now(), updated_at = now()
    from gone where p.workspace_id = p_workspace_id
     and p.order_id = gone.id and p.deleted_at is null;

  -- 2. Сверяем изменённые заказы.
  for v_mark in
    select order_id, refused_delete_at from private.dirty_orders
     where workspace_id = p_workspace_id
     for update skip locked
  loop
    perform 1 from public.orders
      where workspace_id = p_workspace_id and id = v_mark.order_id for update;

    if v_mark.refused_delete_at is not null and exists (
      select 1 from public.orders
       where workspace_id = p_workspace_id and id = v_mark.order_id
         and status = 'completed' and deleted_at is null
    ) then
      update public.order_items set deleted_at = null, updated_at = now()
       where workspace_id = p_workspace_id and order_id = v_mark.order_id
         and deleted_at = v_mark.refused_delete_at;
      update public.payments set deleted_at = null, updated_at = now()
       where workspace_id = p_workspace_id and order_id = v_mark.order_id
         and deleted_at = v_mark.refused_delete_at;
    end if;

    if exists (
      select 1 from public.orders o
       where o.workspace_id = p_workspace_id and o.id = v_mark.order_id
         and o.status = 'completed' and o.deleted_at is null
         and exists (select 1 from public.stock_movements s
                      where s.workspace_id = p_workspace_id and s.order_id = o.id)
    ) then
      insert into public.stock_movements
        (workspace_id, product_id, kind, delta_milli, note, order_id)
      select p_workspace_id, product_id, 'adjustment',
             -(coalesce(want.qty, 0) + coalesce(have.delta, 0)),
             'Сверка заказа', v_mark.order_id
        from (select product_id, sum(qty_milli)::bigint as qty
                from public.order_items
               where workspace_id = p_workspace_id and order_id = v_mark.order_id
                 and deleted_at is null and product_id is not null
               group by product_id) want
        full join (select product_id, sum(delta_milli)::bigint as delta
                     from public.stock_movements
                    where workspace_id = p_workspace_id
                      and order_id = v_mark.order_id
                    group by product_id) have using (product_id)
       where coalesce(want.qty, 0) + coalesce(have.delta, 0) <> 0;

      update public.orders o
         set total_kopecks = t.total, updated_at = now()
        from (select coalesce(sum((qty_milli * price_kopecks + 500) / 1000), 0)::bigint
                       as total
                from public.order_items
               where workspace_id = p_workspace_id and order_id = v_mark.order_id
                 and deleted_at is null) t
       where o.workspace_id = p_workspace_id and o.id = v_mark.order_id
         and o.total_kopecks <> t.total;
    end if;

    delete from private.dirty_orders
     where workspace_id = p_workspace_id and order_id = v_mark.order_id;
  end loop;
end;
$$;
revoke all on function public.reconcile_orders(uuid, uuid[]) from public, anon;
grant execute on function public.reconcile_orders(uuid, uuid[]) to authenticated;