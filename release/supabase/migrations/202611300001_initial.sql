-- 工事かんたん請求 完成版 v274 / 独立Supabase初期構築
-- 実行先: kouji-kantan-release の SQL Editor
-- このSQLは新規プロジェクト専用。既存のテスト/本番Supabaseでは実行しないこと。

begin;

create table if not exists public.team_members (
  user_id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null,
  role text not null default 'member' check (role in ('admin','member')),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.shared_documents (
  document_key text primary key check (document_key in ('field_data','invoice_data')),
  revision bigint not null default 1 check (revision >= 1),
  payload jsonb not null,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id) on delete set null
);

alter table public.team_members enable row level security;
alter table public.shared_documents enable row level security;

revoke all on table public.team_members from anon, authenticated;
grant select on table public.team_members to authenticated;
revoke all on table public.shared_documents from anon, authenticated;
grant select on table public.shared_documents to authenticated;

drop policy if exists "team_members_read_self" on public.team_members;
create policy "team_members_read_self"
on public.team_members for select to authenticated
using (user_id = (select auth.uid()) and is_active = true);

create or replace function public.is_active_team_member()
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.team_members
    where user_id = (select auth.uid()) and is_active = true
  );
$$;

create or replace function public.is_team_member_storage_path(p_name text)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.team_members
    where user_id::text = split_part(coalesce(p_name,''), '/', 1)
      and is_active = true
  );
$$;

revoke all on function public.is_active_team_member() from public, anon;
revoke all on function public.is_team_member_storage_path(text) from public, anon;
grant execute on function public.is_active_team_member() to authenticated;
grant execute on function public.is_team_member_storage_path(text) to authenticated;

drop policy if exists "shared_documents_read_team" on public.shared_documents;
create policy "shared_documents_read_team"
on public.shared_documents for select to authenticated
using ((select public.is_active_team_member()));

create or replace function public.save_shared_document(
  p_document_key text,
  p_payload jsonb,
  p_expected_revision bigint
)
returns table(revision bigint, updated_at timestamptz)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_current_revision bigint;
  v_new_revision bigint;
  v_updated_at timestamptz;
begin
  if auth.uid() is null or not public.is_active_team_member() then
    raise exception 'team_member_required' using errcode = '42501';
  end if;

  if p_document_key is null or p_document_key not in ('field_data','invoice_data') then
    raise exception 'invalid_document_key' using errcode = '22023';
  end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'invalid_payload' using errcode = '22023';
  end if;

  if p_document_key = 'field_data' and (
    jsonb_typeof(p_payload->'projects') is distinct from 'array' or
    jsonb_typeof(p_payload->'visits') is distinct from 'array' or
    jsonb_typeof(p_payload->'dimensions') is distinct from 'array' or
    jsonb_typeof(p_payload->'schedules') is distinct from 'array' or
    jsonb_typeof(p_payload->'pdfs') is distinct from 'array'
  ) then
    raise exception 'invalid_field_payload' using errcode = '22023';
  end if;

  if p_document_key = 'invoice_data' and (
    jsonb_typeof(p_payload->'items') is distinct from 'array' or
    jsonb_typeof(p_payload->'jobs') is distinct from 'array' or
    jsonb_typeof(p_payload->'settings') is distinct from 'object'
  ) then
    raise exception 'invalid_invoice_payload' using errcode = '22023';
  end if;

  -- 同じ文書への同時初回登録も直列化する。
  perform pg_advisory_xact_lock(hashtext('kouji_shared_document:' || p_document_key));

  select d.revision into v_current_revision
  from public.shared_documents d
  where d.document_key = p_document_key
  for update;

  if not found then
    if coalesce(p_expected_revision, -1) <> 0 then
      raise exception 'revision_conflict: expected %, current 0', p_expected_revision
        using errcode = '40001';
    end if;

    insert into public.shared_documents(document_key, revision, payload, updated_at, updated_by)
    values (p_document_key, 1, p_payload, now(), auth.uid())
    returning shared_documents.revision, shared_documents.updated_at
    into v_new_revision, v_updated_at;
  else
    if p_expected_revision is distinct from v_current_revision then
      raise exception 'revision_conflict: expected %, current %', p_expected_revision, v_current_revision
        using errcode = '40001';
    end if;

    update public.shared_documents d
    set payload = p_payload,
        revision = d.revision + 1,
        updated_at = now(),
        updated_by = auth.uid()
    where d.document_key = p_document_key
    returning d.revision, d.updated_at into v_new_revision, v_updated_at;
  end if;

  return query select v_new_revision, v_updated_at;
end;
$$;

revoke all on function public.save_shared_document(text,jsonb,bigint) from public, anon;
grant execute on function public.save_shared_document(text,jsonb,bigint) to authenticated;

-- 初期状態は利用者データ0件。アプリ側の標準工事項目カタログは画面表示時に生成する。
insert into public.shared_documents(document_key, revision, payload)
values
('field_data', 1, '{"projects":[],"visits":[],"dimensions":[],"schedules":[],"pdfs":[]}'::jsonb),
('invoice_data', 1, '{"items":[],"jobs":[],"corporations":[],"settings":{"tax":10,"company":"","companyAddress":"","companyPhone":"","companyEmail":"","invoiceNumber":"","estimateSubject":"工事のお見積り","invoiceSubject":"工事代"}}'::jsonb)
on conflict (document_key) do nothing;

-- 写真PDFは非公開バケット。5人の有効メンバーがチーム内PDFを共有する。
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('field-pdfs', 'field-pdfs', false, 52428800, array['application/pdf'])
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "field_pdfs_team_select" on storage.objects;
create policy "field_pdfs_team_select"
on storage.objects for select to authenticated
using (bucket_id = 'field-pdfs'
  and (select public.is_active_team_member())
  and (select public.is_team_member_storage_path(name)));

drop policy if exists "field_pdfs_team_insert" on storage.objects;
create policy "field_pdfs_team_insert"
on storage.objects for insert to authenticated
with check (bucket_id = 'field-pdfs'
  and (select public.is_active_team_member())
  and (select public.is_team_member_storage_path(name)));

drop policy if exists "field_pdfs_team_update" on storage.objects;
create policy "field_pdfs_team_update"
on storage.objects for update to authenticated
using (bucket_id = 'field-pdfs'
  and (select public.is_active_team_member())
  and (select public.is_team_member_storage_path(name)))
with check (bucket_id = 'field-pdfs'
  and (select public.is_active_team_member())
  and (select public.is_team_member_storage_path(name)));

drop policy if exists "field_pdfs_team_delete" on storage.objects;
create policy "field_pdfs_team_delete"
on storage.objects for delete to authenticated
using (bucket_id = 'field-pdfs'
  and (select public.is_active_team_member())
  and (select public.is_team_member_storage_path(name)));

-- Realtime通知を有効化（既に登録済みなら何もしない）。
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public'
         and tablename = 'shared_documents'
     ) then
    alter publication supabase_realtime add table public.shared_documents;
  end if;
end $$;

commit;
