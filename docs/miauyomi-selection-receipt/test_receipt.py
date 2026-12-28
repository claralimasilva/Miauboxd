"""Synthetic CI only: selection receipt over signed loopback HTTP."""
from concurrent.futures import ThreadPoolExecutor
import http.client
from pathlib import Path
import subprocess
import sys
import time

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / 'miauyomi-chapter-contract'))
# Same loopback PG17/PostgREST harness, signed JWTs and environment guard.
import test_postgrest as base  # noqa: E402

MATCH_V1 = '/rpc/miauboxd_miauyomi_match_v1'
MATCH = '/rpc/miauboxd_miauyomi_match_v2'
MATCH_CONSENT = '/rpc/miauboxd_miauyomi_match_consent_v1'
CONFIRM = '/rpc/miauboxd_miauyomi_confirm_link_v2'
READ_LINK = '/rpc/miauboxd_miauyomi_read_link_v1'
UNKNOWN_LINK = '30000000-0000-4000-8000-000000000099'
WORK = 'a' * 64
LOOKUP = {'p_work_key': WORK, 'p_ids': ['mal:manga:42']}
RECEIPTS = 'miauboxd_private.miauyomi_selection_receipts'
LINKS = 'miauboxd_private.miauyomi_work_links'
sql, call, jwt, denied = base.sql, base.call, base.jwt, base.denied


def reset_quota():
    sql('delete from miauboxd_private.miauyomi_match_quota')


def issue(token):
    reset_quota()
    code, rows = call('POST', MATCH, token, LOOKUP)
    assert code == 200 and len(rows) == 1, (code, rows)
    assert len(rows[0]['selection_receipt']) == 64
    return rows[0]['selection_receipt']


def confirm(token, receipt, work=WORK):
    return call('POST', CONFIRM, token, {'p_receipt': receipt, 'p_work_key': work})


def read_link(token, link):
    return call('POST', READ_LINK, token, {'p_link_id': link})


def rejected(result, message='Monitor selection unavailable'):
    code, body = result
    assert code == 409 and body['message'] == message, result


def touch_sidecar(expression='entries'):
    sql(f"update miauboxd_private.backup_books set entries={expression} "
        f"where user_id='{base.owner(1)}'")


def verify():
    yomi, boxd = jwt(1, 1, 1), jwt(1, 2, 2)
    other_owner, other_client = jwt(2, 1, 4), jwt(1, 4, 7)
    sql(f"insert into auth.sessions values ('{base.session(8)}','{base.client(1)}',"
        f"'{base.owner(1)}', now()+interval '1 day')")
    other_session = jwt(1, 1, 8)

    until = time.monotonic() + 35
    while True:
        try:
            initial = call('POST', MATCH, yomi, LOOKUP)
            if initial[0] != 503:
                break
        except (OSError, http.client.HTTPException):
            pass
        assert time.monotonic() < until, 'PostgREST fixture unavailable'
        time.sleep(0.5)

    # Integration off by default; both consents are required.
    denied(initial)
    denied(read_link(yomi, UNKNOWN_LINK))
    assert call('POST', MATCH_CONSENT, boxd, {'p_enabled': True}) == (200, True)
    denied(call('POST', MATCH, yomi, LOOKUP))
    assert call('POST', base.CONSENT, boxd, {'p_enabled': True}) == (200, True)
    denied(call('POST', MATCH, boxd, LOOKUP))
    assert call('POST', base.CONFIRM, yomi, {'p_work_key': WORK, 'p_selection': {}})[0] == 404
    assert call('POST', MATCH, yomi, dict(LOOKUP, p_work_key='x'))[0] == 400
    assert sql('select count(*) from miauboxd_private.miauyomi_match_quota') == '0'

    # Use real library field names. Distinct page counts and generic catalog
    # labels must never become chapter totals or reading dates.
    touch_sidecar("""jsonb_set(entries, '{0,entry}', entries#>'{0,entry}' ||
        '{"status":"active","rating":4.5,"total":300,"progress":17,
          "platforms":["Mangá","200 cap."],"history":[{"label":"Livro lido","at":"2025-01-01"}]}'::jsonb)""")
    rejected(read_link(yomi, UNKNOWN_LINK), 'Monitor link unavailable')

    # One quota row is shared by the old and the new lookup.
    receipt = issue(yomi)
    assert call('POST', MATCH_V1, yomi, {'p_ids': ['mal:manga:42']})[0] == 200
    assert sql('select minute_count from miauboxd_private.miauyomi_match_quota') == '2'
    assert sql(f"select count(*) from {RECEIPTS} where receipt_hash="
               f"sha256(convert_to('{receipt}','UTF8'))") == '1'
    assert receipt not in sql(f'select row_to_json(r) from {RECEIPTS} r')

    # The current writer proves no generation: confirmation stays blocked.
    rejected(confirm(yomi, receipt), 'Monitor edition generation unproven')
    assert sql(f'select count(*) from {LINKS}') == '0'
    # Why content is not enough: removing and recreating yields the same hash.
    edition = sql(f'select edition_hash from {RECEIPTS}')
    original = sql(f"select entries from miauboxd_private.backup_books where user_id='{base.owner(1)}'")
    touch_sidecar('entries - 0')
    touch_sidecar("'" + original.replace("'", "''") + "'::jsonb")
    issue(yomi)
    assert sql(f'select edition_hash from {RECEIPTS}') == edition

    without_generation = issue(yomi)
    subprocess.run(['psql', '-X', '-q', '-f', str(HERE / 'synthetic_generation.sql')],
                   check=True, timeout=15)
    rejected(confirm(yomi, without_generation), 'Monitor edition generation unproven')
    sql('grant select on miauboxd_private.synthetic_generation to miauboxd_miauyomi_projection_reader')

    # An ID is not a receipt, and a receipt is bound to where it was issued.
    assert confirm(yomi, 'mal:manga:42')[0] == 400
    rejected(confirm(yomi, 'c' * 64))
    superseded = issue(yomi)
    receipt = issue(yomi)
    rejected(confirm(yomi, superseded))
    assert call('POST', base.CONSENT, jwt(2, 2, 6), {'p_enabled': True}) == (200, True)
    assert call('POST', MATCH_CONSENT, jwt(2, 2, 6), {'p_enabled': True}) == (200, True)
    rejected(confirm(other_owner, receipt))
    rejected(confirm(other_client, receipt))
    rejected(confirm(other_session, receipt))
    rejected(confirm(yomi, receipt, 'd' * 64))
    denied(confirm(boxd, receipt))
    assert sql(f'select count(*) from {LINKS}') == '0'

    sql(f"update {RECEIPTS} set expires_at=clock_timestamp()-interval '1 second'")
    rejected(confirm(yomi, receipt))

    receipt = issue(yomi)
    touch_sidecar()  # same content, newer synthetic generation
    rejected(confirm(yomi, receipt))
    receipt = issue(yomi)
    touch_sidecar("""jsonb_set(entries, '{0,entry,bookIsbn}', '"9780000000002"')""")
    rejected(confirm(yomi, receipt))

    receipt = issue(yomi)
    for path in (MATCH_CONSENT, base.CONSENT):
        assert call('POST', path, boxd, {'p_enabled': False}) == (200, False)
        denied(confirm(yomi, receipt))
        assert call('POST', path, boxd, {'p_enabled': True}) == (200, True)
        rejected(confirm(yomi, receipt))
        receipt = issue(yomi)
        # An idempotent enable does not invalidate a new selection.
        assert call('POST', path, boxd, {'p_enabled': True}) == (200, True)
    sql(f"update auth.oauth_consents set revoked_at=now() where client_id='{base.client(1)}' "
        f"and user_id='{base.owner(1)}'")
    denied(confirm(yomi, receipt))
    sql('update auth.oauth_consents set revoked_at=null')

    # Concurrent retries of one confirmation yield one link.
    with ThreadPoolExecutor(max_workers=4) as pool:
        results = list(pool.map(lambda _: confirm(yomi, receipt), range(4)))
    status, link = results[0]
    assert status == 200 and results == [(200, link)] * 4, results
    assert sql(f'select count(*) from {LINKS}') == '1'
    rejected(confirm(other_session, receipt))
    rejected(confirm(yomi, receipt, 'd' * 64))

    expected = {
        'title': 'Same Title', 'status': 'active', 'rating_5': 4.5,
        'linked_chapter_reads': 0, 'total_chapters': None,
        'started_at': None, 'completed_at': None,
    }
    assert read_link(yomi, link) == (200, expected)
    rejected(read_link(other_owner, link), 'Monitor link unavailable')
    rejected(read_link(yomi, UNKNOWN_LINK), 'Monitor link unavailable')
    denied(read_link(boxd, link))
    denied(read_link(jwt(1, 3, 3), link))
    denied(read_link(jwt(1, 1, 5), link))  # expired database session
    denied(read_link(jwt(1, 1, 1, omit_client=True), link))
    denied(read_link(jwt(1, 1, 1, role='anon'), link))
    assert call('GET', READ_LINK + '?p_link_id=' + link, yomi)[0] in (401, 403, 404, 405)

    chapter = {'p_link_id': link, 'p_chapter_key': 'b' * 64, 'p_chapter_label': 'Capítulo 1'}
    assert call('POST', base.CHAPTER, yomi, chapter) == (200, True)
    assert call('POST', base.CHAPTER, yomi, chapter) == (200, True)
    assert read_link(yomi, link) == (200, dict(expected, linked_chapter_reads=1))
    assert call('POST', base.CHAPTER, yomi, dict(chapter, p_chapter_key='e' * 64,
                                               p_chapter_label='Capítulo 23.5')) == (200, True)
    assert read_link(yomi, link) == (200, dict(expected, linked_chapter_reads=2))
    sql(f"update auth.oauth_consents set revoked_at=now() where client_id='{base.client(1)}' "
        f"and user_id='{base.owner(1)}'")
    denied(read_link(yomi, link))
    sql('update auth.oauth_consents set revoked_at=null')
    assert read_link(yomi, link) == (200, dict(expected, linked_chapter_reads=2))

    # A previously confirmed link cannot resume after either consent changes.
    for path in (MATCH_CONSENT, base.CONSENT):
        assert call('POST', path, boxd, {'p_enabled': False}) == (200, False)
        assert call('POST', base.CHAPTER, yomi, chapter)[0] in (403, 409)
        assert read_link(yomi, link)[0] in (403, 409)
        assert call('POST', path, boxd, {'p_enabled': True}) == (200, True)
        assert call('POST', base.CHAPTER, yomi, chapter)[0] == 409
        rejected(read_link(yomi, link), 'Monitor link unavailable')
        rejected(confirm(yomi, receipt))
        fresh = issue(yomi)
        rejected(confirm(yomi, fresh), 'Monitor link unavailable')

    # A used receipt cannot bring back a removed link.
    sql(f'delete from {LINKS}')
    rejected(confirm(yomi, receipt))

    # Invalid/missing fields never make fake status, rating or dates.
    touch_sidecar("""jsonb_set(entries, '{0,entry}', entries#>'{0,entry}' ||
        '{"status":"notGame","rating":"5"}'::jsonb)""")
    link = confirm(yomi, issue(yomi))[1]
    assert read_link(yomi, link) == (200, dict(expected, status=None, rating_5=None))
    touch_sidecar()
    assert call('POST', base.CHAPTER, yomi, dict(chapter, p_link_id=link))[0] == 409
    rejected(read_link(yomi, link), 'Monitor link unavailable')

    # Changing an edition before projection cannot reuse that confirmed link.
    sql(f'delete from {LINKS}')
    link = confirm(yomi, issue(yomi))[1]
    touch_sidecar("""jsonb_set(entries, '{0,entry,bookIsbn}', '"9780000000003"')""")
    rejected(read_link(yomi, link), 'Monitor link unavailable')

    # New projection role has no write grants or raw-table privileges to caller.
    assert sql("""select
      has_table_privilege('authenticated','miauboxd_private.miauyomi_chapter_reads','SELECT')
      or has_table_privilege('miauboxd_miauyomi_projection_reader',
          'miauboxd_private.miauyomi_chapter_reads','INSERT')
      or has_table_privilege('miauboxd_miauyomi_projection_reader',
          'miauboxd_private.miauyomi_work_links','UPDATE')
      or has_table_privilege('miauboxd_miauyomi_projection_reader',
          'miauboxd_private.backup_books','UPDATE')""") == 'f'

    # At the limit nothing is issued and unused receipts survive the rollback.
    receipt = issue(yomi)
    before = sql(f'select count(*) from {RECEIPTS}')
    sql("update miauboxd_private.miauyomi_match_quota set minute_count=20, "
        "minute_start=date_trunc('minute',now(),'UTC')+interval '1 minute'")
    assert call('POST', MATCH, yomi, LOOKUP)[0] == 429
    assert sql(f'select count(*) from {RECEIPTS}') == before

    assert sql(f"""select has_table_privilege('authenticated','{RECEIPTS}','SELECT')
        or has_table_privilege('miauboxd_match_reader','{RECEIPTS}','UPDATE')
        or has_table_privilege('miauboxd_miauyomi_progress_writer','{RECEIPTS}','INSERT')
        or has_table_privilege('miauboxd_miauyomi_progress_writer','{RECEIPTS}','DELETE')""") == 'f'
    print('selection receipt: ok')


if __name__ == '__main__':
    base.verify = verify
    base.main()
