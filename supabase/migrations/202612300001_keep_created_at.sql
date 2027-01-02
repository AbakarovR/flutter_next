-- Время создания записи сохраняется серверное, строка не отклоняется.
create or replace function private.prevent_identity_change()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.id is distinct from old.id
     or new.workspace_id is distinct from old.workspace_id then
    raise exception 'Record identity is immutable';
  end if;
  new.created_at := old.created_at;
  return new;
end;
$$;