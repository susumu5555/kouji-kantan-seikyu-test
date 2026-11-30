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
