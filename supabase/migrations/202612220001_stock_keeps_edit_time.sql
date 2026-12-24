create or replace function private.apply_stock_movement()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.products
  set stock_milli = stock_milli + new.delta_milli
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