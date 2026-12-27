"""Proof-only writer + generation regression, synthetic PG17/PostgREST.

The real v60 RPC bodies are extracted from versioned SQL at checkout. Only
the disposable harness installs narrowed privileges and a test CAS trigger.
"""
from concurrent.futures import ThreadPoolExecutor
import copy
import json
from pathlib import Path
import re
import subprocess
import time

import test_receipt as receipt

base = receipt.base
sql, call, jwt = base.sql, base.call, base.jwt
HERE = Path(__file__).resolve().parent
SOURCE = HERE.parents[1] / 'supabase' / 'sql' / 'batch_60_books_backup_compat.sql'
UPLOAD = '/rpc/miauboxd_books_backup_upload'
FETCH = '/rpc/miauboxd_books_backup_fetch'
G = 'miauboxd_private.miauyomi_work_generation_proof'
BOOKS = 'miauboxd_private.backup_books'
PARENT = 'public.miau_backups'
TARGET = 'mal:manga:42'
INCARNATION = '30000000-0000-4000-8000-000000000042'
RECREATED = '30000000-0000-4000-8000-000000000043'


def literal(value):
    return "'" + value.replace("'", "''") + "'"


def install_writer():
    source = SOURCE.read_text()
    def exact_function(name):
        starts = list(re.finditer(r'^create function ' + re.escape(name) + r'\(', source, re.M))
        assert len(starts) == 1, name
        start = starts[0].start()
        end = source.index('\n$$;', start) + len('\n$$;')
        return source[start:end]

    split = exact_function('miauboxd_private.split_backup_documents')
    guard = exact_function('miauboxd_private.guard_legacy_backup')
    upload = exact_function('public.miauboxd_books_backup_upload')
    # Narrowly adapt the real v60 invoker body to run with a dedicated
    # table-scoped role and fail closed if invoked outside its intended path.
    old = 'language plpgsql security invoker set search_path'
    assert upload.count(old) == 1
    upload = upload.replace(old, 'language plpgsql security definer set search_path')
    anchor = 'if owner_id is null or not coalesce(miauboxd_private.books_client(), false) then'
    assert upload.count(anchor) == 1
    upload = upload.replace(anchor, """if owner_id is null or not coalesce(miauboxd_private.books_client(), false)
      or miau_oauth_private.app_allowed('miauboxd') is not true
      or current_setting('request.path', true) is distinct from '/rpc/miauboxd_books_backup_upload'
      or current_setting('request.method', true) is distinct from 'POST' then""")
    sql('begin;\n' + split + '\n' + guard + '\n' + upload + """
      revoke all on function miauboxd_private.split_backup_documents(jsonb) from public, anon, authenticated, service_role;
      grant execute on function miauboxd_private.split_backup_documents(jsonb) to miauboxd_books_writer_proof;
      revoke all on function miauboxd_private.guard_legacy_backup() from public, anon, authenticated, service_role;
      create trigger generation_test_no_inline_books before insert or update of payload on public.miau_backups
        for each row execute function miauboxd_private.guard_legacy_backup();
      grant usage,create on schema public to miauboxd_books_writer_proof;
      alter function public.miauboxd_books_backup_upload(jsonb,bigint) owner to miauboxd_books_writer_proof;
      revoke create on schema public from miauboxd_books_writer_proof;
      revoke all on function public.miauboxd_books_backup_upload(jsonb,bigint) from public, anon, service_role;
      grant execute on function public.miauboxd_books_backup_upload(jsonb,bigint) to authenticated;
      commit;
    """)


def verify():
    yomi, boxd, other = jwt(1, 1, 1), jwt(1, 2, 2), jwt(2, 1, 4)
    other_boxd = jwt(2, 2, 6)
    until = time.monotonic() + 35
    while True:
        try:
            initial = call('POST', receipt.MATCH, yomi, receipt.LOOKUP)
            if initial[0] != 503:
                break
        except (OSError, base.http.client.HTTPException):
            pass
        assert time.monotonic() < until, 'PostgREST fixture unavailable'
        time.sleep(0.5)
    base.denied(initial)
    for route in (receipt.MATCH_CONSENT, base.CONSENT):
        assert call('POST', route, boxd, {'p_enabled': True}) == (200, True)
        assert call('POST', route, other_boxd, {'p_enabled': True}) == (200, True)

    owner = base.owner(1)
    where = ' where user_id=' + literal(owner) + ' and record_id=' + literal(TARGET)
    def generation():
        return int(sql('select generation from ' + G + where))
    def fetch():
        code, rows = call('POST', FETCH, boxd, {}, books_client=True)
        assert code == 200 and len(rows) == 1, (code, rows)
        return rows[0]['revision'], rows[0]['payload']
    def upload(payload, expected):
        code, rows = call('POST', UPLOAD, boxd,
                          {'snapshot': payload, 'expected_revision': expected},
                          books_client=True)
        assert code == 200 and len(rows) == 1, (code, rows)
        return rows[0]['revision']
    def issue(work):
        receipt.reset_quota()
        code, rows = call('POST', receipt.MATCH, yomi,
                          dict(receipt.LOOKUP, p_work_key=work))
        assert code == 200 and len(rows) == 1, (code, rows)
        token = rows[0]['selection_receipt']
        assert len(token) == 64
        return token
    def reject(token, work):
        receipt.rejected(receipt.confirm(yomi, token, work))
    def confirm(token, work):
        code, link = receipt.confirm(yomi, token, work)
        assert code == 200 and isinstance(link,str), (code, link)
        return link
    def unaltered_chapters():
        return sql('select row_to_json(r) from miauboxd_private.miauyomi_chapter_reads r order by link_id')

    def target(payload):
        return next(x for x in payload['library']['entries'] if x['id'] == TARGET)

    rev, legacy = fetch()
    assert rev == 1
    assert 'incarnation_id' not in target(legacy)
    legacy_work = '1' * 64
    legacy_token = issue(legacy_work)
    receipt.rejected(receipt.confirm(yomi, legacy_token, legacy_work),
                     'Monitor edition generation unproven')
    original = copy.deepcopy(legacy)
    target(original)['incarnation_id'] = INCARNATION
    rev = upload(original, rev)
    assert fetch() == (rev, original)
    receipt.rejected(receipt.confirm(yomi, legacy_token, legacy_work),
                     'Monitor edition generation unproven')
    original_generation = generation()
    other_before = sql('select entries::text from ' + BOOKS + ' where user_id=' + literal(base.owner(2)))

    # Actual v60 upload: nonidentity progress and a different work's metadata
    # must not invalidate target generation or rewrite manual data.
    work = 'a' * 64
    token = issue(work)
    progress = copy.deepcopy(original)
    for entry in progress['library']['entries']:
        if entry['id'] == TARGET:
            entry['progress'] = 18
            entry['history'].append(2)
        elif entry['id'] == 'own-other':
            entry['bookAuthor'] = 'Different work changed'
    next_rev = upload(progress, rev)
    assert next_rev == rev + 1
    assert fetch() == (next_rev, progress)
    assert generation() == original_generation
    link = confirm(token, work)
    chapter = {'p_link_id': link, 'p_chapter_key': 'b' * 64, 'p_chapter_label': 'Capítulo 1'}
    assert call('POST', base.CHAPTER, yomi, chapter) == (200, True)
    assert call('POST', base.CHAPTER, yomi, chapter) == (200, True)
    first_read = unaltered_chapters()
    assert json.loads(first_read)['chapter_label'] == 'Capítulo 1'

    # An unauthorized app cannot call the writer; an unrelated owner cannot
    # use the receipt, and stale backup CAS does not mutate the ledger.
    base.denied(call('POST', UPLOAD, yomi, {'snapshot': original, 'expected_revision': next_rev}, books_client=True))
    receipt.rejected(receipt.confirm(other, token, work))
    assert call('POST', UPLOAD, boxd, {'snapshot': original, 'expected_revision': rev}, books_client=True) == (200, [])
    assert generation() == original_generation and fetch() == (next_rev, progress)
    assert sql("""select has_table_privilege('authenticated','miauboxd_private.backup_books','UPDATE')
      or has_table_privilege('authenticated','miauboxd_private.backup_books','INSERT')
      or has_table_privilege('authenticated','miauboxd_private.backup_books','DELETE')
      or has_table_privilege('authenticated','miauboxd_private.miauyomi_work_generation_proof','SELECT')
      or pg_has_role('authenticated','miauboxd_books_writer_proof','MEMBER')
      or has_schema_privilege('miauboxd_books_writer_proof','public','CREATE')""") == 'f'

    # An exact delete/recreate across real writer commits: content is identical
    # but the old generation/token/link cannot become current again.
    queued_work = 'c' * 64
    stale = issue(queued_work)
    removed = copy.deepcopy(progress)
    removed['library']['entries'] = [x for x in removed['library']['entries'] if x['id'] != TARGET]
    rev_removed = upload(removed, next_rev)
    assert generation() == original_generation + 1
    assert sql('select edition_signature is null from ' + G + where) == 't'
    rev_recreated = upload(progress, rev_removed)
    assert fetch() == (rev_recreated, progress)
    assert generation() == original_generation + 2
    reject(stale, queued_work)
    assert call('POST', base.CHAPTER, yomi, chapter)[0] == 409
    assert unaltered_chapters() == first_read
    fresh = issue(queued_work)
    assert confirm(fresh, queued_work) != link

    # A direct SQL client role cannot mutate the sidecar any more. This tests
    # effective privileges, not a missing PostgREST route.
    claims = json.dumps({'sub': owner,'role':'authenticated','client_id':base.client(2),'session_id':base.session(2)})
    prefix = 'begin; set local role authenticated; select set_config(\'request.jwt.claims\',' + literal(claims) + ',true); '
    denied_update = subprocess.run(['psql','-X','-qAt','-v','ON_ERROR_STOP=1','-c',
        prefix + 'update ' + BOOKS + " set entries='[]' where user_id=" + literal(owner) + '; rollback;'],
        capture_output=True,text=True,timeout=10)
    assert denied_update.returncode != 0 and 'permission denied' in denied_update.stderr
    assert fetch() == (rev_recreated, progress)

    # Hold a true writer transaction after its generation changed. Wait until
    # the account's advisory lock is granted; confirmation must wait behind
    # it and see the changed edition, rather than validating stale metadata.
    concurrent_work = 'd' * 64
    concurrent_receipt = issue(concurrent_work)
    changed = copy.deepcopy(progress)
    next(x for x in changed['library']['entries'] if x['id'] == TARGET)['bookIsbn'] = '9780000000002'
    command = (prefix
       + "select set_config('request.path','/rpc/miauboxd_books_backup_upload',true); "
       + "select set_config('request.method','POST',true); "
       + "select set_config('request.headers','{\"x-client-info\":\"miauboxd-books-v1\"}',true); "
       + 'select * from public.miauboxd_books_backup_upload(' + literal(json.dumps(changed)) + '::jsonb,' + str(rev_recreated) + '); '
       + 'select pg_sleep(2); commit;')
    with ThreadPoolExecutor(max_workers=2) as pool:
        writer = pool.submit(sql, command)
        deadline = time.monotonic() + 6
        while sql("select count(*) from pg_locks where locktype='advisory' and granted") == '0':
            assert not writer.done() and time.monotonic() < deadline
            time.sleep(.05)
        # Real receiver request starts after the lock and before the write
        # commits. If it returns prematurely, its 200 is a regression.
        reject(concurrent_receipt, concurrent_work)
        writer.result(timeout=10)
    assert generation() == original_generation + 3
    assert fetch()[1] == changed
    assert unaltered_chapters() == first_read

    # Duplicate IDs are an ambiguous state, not two copies of the same
    # authority. Resuming a unique row after ambiguity creates a generation.
    duplicate_work = 'f' * 64
    duplicate_receipt = issue(duplicate_work)
    duplicate = copy.deepcopy(changed)
    duplicate['library']['entries'].append(copy.deepcopy(
        next(x for x in duplicate['library']['entries'] if x['id'] == TARGET)))
    before_dup = generation()
    dup_revision = upload(duplicate, fetch()[0])
    assert generation() == before_dup + 1
    assert sql('select edition_signature is null from ' + G + where) == 't'
    reject(duplicate_receipt, duplicate_work)
    upload(changed, dup_revision)
    assert generation() == before_dup + 2
    reject(duplicate_receipt, duplicate_work)

    # Legacy parent delete cascades through sidecar, tombstones every old
    # generation, followed by v60 initial upload recreating the same payload.
    pre_cascade = generation()
    cascade_work = 'e' * 64
    cascade_receipt = issue(cascade_work)
    status, _ = call('DELETE', '/miau_backups?user_id=eq.' + owner + '&app_id=eq.miauboxd', boxd)
    assert status in (200, 204), status
    assert generation() == pre_cascade + 1
    assert sql('select edition_signature is null from ' + G + where) == 't'
    upload(changed, None)
    assert fetch()[1] == changed
    assert generation() == pre_cascade + 2
    reject(cascade_receipt, cascade_work)
    assert call('POST', base.CHAPTER, yomi, chapter)[0] == 409
    assert unaltered_chapters() == first_read
    assert sql('select entries::text from ' + BOOKS + ' where user_id=' + literal(base.owner(2))) == other_before

    # The deletion and creation happened on the device before a single sync.
    # The snapshot differs by one field even though the catalog ID, edition,
    # progress and history are byte-for-byte equivalent as JSON values.
    current_rev, current = fetch()
    live_work = '2' * 64
    live_token = issue(live_work)
    live_link = confirm(live_token, live_work)
    assert receipt.read_link(yomi, live_link)[0] == 200
    pending_work = '3' * 64
    pending_token = issue(pending_work)
    before = generation()
    replacement = copy.deepcopy(current)
    target(replacement)['incarnation_id'] = RECREATED
    consent = (
        sql('select row_to_json(c) from miauboxd_private.miauyomi_match_consent c order by user_id'),
        sql('select row_to_json(c) from miauboxd_private.miauyomi_progress_consent c order by user_id'),
    )
    assert call('POST', UPLOAD, boxd, {
        'snapshot': replacement, 'expected_revision': current_rev - 1,
    }, books_client=True) == (200, [])
    assert generation() == before and fetch() == (current_rev, current)
    assert receipt.read_link(yomi, live_link)[0] == 200

    replacement_rev = upload(replacement, current_rev)
    assert replacement_rev == current_rev + 1
    assert fetch() == (replacement_rev, replacement) and generation() == before + 1
    reject(pending_token, pending_work)
    receipt.rejected(receipt.read_link(yomi, live_link), 'Monitor link unavailable')
    assert call('POST', base.CHAPTER, yomi, dict(chapter, p_link_id=live_link))[0] == 409

    # Restore the same record without its ID. The writer must preserve the
    # restored payload while refusing both old and newly issued receipts.
    restore_work = '4' * 64
    restore_token = issue(restore_work)
    restore_link = confirm(restore_token, restore_work)
    legacy_restore = copy.deepcopy(replacement)
    del target(legacy_restore)['incarnation_id']
    restored_rev = upload(legacy_restore, replacement_rev)
    assert fetch() == (restored_rev, legacy_restore) and generation() == before + 2
    receipt.rejected(receipt.confirm(yomi, restore_token, restore_work),
                     'Monitor edition generation unproven')
    receipt.rejected(receipt.read_link(yomi, restore_link), 'Monitor link unavailable')
    unproven_work = '5' * 64
    unproven_token = issue(unproven_work)
    receipt.rejected(receipt.confirm(yomi, unproven_token, unproven_work),
                     'Monitor edition generation unproven')
    # Restoring a newer copy with the same ID still cannot resurrect links.
    final_rev = upload(replacement, restored_rev)
    assert fetch() == (final_rev, replacement) and generation() == before + 3
    reject(restore_token, restore_work)
    receipt.rejected(receipt.read_link(yomi, restore_link), 'Monitor link unavailable')
    assert unaltered_chapters() == first_read
    assert consent == (
        sql('select row_to_json(c) from miauboxd_private.miauyomi_match_consent c order by user_id'),
        sql('select row_to_json(c) from miauboxd_private.miauyomi_progress_consent c order by user_id'),
    )

    truncate = subprocess.run(['psql','-X','-qAt','-v','ON_ERROR_STOP=1','-c',
        'truncate ' + BOOKS], capture_output=True,text=True,timeout=10)
    assert truncate.returncode != 0 and 'truncate forbidden' in truncate.stderr
    print('writer generation proof: real v60 body, preserved data, tombstones and stale rejection ok')


if __name__ == '__main__':
    install_writer()
    base.verify = verify
    base.main()
