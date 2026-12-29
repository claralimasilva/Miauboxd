-- Read-only. All rows must match BEFORE any proposed migration.
-- Function-body digests are from the authorized catalog inventory.
select n.nspname as schema_name, p.proname as function_name,
 encode(sha256(convert_to(p.prosrc,'UTF8')),'hex') = e.expected_sha as matches
from (values
 ('miau_oauth_private','app_allowed','add29b3dc00c2053a28fe7ae8a9f245fbdd5e34cf4ded4cd7d02bedfe485ea33'),
 ('miau_oauth_private','pre_request','ebfc461b5335c723044fe071e40465afce092c10f51d17c2798f22765c5e7aa5'),
 ('miauboxd_private','guard_legacy_backup','2af1bf96a038ad35775d5b137156fd1173b6262b88fa824f53c3ee86da3aa024'),
 ('miauboxd_private','split_backup_documents','910ca145615ddd2858c271594598b493e5ed26b34adbd88db1471b819f7af0f4'),
 ('public','miau_backup_revision','51f29fc66acc946d265f6d78fd65f7063154ebeaed65f979fccbce1566664c79'),
 ('public','miauboxd_books_backup_upload','de87e730e532b4b12f9503b7053682e74161a064498cf42acce03ce009e4c2d5')
) e(schema_name,function_name,expected_sha)
left join pg_namespace n on n.nspname=e.schema_name
left join pg_proc p on p.pronamespace=n.oid and p.proname=e.function_name
order by e.schema_name,e.function_name;
