
create or replace function public.save_shared_document(
  p_document_key text,
  p_payload jsonb,
  p_expected_revision bigint
)
returns table(document_key text, revision bigint, updated_at timestamptz)
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  saved public.shared_documents%rowtype;
  current_payload jsonb;
  caller_id uuid := auth.uid();
begin
  if caller_id is null or not exists (
    select 1 from public.team_members
    where user_id = caller_id
  ) then
    raise exception 'not_a_team_member' using errcode = '42501';
  end if;

  if p_document_key not in ('field_data','invoice_data') then
    raise exception 'invalid_document_key' using errcode = '22023';
  end if;

  if p_payload is null then
    raise exception 'payload_required' using errcode = '22023';
  end if;

  -- Bulk reset and normal saves use the same advisory lock so an old in-flight
  -- save cannot race the reset operation.
  perform pg_advisory_xact_lock(hashtext('kouji_shared_document:' || p_document_key));

  select payload into current_payload
  from public.shared_documents
  where shared_documents.document_key = p_document_key
  for update;

  -- Once an admin reset has installed an epoch, only clients that have first
  -- loaded that exact epoch may save. Old/offline clients are rejected.
  if found and current_payload ? '__restoreEpoch'
     and coalesce(p_payload->>'__restoreEpoch','') <> coalesce(current_payload->>'__restoreEpoch','') then
    raise exception 'data_reset_required' using errcode = '55000';
  end if;

  if p_expected_revision = 0 then
    insert into public.shared_documents
      (document_key, payload, revision, updated_at, updated_by)
    values
      (p_document_key, p_payload, 1, now(), caller_id)
    on conflict on constraint shared_documents_pkey do nothing
    returning * into saved;
  elsif p_expected_revision > 0 then
    update public.shared_documents
       set payload = p_payload,
           revision = shared_documents.revision + 1,
           updated_at = now(),
           updated_by = caller_id
     where shared_documents.document_key = p_document_key
       and shared_documents.revision = p_expected_revision
    returning * into saved;
  else
    raise exception 'invalid_expected_revision' using errcode = '22023';
  end if;

  if saved.document_key is null then
    raise exception 'revision_conflict' using errcode = '40001';
  end if;

  return query select saved.document_key, saved.revision, saved.updated_at;
end;
$$;

revoke all on function public.save_shared_document(text,jsonb,bigint) from public;
revoke all on function public.save_shared_document(text,jsonb,bigint) from anon;
grant execute on function public.save_shared_document(text,jsonb,bigint) to authenticated;
