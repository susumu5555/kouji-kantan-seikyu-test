-- 工事かんたん請求：データベース容量の読み取り専用RPC
-- Supabase SQL Editorで管理者として1回だけ実行してください。
-- 返すのはDB全体の合計バイト数のみ。行データは返しません。
create or replace function public.get_database_usage_bytes()
returns bigint
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(sum(pg_database_size(datname)), 0)::bigint
  from pg_database
  where exists (
    select 1
    from public.team_members
    where user_id = auth.uid()
  );
$$;

revoke all on function public.get_database_usage_bytes() from public;
revoke all on function public.get_database_usage_bytes() from anon;
grant execute on function public.get_database_usage_bytes() to authenticated;
