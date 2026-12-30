# Logical chapters v2 (candidate, read-only)

Deploy only after disposable PG17/PostgREST proof and explicit hosted approval.
Apply after native_add_public_metadata_initial_status_candidate.sql; no changes
to v1, raw chapter catalog rows, receipt records, diary, link identity, storage
or feature gates. Existing clients keep v1 exactly as before.

POST /rest/v1/rpc/miauboxd_miauyomi_chapters_v2 is owner/session/app-bound
using the existing projection reader, work identity and owner lock. It accepts
the v1 p_record_id, p_incarnation_id, p_identity, p_expected_revision,
p_offset and p_limit (1..100) plus p_expected_progress_digest (64 lowercase
hex). The first page may omit expected revision/digest; subsequent pages
must include both values returned. The continuation digest binds every emitted row field in source order and all
selected raw event payload fields (including originating link, label, number
and actual timestamp), revision, identity and activity. Changes to link
activity, catalog revision or read projection result in HTTP 409; reload first page. Other scopes, anon,
and service token calls are denied. Both APIs use the same gate/RLS policy.

Each v2 row retains the existing representative raw chapter_key (never a new
storage identifier) plus group_key (64 hex, scoped to the selected link),
grouping ('number'|'raw') and variant_count. Use group_key only for display/
page keys; preserve raw chapter_key for existing attachment actions.
Logical total/read/unread use grouped rows; raw_variant_count preserves the
raw diagnostic count. A group is read if ANY of its raw variants was read.
Only a typed, finite canonical number from the same selected link/catalog/
edition is sufficient for grouping; fractions remain exact, unknown numbers,
explicit volume/part/extra/special ambiguity markers (Pt.2, not PT-BR), and unnumbered entries
stay distinct. No label-derived number. This is deliberately conservative:
a source that omits edition/part evidence cannot be inferred correctly;
do not claim automatic cross-edition equivalence.

The representative is first in existing source catalog order. Read source is
event if any actual raw event exists, else imported if any member was
imported, else unread. Dates are only actual recorded events, never invented.
The group timestamp is the latest member event timestamp; the global latest
label, maximum read number and extra_read_count retain v1 historical-event
semantics. Existing raw historical events outside the selected catalog remain
separate; no synthesized catalog total or inferred missing chapters when
there is only event history. A retired link can retain historical display
under existing owner-only v1 semantics; old active paging digest is invalid.

Fixture: 91 source rows (chapters 1..51 plus variants 1..40); 85 raw read,
45 logical read, 51 logical total, max 45, 6 unread. Also test mixed read
fractions, explicit volumes/extras, unknown numbers, raw v1 compatibility,
pagination/revision/digest (including real intervening record_chapter), owner/scope denial, retirement, and unchanged
history. Existing UI client must implement v2 parser/restart, with controlled
v1 fallback only if endpoint missing, not to conceal revocation or conflict.
Do not show grouped counts on a client still using v1; no runtime proof from
static SQL alone.

Deployment preflight: compare exact prior pre_request definition MD5
ef9b50c830e1df12b195fc781ff6530b, unique route anchor, exact replacement
2848ee8d12e95b6db6ce565e7a826c26. Validate v2 owner/ACL/RLS, existing gate and
v1 route unchanged, no personal rows. Rollback only if needed: remove v2
read-only function and restore exact guard under CAS; raw data untouched.

Existing native-created work poster/status: no automatic backfill without
proven creation provenance and unchanged user choice. For a future explicit
per-work repair, use the current verified public ID, owner/session and exact
entry revision/identity; require current cover empty or explicit replacement,
preserve manual title/cover/status, and write only approved fields in the
current CAS writer. No private source image URLs, no bulk repair. Existing
local unsynced user edits are handled by existing conflict/CAS instead of
automatic overwrite; this migration does not prove all app-level reconciliation
scenarios and must not be described as such.
