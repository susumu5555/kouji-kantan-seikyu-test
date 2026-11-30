
create or replace function public.admin_clear_registered_data()
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_actor uuid := auth.uid();
  v_epoch text := gen_random_uuid()::text;
  v_field jsonb;
  v_invoice jsonb;
  v_builtin_items jsonb := '[]'::jsonb;
  v_settings jsonb;
  v_field_counts jsonb;
  v_invoice_counts jsonb;
  v_custom_items integer := 0;
  v_revision_field bigint;
  v_revision_invoice bigint;
begin
  if v_actor is null or not exists (
    select 1 from public.team_members
    where user_id = v_actor and role = 'admin'
  ) then
    raise exception 'admin_required' using errcode = '42501';
  end if;

  -- Serialize with the normal save_shared_document RPCs.
  perform pg_advisory_xact_lock(hashtext('kouji_shared_document:field_data'));
  perform pg_advisory_xact_lock(hashtext('kouji_shared_document:invoice_data'));

  select payload into v_field
  from public.shared_documents
  where document_key = 'field_data'
  for update;

  select payload into v_invoice
  from public.shared_documents
  where document_key = 'invoice_data'
  for update;

  if v_field is null or v_invoice is null then
    raise exception 'shared_documents_missing';
  end if;

  v_field_counts := jsonb_build_object(
    'projects', case when jsonb_typeof(v_field->'projects') = 'array' then jsonb_array_length(v_field->'projects') else 0 end,
    'visits', case when jsonb_typeof(v_field->'visits') = 'array' then jsonb_array_length(v_field->'visits') else 0 end,
    'dimensions', case when jsonb_typeof(v_field->'dimensions') = 'array' then jsonb_array_length(v_field->'dimensions') else 0 end,
    'schedules', case when jsonb_typeof(v_field->'schedules') = 'array' then jsonb_array_length(v_field->'schedules') else 0 end,
    'pdfs', case when jsonb_typeof(v_field->'pdfs') = 'array' then jsonb_array_length(v_field->'pdfs') else 0 end
  );

  v_invoice_counts := jsonb_build_object(
    'jobs', case when jsonb_typeof(v_invoice->'jobs') = 'array' then jsonb_array_length(v_invoice->'jobs') else 0 end,
    'corporations', case when jsonb_typeof(v_invoice->'corporations') = 'array' then jsonb_array_length(v_invoice->'corporations') else 0 end
  );

  -- Keep standard catalogs (d0-d16, sample antenna, sample eco); remove user items.
  select coalesce(jsonb_agg(item order by ord), '[]'::jsonb)
    into v_builtin_items
  from jsonb_array_elements(
    case when jsonb_typeof(v_invoice->'items') = 'array' then v_invoice->'items' else '[]'::jsonb end
  ) with ordinality as items(item, ord)
  where coalesce(item->>'id','') ~ '^d[0-9]+$'
     or coalesce(item->>'id','') ~ '^sample_(antenna|eco)_[0-9]+$';

  v_custom_items :=
    case when jsonb_typeof(v_invoice->'items') = 'array'
      then jsonb_array_length(v_invoice->'items') - jsonb_array_length(v_builtin_items)
      else 0
    end;

  -- Retain company/profile/tax/numbering and document-title settings.
  v_settings := case
    when jsonb_typeof(v_invoice->'settings') = 'object' then v_invoice->'settings'
    else jsonb_build_object(
      'tax', 10, 'company', '', 'companyAddress', '', 'companyPhone', '',
      'companyEmail', '', 'invoiceNumber', '',
      'estimateSubject', '工事のお見積り', 'invoiceSubject', '工事代'
    )
  end;

  update public.shared_documents
  set payload = jsonb_build_object(
        'projects', '[]'::jsonb,
        'visits', '[]'::jsonb,
        'dimensions', '[]'::jsonb,
        'schedules', '[]'::jsonb,
        'pdfs', '[]'::jsonb,
        '__restoreEpoch', v_epoch
      ),
      revision = revision + 1,
      updated_at = now(),
      updated_by = v_actor
  where document_key = 'field_data'
  returning revision into v_revision_field;

  update public.shared_documents
  set payload = jsonb_build_object(
        'items', v_builtin_items,
        'jobs', '[]'::jsonb,
        'corporations', '[]'::jsonb,
        'settings', v_settings,
        '__restoreEpoch', v_epoch
      ),
      revision = revision + 1,
      updated_at = now(),
      updated_by = v_actor
  where document_key = 'invoice_data'
  returning revision into v_revision_invoice;

  return jsonb_build_object(
    'reset_epoch', v_epoch,
    'field', v_field_counts,
    'invoice', v_invoice_counts || jsonb_build_object('custom_items', v_custom_items),
    'preserved_builtin_items', jsonb_array_length(v_builtin_items),
    'field_revision', v_revision_field,
    'invoice_revision', v_revision_invoice
  );
end;
$$;

revoke all on function public.admin_clear_registered_data() from public;
revoke all on function public.admin_clear_registered_data() from anon;
grant execute on function public.admin_clear_registered_data() to authenticated;
