"""Hosted-shaped writer candidate regression, synthetic PG17/PostgREST.

The real v60 RPC bodies are extracted from versioned SQL at checkout. Only
the disposable harness reconstructs the observed pre-migration revision trigger.
"""
from concurrent.futures import ThreadPoolExecutor
import copy
import hashlib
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
G = 'miauboxd_private.miauyomi_work_generation'
BOOKS = 'miauboxd_private.backup_books'
PARENT = 'public.miau_backups'
TARGET = 'mal:manga:42'
INCARNATION = '30000000-0000-4000-8000-000000000042'
RECREATED = '30000000-0000-4000-8000-000000000043'


def literal(value):
    return "'" + value.replace("'", "''") + "'"


def install_writer(history_candidate='hosted_history_candidate.sql'):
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
    # Reconstruct the observed hosted pre-migration schema only in this
    # fixture. The candidate itself preserves the genuine revision trigger.
    sql('begin;\nset local role fixture_host_postgres;\n' + split + '\n' + guard + '\n' + upload + """
      grant execute on function miauboxd_private.split_backup_documents(jsonb) to authenticated;
      alter table public.miau_backups add column updated_at timestamptz not null default now();
      create function public.miau_backup_revision()
      returns trigger language plpgsql set search_path = '' as $function$ begin
       if tg_op = 'INSERT' then new.revision := 1; else new.revision := old.revision + 1; end if;
       new.updated_at := now(); return new;
      end; $function$;
      create trigger miau_backup_revision before insert or update on public.miau_backups
        for each row execute function public.miau_backup_revision();
      create trigger miauboxd_legacy_backup_no_inline_books before insert or update of payload on public.miau_backups
        for each row execute function miauboxd_private.guard_legacy_backup();
      grant delete on public.miau_backups to authenticated;
      create policy legacy_delete on public.miau_backups for delete to authenticated
        using (user_id = (select auth.uid()) and miau_oauth_private.app_allowed(app_id));
      grant execute on function public.miauboxd_books_backup_upload(jsonb,bigint) to authenticated;
      commit;
    """)
    # Exercise the actual proposed SQL, not another generation substitute.
    before = sql("select pg_get_functiondef('public.miau_backup_revision()'::regprocedure)")
    for candidate in ('hosted_writer_candidate.sql', history_candidate):
        subprocess.run(['psql','-X','-v','ON_ERROR_STOP=1',
            '-c','set role fixture_host_postgres','-f',str(HERE / candidate)],
            check=True, timeout=30)
    # The restricted roles cannot use the Auth schema directly or borrow
    # authenticated membership. Only the migration owner has the bridges.
    assert sql("""select count(*) from pg_roles r
      where r.rolname in ('miauboxd_match_reader','miauboxd_match_consent_writer',
        'miauboxd_miauyomi_progress_writer','miauboxd_miauyomi_consent_writer',
        'miauboxd_miauyomi_projection_reader','miauboxd_books_monitor_writer')
      and not r.rolsuper and not r.rolbypassrls and not r.rolcanlogin
      and not has_schema_privilege(r.oid,'auth','USAGE')
      and not pg_has_role(r.rolname,'authenticated','MEMBER')
      and has_function_privilege(r.oid,'miauboxd_private.monitor_uid()','EXECUTE')
      and has_function_privilege(r.oid,'miauboxd_private.monitor_jwt()','EXECUTE')""") == '6'
    assert sql("""select count(*) from pg_roles r
      where r.rolname in ('anon','authenticated','service_role')
      and (has_function_privilege(r.oid,'miauboxd_private.monitor_uid()','EXECUTE')
        or has_function_privilege(r.oid,'miauboxd_private.monitor_jwt()','EXECUTE'))""") == '0'
    assert sql("select pg_get_functiondef('public.miau_backup_revision()'::regprocedure)") == before
    assert sql("select enabled from miauboxd_private.miauyomi_generation_gate") == 'f'
    assert sql("""select has_table_privilege('authenticated','miauboxd_private.miauyomi_generation_gate','UPDATE')
      or has_table_privilege('service_role','miauboxd_private.miauyomi_generation_gate','UPDATE')""") == 'f'
    # Auth-less maintenance for a different app still works, and cannot
    # mutate the monitor ledger. This is not a production restore proof.
    before_ledger = sql("select count(*) from " + G)
    user = literal(base.owner(1))
    sql("insert into public.miau_backups(user_id,app_id,payload) values (" + user
        + ",'miau-unrelated','{}'::jsonb); update public.miau_backups set payload='{\"new\":true}'"
        + " where user_id=" + user + " and app_id='miau-unrelated'; "
        + "delete from public.miau_backups where user_id=" + user + " and app_id='miau-unrelated';")
    assert sql("select count(*) from " + G) == before_ledger
    assert sql("select count(*) from public.miau_backups where app_id='miau-unrelated'") == '0'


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
        status, body = receipt.confirm(yomi, token, work)
        assert status == 409 and body['message'] in (
            'Monitor selection unavailable', 'Monitor edition generation unproven',
        ), (status, body)
    def confirm(token, work):
        code, link = receipt.confirm(yomi, token, work)
        assert code == 200 and isinstance(link,str), (code, link)
        return link
    def unaltered_chapters():
        return sql('select row_to_json(r) from miauboxd_private.miauyomi_chapter_reads r order by link_id,chapter_key')

    def target(payload):
        return next(x for x in payload['library']['entries'] if x['id'] == TARGET)

    rev, legacy = fetch()
    assert rev == 1
    assert 'incarnation_id' not in target(legacy)
    consent_route = '/rpc/miauboxd_miauyomi_work_consent_v1'
    history_route = '/rpc/miauboxd_miauyomi_history_v1'
    diary_route = '/rpc/miauboxd_miauyomi_diary_v1'
    identity_fixture = ['local-comic', INCARNATION, 'book', 'Mangá "猫"', '', '', '', '', '', [], '', None, ['Mangá', 'HQ']]
    canonical = json.dumps(identity_fixture, ensure_ascii=False)
    compact = json.dumps(identity_fixture, ensure_ascii=False, separators=(',', ':'))
    digest = hashlib.sha256(canonical.encode()).hexdigest()
    assert sql("select encode(sha256(convert_to(" + literal(compact) + "::jsonb::text,'UTF8')),'hex')") == digest

    def history_payload(entry):
        keys = ('id', 'incarnation_id', 'kind', 'title', 'bookAuthor', 'source',
                'bookPublisher', 'bookLanguage', 'releaseYear', 'externalIds',
                'bookIsbn', 'bookFanfic', 'platforms')
        return {'p_record_id': entry['id'], 'p_incarnation_id': entry['incarnation_id'],
                'p_identity': [entry.get(key) for key in keys]}

    def monitor_raw(entry, enabled=None, account=boxd, expected=None):
        return call('POST', consent_route, account,
                    dict(history_payload(entry), p_enabled=enabled,
                         p_expected_revision=expected))

    def monitor(entry, enabled=None, account=boxd):
        # Existing test cases model a fresh explicit decision from the status
        # UI; stale-intent cases below send the captured old revision directly.
        expected = None
        if enabled is not None:
            status, observed = monitor_raw(entry, account=account)
            expected = observed['revision'] if status == 200 else '0' * 64
        code, payload = monitor_raw(entry, enabled, account, expected)
        if code == 200:
            assert set(payload) == {'state', 'revision'}
            assert len(payload['revision']) == 64
            return code, payload['state']
        return code, payload

    def expect_no_match(work):
        receipt.reset_quota()
        request = dict(receipt.LOOKUP, p_work_key=work)
        assert call('POST', receipt.MATCH, yomi, request) == (200, [])
        assert call('POST', '/rpc/miauboxd_miauyomi_match_v1', yomi,
                    {'p_ids': receipt.LOOKUP['p_ids']}) == (200, [])

    expect_no_match('1' * 64)
    original = copy.deepcopy(legacy)
    target(original)['incarnation_id'] = INCARNATION
    sibling = next(x for x in original['library']['entries'] if x['id'] == 'own-other')
    sibling['incarnation_id'] = '30000000-0000-4000-8000-000000000044'
    rev = upload(original, rev)
    assert fetch() == (rev, original)
    history_request = history_payload(target(original))
    assert call('POST', history_route, boxd, history_request)[0] == 409
    assert call('POST', diary_route, boxd, {})[0] == 409
    assert monitor(target(original), True)[0] == 409
    expect_no_match('2' * 64)
    # Only the disposable fixture can enable the deployment gate.
    sql('update miauboxd_private.miauyomi_generation_gate set enabled=true')
    assert monitor(target(original)) == (200, 'disabled')
    base.denied(monitor(target(original), True, yomi))
    assert monitor(target(original), True, other_boxd)[0] == 409
    wrong = copy.deepcopy(target(original))
    wrong['title'] = 'Different unsynchronized edition'
    assert monitor(wrong, True)[0] == 409
    expect_no_match('2' * 64)
    for route in (receipt.MATCH_CONSENT, base.CONSENT):
        assert call('POST', route, boxd, {'p_enabled': False}) == (200, False)
    assert monitor_raw(target(original), True)[0] == 409
    assert monitor(target(original), True) == (200, 'pending')
    assert monitor(target(original), True) == (200, 'pending')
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
    assert call('POST', base.CHAPTER, yomi, dict(chapter, p_chapter_number=12.5)) == (200, True)
    immutable = unaltered_chapters()
    assert json.loads(immutable)['chapter_number'] == 12.5
    assert call('POST', base.CHAPTER, yomi, dict(chapter, p_chapter_number=400,
                                                  p_chapter_label='Changed')) == (200, True)
    assert unaltered_chapters() == immutable
    for invalid in (-1, 'NaN', 'Infinity', '-Infinity'):
        assert call('POST', base.CHAPTER, yomi,
                    dict(chapter, p_chapter_key='e' * 64, p_chapter_number=invalid))[0] == 400
    assert call('POST', base.CHAPTER, yomi, dict(chapter, p_chapter_key='c' * 64,
                    p_chapter_label='Older chapter', p_chapter_number=7.25)) == (200, True)
    assert call('POST', base.CHAPTER, yomi, dict(chapter, p_chapter_key='d' * 64,
                    p_chapter_label='Capítulo 999')) == (200, True)
    first_read = unaltered_chapters()
    code, history = call('POST', history_route, boxd, history_request)
    assert code == 200 and history['link_id'] == link and not history['truncated']
    assert len(history['chapters']) == 3
    rows = {r['chapter_key']: r for r in history['chapters']}
    assert rows['b' * 64]['chapter_label'] == 'Capítulo 1'
    assert rows['b' * 64]['chapter_number'] == 12.5
    assert rows['c' * 64]['chapter_number'] == 7.25
    assert rows['d' * 64]['chapter_number'] is None
    assert history['progress'] == {'max_chapter_number': 12.5, 'latest_chapter_label': 'Capítulo 999'}
    code, projection = receipt.read_link(yomi, link)
    assert code == 200 and projection['max_chapter_number'] == 12.5
    assert projection['linked_chapter_reads'] == 3
    code, diary = call('POST', diary_route, boxd, {})
    assert code == 200 and diary['next_cursor'] is None and len(diary['chapters']) == 3
    row = next(r for r in diary['chapters'] if r['chapter_key'] == 'b' * 64)
    assert row['record_id'] == TARGET and row['incarnation_id'] == INCARNATION
    assert row['chapter_key'] == 'b' * 64 and row['chapter_label'] == 'Capítulo 1'
    assert row['chapter_number'] == 12.5
    assert set(row) == {'record_id','incarnation_id','edition_signature','link_id','chapter_key','chapter_label','chapter_number','recorded_at'}
    base.denied(call('POST', diary_route, yomi, {}))
    assert call('POST', diary_route, other_boxd, {})[1]['chapters'] == []
    base.denied(call('POST', history_route, yomi, history_request))
    assert call('POST', history_route, other_boxd, history_request)[0] in (403,409)
    wrong = copy.deepcopy(history_request)
    wrong['p_identity'][3] = 'Different unsynchronized edition'
    assert call('POST', history_route, boxd, wrong)[0] == 409


    # An unauthorized app cannot call the writer; an unrelated owner cannot
    # use the receipt, and stale backup CAS does not mutate the ledger.
    base.denied(call('POST', UPLOAD, yomi, {'snapshot': original, 'expected_revision': next_rev}, books_client=True))
    receipt.rejected(receipt.confirm(other, token, work))
    assert call('POST', UPLOAD, boxd, {'snapshot': original, 'expected_revision': rev}, books_client=True) == (200, [])
    assert generation() == original_generation and fetch() == (next_rev, progress)
    assert sql("""select has_table_privilege('authenticated','miauboxd_private.backup_books','UPDATE')
      or has_table_privilege('authenticated','miauboxd_private.backup_books','INSERT')
      or has_table_privilege('authenticated','miauboxd_private.backup_books','DELETE')
      or has_table_privilege('authenticated','miauboxd_private.miauyomi_work_generation','SELECT')
      or pg_has_role('authenticated','miauboxd_books_monitor_writer','MEMBER')
      or has_schema_privilege('miauboxd_books_monitor_writer','public','CREATE')""") == 'f'

    # Revocation retires just this grant, even with a request queued offline.
    sibling = next(x for x in progress['library']['entries'] if x['id'] == 'own-other')
    assert monitor(sibling, True) == (200, 'pending')
    sibling_key = '8' * 64
    receipt.reset_quota()
    status, rows = call('POST', receipt.MATCH, yomi, {
        'p_ids': ['kitsu:manga:42'], 'p_work_key': sibling_key,
    })
    assert status == 200 and [row['record_id'] for row in rows] == ['own-other']
    sibling_link = confirm(rows[0]['selection_receipt'], sibling_key)
    assert monitor(target(progress)) == (200, 'linked')
    pending_key = '6' * 64
    pending_token = issue(pending_key)
    _, before_revoke = monitor_raw(target(progress))
    assert before_revoke['state'] == 'linked'
    code, revoked = monitor_raw(target(progress), False, expected=before_revoke['revision'])
    assert code == 200 and revoked['state'] == 'disabled'
    assert revoked['revision'] != before_revoke['revision']
    assert monitor_raw(target(progress), True, expected=before_revoke['revision'])[0] == 409
    assert monitor_raw(target(progress)) == (200, revoked)
    assert monitor(target(progress), False) == (200, 'disabled')
    assert monitor(sibling) == (200, 'linked')
    assert receipt.read_link(yomi, sibling_link)[0] == 200
    expect_no_match('7' * 64)
    reject(pending_token, pending_key)
    assert call('POST', base.CHAPTER, yomi, chapter)[0] == 409
    assert receipt.read_link(yomi, link)[0] == 409
    assert call('POST', history_route, boxd, history_request) == (200, history)
    assert call('POST', diary_route, boxd, {})[1]['chapters'] == diary['chapters']
    assert fetch() == (next_rev, progress)
    assert unaltered_chapters() == first_read
    _, before_reconsent = monitor_raw(target(progress))
    assert before_reconsent['state'] == 'disabled'
    code, reconsented = monitor_raw(target(progress), True, expected=before_reconsent['revision'])
    assert code == 200 and reconsented['state'] == 'pending'
    assert reconsented['revision'] != before_reconsent['revision']
    assert monitor_raw(target(progress), False, expected=before_revoke['revision'])[0] == 409
    assert monitor_raw(target(progress), False, expected=before_reconsent['revision'])[0] == 409
    assert monitor_raw(target(progress)) == (200, reconsented)
    reject(pending_token, pending_key)
    assert call('POST', base.CHAPTER, yomi, chapter)[0] == 409
    renewed_link = confirm(issue(work), work)
    assert renewed_link != link
    assert monitor(target(progress)) == (200, 'linked')
    assert call('POST', history_route, boxd, history_request)[1]['chapters'] == history['chapters']
    # Account revocation also retires the grant. Re-enabling the account alone
    # cannot reactivate this work.
    _, before_account_revoke = monitor_raw(target(progress))
    assert call('POST', base.CONSENT, boxd, {'p_enabled': False}) == (200, False)
    assert call('POST', base.CONSENT, boxd, {'p_enabled': True}) == (200, True)
    assert monitor_raw(target(progress), True, expected=before_account_revoke['revision'])[0] == 409
    assert monitor(target(progress)) == (200, 'disabled')
    expect_no_match('7' * 64)
    assert call('POST', history_route, boxd, history_request)[1]['chapters'] == history['chapters']
    assert monitor(target(progress), True) == (200, 'pending')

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
    assert monitor(target(progress)) == (200, 'disabled')
    assert monitor(target(progress), True) == (200, 'pending')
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
    assert monitor(target(changed), True) == (200, 'pending')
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
    assert monitor(target(changed), True) == (200, 'pending')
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
    assert monitor(target(current), True) == (200, 'pending')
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
    assert monitor(target(replacement)) == (200, 'disabled')
    assert monitor(target(replacement), True) == (200, 'pending')
    restore_token = issue(restore_work)
    restore_link = confirm(restore_token, restore_work)
    legacy_restore = copy.deepcopy(replacement)
    del target(legacy_restore)['incarnation_id']
    restored_rev = upload(legacy_restore, replacement_rev)
    assert fetch() == (restored_rev, legacy_restore) and generation() == before + 2
    receipt.rejected(receipt.confirm(yomi, restore_token, restore_work),
                     'Monitor edition generation unproven')
    receipt.rejected(receipt.read_link(yomi, restore_link), 'Monitor link unavailable')
    expect_no_match('5' * 64)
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

    # Existing retired receipts must not revive on the replacement.
    assert call('POST', diary_route, boxd, {})[1]['chapters'] == []
    assert call('POST', history_route, boxd, history_payload(target(replacement))) == (200, None)
    # Exercise paging in the disposable DB only with a new confirmed link.
    assert monitor(target(replacement), True) == (200, 'pending')
    paging_work = '6' * 64
    paging_link = confirm(issue(paging_work), paging_work)
    sql("insert into miauboxd_private.miauyomi_chapter_reads "
        "(user_id,link_id,chapter_key,chapter_label,recorded_at) select "
        + literal(owner) + "," + literal(paging_link) +
        ",lpad(to_hex(i),64,'0'),'Capítulo '||i,clock_timestamp()-interval '1 hour'+i*interval '1 second' "
        "from generate_series(1,51) i")
    # A second same-edition grant is permitted; a duplicate chapter must
    # project only once, even if the new writer statement was queued before
    # the first page. The delayed fixture uses the real default under the
    # same owner advisory lock, leaving the 51st old receipt visible.
    assert monitor(target(replacement), False) == (200, 'disabled')
    assert monitor(target(replacement), True) == (200, 'pending')
    duplicate_link = confirm(issue('7' * 64), '7' * 64)
    assert duplicate_link != paging_link
    assert sql("select column_default from information_schema.columns "
               "where table_schema='miauboxd_private' and "
               "table_name='miauyomi_chapter_reads' and column_name='recorded_at'") == 'clock_timestamp()'
    delayed = (
        "/* miauyomi_diary_delayed_page */ with delayed as materialized "
        "(select pg_sleep(4)), owner_lock as materialized "
        "(select pg_advisory_xact_lock(hashtextextended(" + literal(owner) +
        "::text,2587396104)) from delayed) "
        "insert into miauboxd_private.miauyomi_chapter_reads "
        "(user_id,link_id,chapter_key,chapter_label) select "
        + literal(owner) + "," + literal(duplicate_link) +
        ",lpad(to_hex(1),64,'0'),'Capítulo 1 repetido' from owner_lock "
        "returning recorded_at"
    )
    with ThreadPoolExecutor(max_workers=1) as pool:
        queued = pool.submit(sql, delayed)
        deadline = time.monotonic() + 6
        while sql("select count(*) from pg_stat_activity where pid<>pg_backend_pid() "
                  "and query like '%miauyomi_diary_delayed_page%' and wait_event='PgSleep'") == '0':
            assert not queued.done() and time.monotonic() < deadline
            time.sleep(.05)
        code, page1 = call('POST', diary_route, boxd, {})
        assert code == 200 and len(page1['chapters']) == 50 and page1['next_cursor']
        assert not queued.done(), 'Fixture insert did not overlap snapshot'
        inserted_at = queued.result(timeout=10)
    assert sql("select " + literal(inserted_at) + "::timestamptz>"
               + literal(page1['as_of']) + "::timestamptz") == 't'
    # A newly accepted receipt after as_of must not enter the next page.
    assert call('POST', base.CHAPTER, yomi, dict(chapter, p_link_id=duplicate_link))[0] == 200
    code, page2 = call('POST', diary_route, boxd, {'p_cursor':page1['next_cursor']})
    assert code == 200 and len(page2['chapters']) == 1 and page2['next_cursor'] is None
    assert len({r['chapter_key'] for r in page1['chapters'] + page2['chapters']}) == 51
    assert page2['chapters'][0]['chapter_label'] == 'Capítulo 1'
    assert call('POST', diary_route, boxd, {'p_cursor':{'invalid':True}})[0] == 400

    # The highest confirmed chapter can fall outside the 100 displayed rows.
    sql("insert into miauboxd_private.miauyomi_chapter_reads "
        "(user_id,link_id,chapter_key,chapter_label,chapter_number,recorded_at) select "
        + literal(owner) + "," + literal(duplicate_link) +
        ",lpad(to_hex(i),64,'0'),'Receipt '||i,"
        "case when i=1001 then 250.5 else null end,"
        "clock_timestamp()-case when i=1001 then interval '2 days' else interval '0' end "
        "from generate_series(1001,1101) i")
    code, history = call('POST', history_route, boxd, history_payload(target(replacement)))
    assert code == 200 and history['truncated'] and len(history['chapters']) == 100
    assert history['progress']['max_chapter_number'] == 250.5
    assert all(r['chapter_number'] is None for r in history['chapters'])

    truncate = subprocess.run(['psql','-X','-qAt','-v','ON_ERROR_STOP=1','-c',
        'truncate ' + BOOKS], capture_output=True,text=True,timeout=10)
    assert truncate.returncode != 0 and 'truncate forbidden' in truncate.stderr
    # Pilot is layered over already valid links, so denials cannot be
    # explained by missing identity, edition, or consent.
    sibling = next(e for e in replacement['library']['entries'] if e['id'] == 'own-other')
    assert monitor(sibling, True) == (200, 'pending')
    receipt.reset_quota()
    sibling_key = '8' * 64
    code, rows = call('POST', receipt.MATCH, yomi, {
        'p_work_key': sibling_key, 'p_ids': ['kitsu:manga:42'],
    })
    assert code == 200 and [row['record_id'] for row in rows] == ['own-other']
    sibling_token = rows[0]['selection_receipt']
    pilot_sibling_link = confirm(sibling_token, sibling_key)
    assert call('POST', base.CHAPTER, yomi, dict(chapter, p_link_id=pilot_sibling_link)) == (200, True)
    assert receipt.read_link(yomi, pilot_sibling_link)[0] == 200

    code, rows = call('POST', FETCH, other_boxd, {}, books_client=True)
    assert code == 200 and len(rows) == 1
    other_payload = rows[0]['payload']
    other_entry = next(e for e in other_payload['library']['entries'] if e['id'] == 'other-owner')
    other_entry['incarnation_id'] = '30000000-0000-4000-8000-000000000099'
    code, rows = call('POST', UPLOAD, other_boxd, {
        'snapshot': other_payload, 'expected_revision': rows[0]['revision'],
    }, books_client=True)
    assert code == 200 and len(rows) == 1
    other_revision = rows[0]['revision']
    assert monitor(other_entry, True, other_boxd) == (200, 'pending')
    receipt.reset_quota()
    other_key = '9' * 64
    code, rows = call('POST', receipt.MATCH, other, dict(receipt.LOOKUP, p_work_key=other_key))
    assert code == 200 and [row['record_id'] for row in rows] == ['other-owner']
    other_token = rows[0]['selection_receipt']
    code, other_link = receipt.confirm(other, other_token, other_key)
    assert code == 200 and receipt.read_link(other, other_link)[0] == 200
    assert call('POST', base.CHAPTER, other, dict(chapter, p_link_id=other_link)) == (200, True)

    gate = 'miauboxd_private.miauyomi_generation_gate'
    own_before = fetch()
    unrelated_before = sql("select payload::text from " + PARENT + " where app_id='miau-treino'")
    sql('update ' + gate + ' set enabled=false')
    subprocess.run(['psql','-X','-v','ON_ERROR_STOP=1',
        '-c','set role fixture_host_postgres','-f',str(HERE / 'hosted_pilot_candidate.sql')],
        check=True, timeout=30)
    assert sql('select not enabled and pilot_owner is null and pilot_record_id is null from ' + gate) == 't'
    assert sql("""select count(*) from pg_roles where rolname in ('anon','authenticated','service_role')
      and has_table_privilege(oid,'miauboxd_private.miauyomi_generation_gate','SELECT,UPDATE')""") == '0'
    bad_enable = subprocess.run(['psql','-X','-qAt','-v','ON_ERROR_STOP=1','-c',
        'update ' + gate + ' set enabled=true'], capture_output=True,text=True,timeout=10)
    assert bad_enable.returncode != 0 and 'monitor_pilot_required_when_enabled' in bad_enable.stderr
    assert receipt.read_link(yomi, duplicate_link)[0] == 409
    assert call('POST', diary_route, boxd, {})[0] == 409
    assert monitor(target(replacement), True)[0] == 409

    # Only the disposable administrator configures this synthetic scope.
    lock = "select pg_advisory_xact_lock(hashtextextended(" + literal(owner) + "::text,2587396104)); "
    enable_pilot = ('begin; ' + lock + 'update ' + gate + ' set pilot_owner='
        + literal(owner) + ',pilot_record_id=' + literal(TARGET) + ',enabled=true; commit;')
    sql(enable_pilot)
    assert receipt.read_link(yomi, duplicate_link)[0] == 200
    assert monitor(target(replacement)) == (200, 'linked')
    assert call('POST', base.CHAPTER, yomi, dict(chapter, p_link_id=duplicate_link,
        p_chapter_key='f' * 64, p_chapter_number=251.5))[0] == 200
    code, scoped_history = call('POST', history_route, boxd, history_payload(target(replacement)))
    assert code == 200 and scoped_history['progress']['max_chapter_number'] == 251.5
    code, scoped_diary = call('POST', diary_route, boxd, {})
    assert code == 200 and scoped_diary['chapters']
    assert all(r['record_id'] == TARGET for r in scoped_diary['chapters'])

    for user, client, record, valid_link, token, work_key in (
        (yomi, boxd, sibling, pilot_sibling_link, sibling_token, sibling_key),
        (other, other_boxd, other_entry, other_link, other_token, other_key),
    ):
        assert receipt.read_link(user, valid_link)[0] == 409
        assert receipt.confirm(user, token, work_key)[0] == 409
        assert call('POST', base.CHAPTER, user, dict(chapter, p_link_id=valid_link,
            p_chapter_key='f' * 64))[0] == 409
        assert call('POST', history_route, client, history_payload(record))[0] == 409
        assert monitor(record, True, client)[0] == 409
        receipt.reset_quota()
        ids = ['kitsu:manga:42'] if record['id'] == 'own-other' else ['mal:manga:42']
        assert call('POST', receipt.MATCH, user, {'p_work_key': 'a' * 64, 'p_ids': ids}) == (200, [])
        assert call('POST', '/rpc/miauboxd_miauyomi_match_v1', user,
                    {'p_ids': ids}) == (200, [])
    assert call('POST', diary_route, other_boxd, {})[0] == 409
    assert fetch() == own_before
    assert call('POST', FETCH, other_boxd, {}, books_client=True) == (
        200, [{'revision': other_revision, 'payload': other_payload}])
    # Restrict the monitor, not this nonpilot's ordinary versioned writes.
    code, rows = call('POST', UPLOAD, other_boxd, {
        'snapshot': other_payload, 'expected_revision': other_revision,
    }, books_client=True)
    assert code == 200 and rows[0]['revision'] == other_revision + 1
    assert sql("select payload::text from " + PARENT + " where app_id='miau-treino'") == unrelated_before

    # Retire the one authorization and switch OFF under its owner lock;
    # preserve all receipts/history. Reopening scope alone cannot revive it.
    retained = sql('select count(*) from miauboxd_private.miauyomi_chapter_reads')
    sql('begin; ' + lock + 'update ' + gate
        + ' set enabled=false,pilot_owner=null,pilot_record_id=null; '
        + 'update miauboxd_private.miauyomi_work_consent set enabled=false,'
        + 'consent_revision=gen_random_uuid() where user_id=' + literal(owner)
        + ' and record_id=' + literal(TARGET) + '; commit;')
    assert receipt.read_link(yomi, duplicate_link)[0] == 409
    assert call('POST', diary_route, boxd, {})[0] == 409
    assert sql('select count(*) from miauboxd_private.miauyomi_chapter_reads') == retained
    sql(enable_pilot)
    assert monitor(target(replacement)) == (200, 'disabled')
    # --- Chapter catalog staging, retirement tombstone, and safe relink ---
    retire_route = '/rpc/miauboxd_miauyomi_retire_link_v1'
    cat_state_route = '/rpc/miauboxd_miauyomi_catalog_state_v1'
    cat_begin_route = '/rpc/miauboxd_miauyomi_catalog_begin_v1'
    cat_page_route = '/rpc/miauboxd_miauyomi_catalog_page_v1'
    cat_fin_route = '/rpc/miauboxd_miauyomi_catalog_finalize_v1'
    chapters_route = '/rpc/miauboxd_miauyomi_chapters_v1'

    def catalog_digest(items):
        lines = []
        for it in sorted(items, key=lambda x: x['position']):
            num = '' if it.get('chapter_number') is None else str(round(it['chapter_number'] * 1000))
            lbl_hash = hashlib.sha256(it['chapter_label'].encode('utf-8')).hexdigest()
            lines.append(f"{it['position']}|{it['chapter_key']}|{'1' if it['is_read'] else '0'}|{num}|{lbl_hash}")
        return hashlib.sha256('\n'.join(lines).encode('utf-8')).hexdigest()

    # Build a 105-chapter catalog (2 pages: 100 + 5) preserving original order.
    cat_items = [
        {
            'position': i,
            'chapter_key': f'{i + 1:064x}',
            'chapter_label': f'Capítulo {i + 1}',
            'chapter_number': float(i + 1) if i != 2 else 2.5,
            'is_read': i < 10,
        }
        for i in range(105)
    ]
    cat_items[5]['chapter_number'] = None  # optional chapter number
    cat_digest = catalog_digest(cat_items)
    batch1 = '40000000-0000-4000-8000-000000000001'

    # Pilot must still be ON for owner+TARGET while we exercise catalog and relink.
    sql(enable_pilot)
    # Re-enable consent for TARGET after the previous block's revocation.
    assert monitor(target(replacement), True) == (200, 'pending')
    cat_work = '7' * 64
    cat_link = confirm(issue(cat_work), cat_work)
    assert monitor(target(replacement)) == (200, 'linked')
    assert call('POST', cat_state_route, yomi, {'p_link_id': cat_link}) == (
        200, {'catalog_revision': 0, 'total_chapters': 0, 'manifest_digest': None})
    # Wrong app / wrong owner denied on catalog routes.
    base.denied(call('POST', cat_state_route, boxd, {'p_link_id': cat_link}))
    assert call('POST', cat_state_route, other, {'p_link_id': cat_link})[0] == 409
    base.denied(call('POST', chapters_route, yomi, history_payload(target(replacement))))

    # Begin staged catalog; reject mismatched CAS revision and bad page bounds.
    assert call('POST', cat_begin_route, yomi, {
        'p_link_id': cat_link, 'p_batch_id': batch1, 'p_expected_revision': 1,
        'p_total_chapters': 105, 'p_page_count': 2, 'p_manifest_digest': cat_digest,
    })[0] == 409
    assert call('POST', cat_begin_route, yomi, {
        'p_link_id': cat_link, 'p_batch_id': batch1, 'p_expected_revision': 0,
        'p_total_chapters': 105, 'p_page_count': 3, 'p_manifest_digest': cat_digest,
    })[0] == 400
    assert call('POST', cat_begin_route, yomi, {
        'p_link_id': cat_link, 'p_batch_id': batch1, 'p_expected_revision': 0,
        'p_total_chapters': 105, 'p_page_count': 2, 'p_manifest_digest': cat_digest,
    }) == (200, {'batch_id': batch1, 'current_revision': 0, 'finalized_revision': None})
    # Idempotent begin retry with same manifest; conflict with different manifest.
    assert call('POST', cat_begin_route, yomi, {
        'p_link_id': cat_link, 'p_batch_id': batch1, 'p_expected_revision': 0,
        'p_total_chapters': 105, 'p_page_count': 2, 'p_manifest_digest': cat_digest,
    }) == (200, {'batch_id': batch1, 'current_revision': 0, 'finalized_revision': None})
    assert call('POST', cat_begin_route, yomi, {
        'p_link_id': cat_link, 'p_batch_id': batch1, 'p_expected_revision': 0,
        'p_total_chapters': 105, 'p_page_count': 2, 'p_manifest_digest': '0' * 64,
    })[0] == 409

    # Upload only page 0 -> reject extra fields (url/pages/date), idempotent retry,
    # conflict on modified page, and ZERO exposure before finalize!
    bad_item = dict(cat_items[0], url='https://example.invalid/1')
    assert call('POST', cat_page_route, yomi, {
        'p_link_id': cat_link, 'p_batch_id': batch1, 'p_page_index': 0,
        'p_items': [bad_item] + cat_items[1:100],
    })[0] == 400
    assert call('POST', cat_page_route, yomi, {
        'p_link_id': cat_link, 'p_batch_id': batch1, 'p_page_index': 0,
        'p_items': cat_items[:100],
    }) == (200, True)
    # Repeated identical page is idempotent.
    assert call('POST', cat_page_route, yomi, {
        'p_link_id': cat_link, 'p_batch_id': batch1, 'p_page_index': 0,
        'p_items': cat_items[:100],
    }) == (200, True)
    # Different payload for the same page conflicts.
    mutated_p0 = copy.deepcopy(cat_items[:100])
    mutated_p0[0]['is_read'] = False
    assert call('POST', cat_page_route, yomi, {
        'p_link_id': cat_link, 'p_batch_id': batch1, 'p_page_index': 0,
        'p_items': mutated_p0,
    })[0] == 409
    # Missing page 1 -> finalize fails closed; reader sees revision 0 (no leak!).
    assert call('POST', cat_fin_route, yomi, {
        'p_link_id': cat_link, 'p_batch_id': batch1,
    })[0] == 409
    code, pre_final = call('POST', chapters_route, boxd, history_payload(target(replacement)))
    assert code == 200 and pre_final['catalog_revision'] == 0

    # Session change rejects staging page/finalize from unknown (403) and different valid session (409).
    yomi_other_session = jwt(1, 1, 99)
    base.denied(call('POST', cat_page_route, yomi_other_session, {
        'p_link_id': cat_link, 'p_batch_id': batch1, 'p_page_index': 1,
        'p_items': cat_items[100:],
    }))
    sql("insert into auth.sessions(id, user_id, oauth_client_id, not_after) values ("
        + literal(base.session(99)) + ", " + literal(owner) + ", " + literal(base.client(1))
        + ", now() + interval '1 hour')")
    assert call('POST', cat_page_route, yomi_other_session, {
        'p_link_id': cat_link, 'p_batch_id': batch1, 'p_page_index': 1,
        'p_items': cat_items[100:],
    })[0] == 409
    assert call('POST', cat_fin_route, yomi_other_session, {
        'p_link_id': cat_link, 'p_batch_id': batch1,
    })[0] == 409

    # Upload page 1 and finalize atomically.
    diary_before_import = call('POST', diary_route, boxd, {})[1]['chapters']
    assert call('POST', cat_page_route, yomi, {
        'p_link_id': cat_link, 'p_batch_id': batch1, 'p_page_index': 1,
        'p_items': cat_items[100:],
    }) == (200, True)
    assert call('POST', cat_fin_route, yomi, {
        'p_link_id': cat_link, 'p_batch_id': batch1,
    }) == (200, {'catalog_revision': 1, 'total_chapters': 105})
    # Idempotent finalize retry returns the same finalized revision.
    assert call('POST', cat_fin_route, yomi, {
        'p_link_id': cat_link, 'p_batch_id': batch1,
    }) == (200, {'catalog_revision': 1, 'total_chapters': 105})
    assert call('POST', cat_state_route, yomi, {'p_link_id': cat_link}) == (
        200, {'catalog_revision': 1, 'total_chapters': 105, 'manifest_digest': cat_digest})
    # Imported read chapters NEVER enter the Diary or invent dates!
    assert call('POST', diary_route, boxd, {})[1]['chapters'] == diary_before_import

    # Read paginated drawer from Miauboxd: original order, imported read with NULL date,
    # unread chapters, and accurate total progress.
    code, ch_p1 = call('POST', chapters_route, boxd, dict(
        history_payload(target(replacement)), p_offset=0, p_limit=100))
    assert code == 200 and ch_p1['catalog_revision'] == 1 and ch_p1['link_active'] is True
    assert ch_p1['has_more'] is True and ch_p1['next_offset'] == 100
    assert len(ch_p1['chapters']) == 100
    assert [c['position'] for c in ch_p1['chapters']] == list(range(100))
    # Position 0 was imported as read (and also had a legacy receipt key 000..001 from earlier?
    # Note: earlier generate_series(1,51) used lpad(to_hex(i),64,'0') which matches keys 1..51!
    # So position 55 (key 56) is unread, while positions 0..50 have real event receipts from earlier.)
    assert ch_p1['chapters'][55]['is_read'] is False
    assert ch_p1['chapters'][55]['read_source'] == 'unread'
    assert ch_p1['chapters'][55]['recorded_at'] is None
    code, ch_p2 = call('POST', chapters_route, boxd, dict(
        history_payload(target(replacement)), p_expected_revision=1, p_offset=100, p_limit=100))
    assert code == 200 and ch_p2['has_more'] is False and ch_p2['next_offset'] is None
    assert [c['position'] for c in ch_p2['chapters']] == [100, 101, 102, 103, 104]

    # Test pure imported read (key outside 1..51, e.g. position 100 marked imported_read=True)
    # and a new real completion event on position 101!
    cat_items_v2 = copy.deepcopy(cat_items)
    cat_items_v2[100]['is_read'] = True
    cat_digest_v2 = catalog_digest(cat_items_v2)
    batch2 = '40000000-0000-4000-8000-000000000002'
    # Wrong digest must fail at finalize without touching revision 1!
    bad_batch = '40000000-0000-4000-8000-000000000003'
    assert call('POST', cat_begin_route, yomi, {
        'p_link_id': cat_link, 'p_batch_id': bad_batch, 'p_expected_revision': 1,
        'p_total_chapters': 105, 'p_page_count': 2, 'p_manifest_digest': 'e' * 64,
    })[0] == 200
    assert call('POST', cat_page_route, yomi, {
        'p_link_id': cat_link, 'p_batch_id': bad_batch, 'p_page_index': 0, 'p_items': cat_items_v2[:100],
    }) == (200, True)
    assert call('POST', cat_page_route, yomi, {
        'p_link_id': cat_link, 'p_batch_id': bad_batch, 'p_page_index': 1, 'p_items': cat_items_v2[100:],
    }) == (200, True)
    assert call('POST', cat_fin_route, yomi, {'p_link_id': cat_link, 'p_batch_id': bad_batch})[0] == 409
    assert call('POST', cat_state_route, yomi, {'p_link_id': cat_link})[1]['catalog_revision'] == 1

    # Valid v2 catalog finalize bumps revision to 2; stale expected_revision=1 read returns 409.
    assert call('POST', cat_begin_route, yomi, {
        'p_link_id': cat_link, 'p_batch_id': batch2, 'p_expected_revision': 1,
        'p_total_chapters': 105, 'p_page_count': 2, 'p_manifest_digest': cat_digest_v2,
    })[0] == 200
    assert call('POST', cat_page_route, yomi, {
        'p_link_id': cat_link, 'p_batch_id': batch2, 'p_page_index': 0, 'p_items': cat_items_v2[:100],
    }) == (200, True)
    assert call('POST', cat_page_route, yomi, {
        'p_link_id': cat_link, 'p_batch_id': batch2, 'p_page_index': 1, 'p_items': cat_items_v2[100:],
    }) == (200, True)
    assert call('POST', cat_fin_route, yomi, {'p_link_id': cat_link, 'p_batch_id': batch2}) == (
        200, {'catalog_revision': 2, 'total_chapters': 105})
    # Stale pagination expected_revision=1 gets 409!
    assert call('POST', chapters_route, boxd, dict(
        history_payload(target(replacement)), p_expected_revision=1, p_offset=100, p_limit=100))[0] == 409
    # Record a real completion event on position 101 (key 102).
    assert call('POST', base.CHAPTER, yomi, {
        'p_link_id': cat_link, 'p_chapter_key': cat_items_v2[101]['chapter_key'],
        'p_chapter_label': 'Capítulo 102', 'p_chapter_number': 102,
    }) == (200, True)
    code, ch_v2_p2 = call('POST', chapters_route, boxd, dict(
        history_payload(target(replacement)), p_expected_revision=2, p_offset=100, p_limit=100))
    assert code == 200
    c100, c101, c102 = ch_v2_p2['chapters'][0], ch_v2_p2['chapters'][1], ch_v2_p2['chapters'][2]
    assert c100['is_read'] is True and c100['read_source'] == 'imported' and c100['recorded_at'] is None
    assert c101['is_read'] is True and c101['read_source'] == 'event' and c101['recorded_at'] is not None
    assert c102['is_read'] is False and c102['read_source'] == 'unread' and c102['recorded_at'] is None
    assert ch_v2_p2['progress']['total_chapters'] == 105
    assert ch_v2_p2['progress']['read_chapters'] + ch_v2_p2['progress']['unread_chapters'] == 105

    # Retire link on the SAME generation -> all RPCs refuse retired link,
    # Miauboxd switches to 'pending', history is preserved, and explicit relink
    # with a NEW receipt issues a NEW UUID without unique constraint failure!
    old_relink_receipt = issue(cat_work)
    assert call('POST', retire_route, yomi, {'p_link_id': cat_link}) == (200, True)
    # Replay of retirement is idempotent.
    assert call('POST', retire_route, yomi, {'p_link_id': cat_link}) == (200, True)
    assert monitor(target(replacement)) == (200, 'pending')
    assert receipt.read_link(yomi, cat_link)[0] == 409
    assert call('POST', base.CHAPTER, yomi, dict(chapter, p_link_id=cat_link))[0] == 409
    assert call('POST', cat_state_route, yomi, {'p_link_id': cat_link})[0] == 409
    assert call('POST', cat_begin_route, yomi, {
        'p_link_id': cat_link, 'p_batch_id': '40000000-0000-4000-8000-000000000004',
        'p_expected_revision': 2, 'p_total_chapters': 0, 'p_page_count': 0,
        'p_manifest_digest': hashlib.sha256(b'').hexdigest(),
    })[0] == 409
    # Owner still reads preserved history + chapters after link retirement.
    code, after_retire = call('POST', chapters_route, boxd, history_payload(target(replacement)))
    assert code == 200 and after_retire['link_active'] is False and after_retire['catalog_revision'] == 2
    # Relink on SAME generation with explicit fresh receipt yields a NEW link UUID!
    relinked = confirm(old_relink_receipt, cat_work)
    assert relinked != cat_link
    assert monitor(target(replacement)) == (200, 'linked')
    # Replay of old retirement NEVER affects the new link!
    assert call('POST', retire_route, yomi, {'p_link_id': cat_link}) == (200, True)
    assert receipt.read_link(yomi, relinked)[0] == 200
    assert monitor(target(replacement)) == (200, 'linked')
    # Wrong owner cannot retire someone else's link.
    assert call('POST', retire_route, other, {'p_link_id': relinked})[0] == 409
    base.denied(call('POST', retire_route, boxd, {'p_link_id': relinked}))
    assert receipt.read_link(yomi, relinked)[0] == 200

    # Retire works even AFTER the work is deleted from Miauboxd backup and gate is OFF!
    cur_rev, cur_doc = fetch()
    deleted_doc = copy.deepcopy(cur_doc)
    deleted_doc['library']['entries'] = [x for x in deleted_doc['library']['entries'] if x['id'] != TARGET]
    upload(deleted_doc, cur_rev)
    sql('begin; ' + lock + 'update ' + gate + ' set enabled=false,pilot_owner=null,pilot_record_id=null; commit;')
    assert call('POST', retire_route, yomi, {'p_link_id': relinked}) == (200, True)
    assert sql('select not enabled and pilot_owner is null and pilot_record_id is null from ' + gate) == 't'

    # Recreate TARGET with a NEW incarnation_id: old link/catalog/history must NOT
    # leak to the recreated work, and a fresh link + empty catalog + concurrent
    # chapter reads must serialize cleanly under the owner lock.
    sql(enable_pilot)
    cur_rev, cur_doc = fetch()
    recreated = copy.deepcopy(target(replacement))
    recreated['incarnation_id'] = RECREATED
    recreated_doc = copy.deepcopy(cur_doc)
    recreated_doc['library']['entries'].append(recreated)
    upload(recreated_doc, cur_rev)
    assert monitor(recreated) == (200, 'disabled')
    assert call('POST', chapters_route, boxd, history_payload(recreated)) == (200, None)
    assert monitor(recreated, True) == (200, 'pending')
    rec_work = '8' * 64
    rec_link = confirm(issue(rec_work), rec_work)
    assert rec_link != cat_link and rec_link != relinked
    assert monitor(recreated) == (200, 'linked')

    # Empty catalog (0 chapters, 0 pages) finalizes cleanly at revision 1.
    empty_batch = '40000000-0000-4000-8000-000000000005'
    empty_digest = hashlib.sha256(b'').hexdigest()
    assert call('POST', cat_begin_route, yomi, {
        'p_link_id': rec_link, 'p_batch_id': empty_batch, 'p_expected_revision': 0,
        'p_total_chapters': 0, 'p_page_count': 0, 'p_manifest_digest': empty_digest,
    }) == (200, {'batch_id': empty_batch, 'current_revision': 0, 'finalized_revision': None})
    assert call('POST', cat_fin_route, yomi, {
        'p_link_id': rec_link, 'p_batch_id': empty_batch,
    }) == (200, {'catalog_revision': 1, 'total_chapters': 0})

    # Two concurrent reading events serialize cleanly and preserve both receipts!
    conc_a = 'a' * 62 + '01'
    conc_b = 'a' * 62 + '02'
    with ThreadPoolExecutor(max_workers=2) as pool:
        f1 = pool.submit(call, 'POST', base.CHAPTER, yomi, {
            'p_link_id': rec_link, 'p_chapter_key': conc_a,
            'p_chapter_label': 'Concorrente A', 'p_chapter_number': 1,
        })
        f2 = pool.submit(call, 'POST', base.CHAPTER, yomi, {
            'p_link_id': rec_link, 'p_chapter_key': conc_b,
            'p_chapter_label': 'Concorrente B', 'p_chapter_number': 2,
        })
        r1, r2 = f1.result(), f2.result()
    assert r1 == (200, True) and r2 == (200, True)
    code, rec_ch = call('POST', chapters_route, boxd, history_payload(recreated))
    assert code == 200 and rec_ch['catalog_revision'] == 1
    assert rec_ch['progress']['extra_read_count'] == 2
    assert rec_ch['progress']['max_chapter_number'] == 2

    # Partial import revoked mid-import: page and finalize are refused (409), no leak!
    revoked_batch = '40000000-0000-4000-8000-000000000006'
    assert call('POST', cat_begin_route, yomi, {
        'p_link_id': rec_link, 'p_batch_id': revoked_batch, 'p_expected_revision': 1,
        'p_total_chapters': 105, 'p_page_count': 2, 'p_manifest_digest': cat_digest,
    })[0] == 200
    assert call('POST', cat_page_route, yomi, {
        'p_link_id': rec_link, 'p_batch_id': revoked_batch, 'p_page_index': 0,
        'p_items': cat_items[:100],
    }) == (200, True)
    # Revoke work consent mid-import!
    assert monitor(recreated, False) == (200, 'disabled')
    assert call('POST', cat_page_route, yomi, {
        'p_link_id': rec_link, 'p_batch_id': revoked_batch, 'p_page_index': 1,
        'p_items': cat_items[100:],
    })[0] == 409
    assert call('POST', cat_fin_route, yomi, {
        'p_link_id': rec_link, 'p_batch_id': revoked_batch,
    })[0] == 409
    # Reader sees untouched revision 1 (zero partial leak) and preserved concurrent receipts!
    code, after_rev = call('POST', chapters_route, boxd, history_payload(recreated))
    assert code == 200 and after_rev['catalog_revision'] == 1
    assert after_rev['link_active'] is False
    assert after_rev['progress']['extra_read_count'] == 2

    # Cleanup: leave gate OFF after proof.
    sql('begin; ' + lock + 'update ' + gate + ' set enabled=false,pilot_owner=null,pilot_record_id=null; commit;')
    assert sql('select not enabled and pilot_owner is null and pilot_record_id is null from ' + gate) == 't'
    print('writer generation proof: preserved data, stale rejection, catalog CAS, concurrent reads, delete/recreate, revoke mid-import, retire/relink, and exact owner/work pilot ok')


if __name__ == '__main__':
    install_writer()
    base.verify = verify
    base.main()
