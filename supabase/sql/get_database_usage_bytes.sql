-- 工事かんたん請求：データベース容量の読み取り専用RPC
-- Supabase SQL Editorで管理者として1回だけ実行してください。
-- 現在接続中のDB全体のサイズ（バイト）のみを返します。行データは返しません。
create or replace function public.get_database_usage_bytes()
returns bigint
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  if auth.uid() is null or not exists (
    select 1
    from public.team_members
    where user_id = auth.uid()
      and is_active = true
  ) then
    raise exception 'team_member_required' using errcode = '42501';
  end if;

  return pg_database_size(current_database())::bigint;
end;
$$;

revoke all on function public.get_database_usage_bytes() from public;
revoke all on function public.get_database_usage_bytes() from anon;
grant execute on function public.get_database_usage_bytes() to authenticated;
