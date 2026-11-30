-- 工事かんたん請求：容量自動取得セットアップ
-- 対象：既存の工事かんたん請求Supabaseプロジェクト
-- Supabase Dashboard > SQL Editor で、管理者としてこのファイル全体を1回実行してください。
-- データベース容量は現在のDB全体のバイト数のみを返します。
-- 年間試算は登録済み最大現場のJSONデータ容量を基準にした概算です。
-- service_role key やDB接続情報をブラウザーへ公開しません。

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
  ) then
    raise exception 'team_member_required' using errcode = '42501';
  end if;

  return pg_database_size(current_database())::bigint;
end;
$$;

revoke all on function public.get_database_usage_bytes() from public;
revoke all on function public.get_database_usage_bytes() from anon;
grant execute on function public.get_database_usage_bytes() to authenticated;


-- 工事かんたん請求：登録済み最大現場と年間365件の容量試算
-- Supabase SQL Editorで管理者として1回だけ実行してください。
-- チームメンバーに対し、現場ごとの容量最大値（バイト数）のみを返します。
create or replace function public.get_largest_project_payload_bytes()
returns bigint
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  with field_doc as (
    select payload
    from public.shared_documents
    where document_key = 'field_data'
      and exists (
        select 1 from public.team_members
        where user_id = auth.uid()
          and is_active = true
      )
  ),
  projects as (
    select project, project->>'id' as project_id
    from field_doc,
         jsonb_array_elements(coalesce(payload->'projects', '[]'::jsonb)) as project_rows(project)
  ),
  sizes as (
    select pg_column_size(jsonb_build_object(
      'project', projects.project,
      'visits', coalesce((
        select jsonb_agg(item)
        from field_doc,
             jsonb_array_elements(coalesce(payload->'visits', '[]'::jsonb)) as visits_rows(item)
        where item->>'projectId' = projects.project_id
      ), '[]'::jsonb),
      'dimensions', coalesce((
        select jsonb_agg(item)
        from field_doc,
             jsonb_array_elements(coalesce(payload->'dimensions', '[]'::jsonb)) as dimensions_rows(item)
        where item->>'projectId' = projects.project_id
      ), '[]'::jsonb),
      'schedules', coalesce((
        select jsonb_agg(item)
        from field_doc,
             jsonb_array_elements(coalesce(payload->'schedules', '[]'::jsonb)) as schedules_rows(item)
        where item->>'projectId' = projects.project_id
      ), '[]'::jsonb),
      'pdfs', coalesce((
        select jsonb_agg(item)
        from field_doc,
             jsonb_array_elements(coalesce(payload->'pdfs', '[]'::jsonb)) as pdfs_rows(item)
        where item->>'projectId' = projects.project_id
      ), '[]'::jsonb)
    ))::bigint as bytes
    from projects
  )
  select coalesce(max(bytes), 0)::bigint from sizes;
$$;

revoke all on function public.get_largest_project_payload_bytes() from public;
revoke all on function public.get_largest_project_payload_bytes() from anon;
grant execute on function public.get_largest_project_payload_bytes() to authenticated;

