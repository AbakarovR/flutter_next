-- Realtime: устройства узнают об изменениях сразу. Данные по-прежнему
-- защищены правилами доступа: оповещения получают только участники
-- своей мастерской.
do $$
declare
  t text;
begin
  foreach t in array array[
    'clients', 'vehicles', 'products', 'orders', 'order_items',
    'stock_movements', 'payments', 'sales', 'expenses'
  ]
  loop
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime'
        and schemaname = 'public'
        and tablename = t
    ) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;