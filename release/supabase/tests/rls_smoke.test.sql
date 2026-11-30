-- pgTAP smoke tests for kouji-kantan-release
begin;
select plan(10);
select ok((select relrowsecurity from pg_class where oid='public.team_members'::regclass), 'team_members has RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.shared_documents'::regclass), 'shared_documents has RLS enabled');
select ok(not has_table_privilege('anon','public.team_members','select'), 'anon cannot read team_members');
select ok(not has_table_privilege('anon','public.shared_documents','select'), 'anon cannot read shared_documents');
select ok(has_table_privilege('authenticated','public.shared_documents','select'), 'authenticated can read shared documents subject to RLS');
select ok(not has_table_privilege('authenticated','public.shared_documents','update'), 'clients cannot directly update shared documents');
select ok((select prosecdef from pg_proc where oid='public.save_shared_document(text,jsonb,bigint)'::regprocedure), 'save RPC is SECURITY DEFINER');
select is((select count(*)::integer from public.shared_documents), 2, 'exactly two empty seed documents exist');
select is((select jsonb_array_length(payload->'projects') from public.shared_documents where document_key='field_data'), 0, 'field data starts with zero projects');
select is((select jsonb_array_length(payload->'jobs') from public.shared_documents where document_key='invoice_data'), 0, 'invoice data starts with zero jobs');
select * from finish();
rollback;
