"""Upgrade proof: old hosted history + pilot -> catalog contract, synthetic only."""
import copy
import hashlib
import json
import subprocess
import time
from pathlib import Path
import test_writer_generation as writer

base = writer.base
sql, call, jwt = writer.sql, writer.call, writer.jwt
HERE = Path(__file__).resolve().parent
GATE = 'miauboxd_private.miauyomi_generation_gate'
LINKS = 'miauboxd_private.miauyomi_work_links'
READS = 'miauboxd_private.miauyomi_chapter_reads'
CONSENTS = 'miauboxd_private.miauyomi_work_consent'
STATE = '/rpc/miauboxd_miauyomi_catalog_state_v1'
BEGIN = '/rpc/miauboxd_miauyomi_catalog_begin_v1'
PAGE = '/rpc/miauboxd_miauyomi_catalog_page_v1'
FINAL = '/rpc/miauboxd_miauyomi_catalog_finalize_v1'
CHAPTERS = '/rpc/miauboxd_miauyomi_chapters_v1'
RETIRE = '/rpc/miauboxd_miauyomi_retire_link_v1'
WORK = '/rpc/miauboxd_miauyomi_work_consent_v1'
DIARY = '/rpc/miauboxd_miauyomi_diary_v1'
MATCH = writer.receipt.MATCH

def apply_candidate(name):
    subprocess.run(['psql', '-X', '-v', 'ON_ERROR_STOP=1',
                    '-c', 'set role fixture_host_postgres', '-f', str(HERE / name)],
                   check=True, timeout=35)

def upgrade():
    writer.install_writer('hosted_history_before_catalog_fixture.sql')
    apply_candidate('hosted_pilot_candidate.sql')

def verify():
    boxd_a, yomi_a = jwt(1, 2, 2), jwt(1, 1, 1)
    boxd_b, yomi_b = jwt(2, 2, 6), jwt(2, 1, 4)
    until = time.monotonic() + 35
    while True:
        try:
            if call('POST', writer.FETCH, boxd_a, {}, books_client=True)[0] == 200:
                break
        except (OSError, base.http.client.HTTPException):
            pass
        assert time.monotonic() < until, 'PostgREST fixture unavailable'
        time.sleep(0.5)

    def prepare(owner, boxd, record, incarnation):
        code, rows = call('POST', writer.FETCH, boxd, {}, books_client=True)
        assert code == 200 and len(rows) == 1
        payload = copy.deepcopy(rows[0]['payload'])
        entry = next(e for e in payload['library']['entries'] if e['id'] == record)
        entry['incarnation_id'] = incarnation
        code, result = call('POST', writer.UPLOAD, boxd, {
            'snapshot': payload, 'expected_revision': rows[0]['revision']}, books_client=True)
        assert code == 200 and len(result) == 1
        # The identity tuple is also used by the real client and original writer test.
        keys = ('id', 'incarnation_id', 'kind', 'title', 'bookAuthor', 'source',
                'bookPublisher', 'bookLanguage', 'releaseYear', 'externalIds',
                'bookIsbn', 'bookFanfic', 'platforms')
        identity = dict(p_record_id=record, p_incarnation_id=incarnation,
                        p_identity=[entry.get(k) for k in keys])
        return identity

    a = prepare(1, boxd_a, writer.TARGET, writer.INCARNATION)
    b = prepare(2, boxd_b, 'other-owner', '30000000-0000-4000-8000-000000000099')
    sql("update " + GATE + " set pilot_owner=" + writer.literal(base.owner(1))
        + ",pilot_record_id=" + writer.literal(writer.TARGET) + ", enabled=true")
    def grant(boxd, identity):
        code, result = call('POST', WORK, boxd, identity)
        assert code == 200 and result['state'] == 'disabled', (code, result)
        code, result = call('POST', WORK, boxd, dict(identity, p_enabled=True,
                                                   p_expected_revision=result['revision']))
        assert code == 200 and result['state'] == 'pending', (code, result)
    def link(yomi, key):
        writer.receipt.reset_quota()
        code, matches = call('POST', MATCH, yomi, {
            'p_work_key': key, 'p_ids': ['mal:manga:42']})
        assert code == 200 and len(matches) == 1, (code, matches)
        return writer.receipt.confirm(yomi, matches[0]['selection_receipt'], key)

    grant(boxd_a, a)
    assert call('POST', WORK, boxd_b, b)[0] == 409
    key_a, key_b = 'a' * 64, 'b' * 64
    status, link_a = link(yomi_a, key_a)
    assert status == 200
    receipt = dict(p_link_id=link_a, p_chapter_key='c' * 64,
                   p_chapter_label='Before upgrade', p_chapter_number=1)
    assert call('POST', base.CHAPTER, yomi_a, receipt) == (200, True)

    def snapshot():
        return (
            sql("select jsonb_agg(to_jsonb(l)-'retired_at' order by link_id) from " + LINKS + " l"),
            sql("select jsonb_agg(to_jsonb(r) order by link_id,chapter_key) from " + READS + " r"),
            sql("select jsonb_agg(to_jsonb(c) order by user_id,record_id) from " + CONSENTS + " c"),
            sql("select jsonb_agg(entries order by user_id) from " + writer.BOOKS),
        )
    before = snapshot()
    # Prove a migration against an enabled pilot fails before any DDL.
    failed = subprocess.run(
        ['psql', '-X', '-v', 'ON_ERROR_STOP=1', '-c', 'set role fixture_host_postgres',
         '-f', str(HERE / 'hosted_catalog_upgrade.sql')],
        capture_output=True, text=True, timeout=35)
    assert failed.returncode and 'Monitor must be OFF before catalog upgrade' in failed.stderr
    assert snapshot() == before
    sql('update ' + GATE + ' set enabled=false')
    apply_candidate('hosted_catalog_upgrade.sql')
    assert snapshot() == before
    assert sql('select not enabled and not rollout_enabled from ' + GATE) == 't'
    # Reload schema/config only in the isolated fixture.
    sql("notify pgrst, 'reload schema'")
    until = time.monotonic() + 25
    while True:
        status = call('POST', STATE, yomi_a, {'p_link_id': link_a})[0]
        if status != 404:
            break
        assert time.monotonic() < until, 'New contract not exposed'
        time.sleep(0.3)
    assert status in (403, 409), status
    assert call('POST', WORK, boxd_b, b)[0] in (403, 409)
    sql('update ' + GATE + ' set enabled=true')
    assert call('POST', STATE, yomi_a, {'p_link_id': link_a}) == (200, {
        'catalog_revision': 0, 'total_chapters': 0, 'manifest_digest': None})
    assert call('POST', STATE, yomi_b, {'p_link_id': link_a})[0] in (403, 409)
    base.denied(call('POST', STATE, boxd_a, {'p_link_id': link_a}))
    base.denied(call('POST', CHAPTERS, yomi_a, a))
    assert call('POST', CHAPTERS, boxd_b, b)[0] in (403, 409)
    # Switch from one-work pilot to public opt-in. Nobody else is consented automatically.
    sql('update ' + GATE + ' set enabled=true,rollout_enabled=true,pilot_owner=null,pilot_record_id=null')
    assert call('POST', WORK, boxd_b, b)[1]['state'] == 'disabled'
    grant(boxd_b, b)
    code, link_b = link(yomi_b, key_b)
    assert code == 200 and link_a != link_b
    assert call('POST', STATE, yomi_b, {'p_link_id': link_a})[0] == 409
    assert call('POST', STATE, yomi_a, {'p_link_id': link_b})[0] == 409
    # Baseline catalog can be finalized after upgrade, while old real receipt stays intact.
    batch = '40000000-0000-4000-8000-000000000070'
    digest = hashlib.sha256(b'').hexdigest()
    manifest = dict(p_link_id=link_a, p_batch_id=batch, p_expected_revision=0,
                    p_total_chapters=0, p_page_count=0, p_manifest_digest=digest)
    assert call('POST', BEGIN, yomi_a, manifest)[0] == 200
    assert call('POST', FINAL, yomi_a, {'p_link_id': link_a, 'p_batch_id': batch}) == (
        200, {'catalog_revision': 1, 'total_chapters': 0})
    code, chapters = call('POST', CHAPTERS, boxd_a, a)
    assert code == 200 and chapters['catalog_revision'] == 1
    assert chapters['progress']['extra_read_count'] == 1
    code, diary = call('POST', DIARY, boxd_a, {})
    assert code == 200 and len(diary['chapters']) == 1
    assert call('POST', DIARY, boxd_b, {})[1]['chapters'] == []
    assert call('POST', RETIRE, yomi_b, {'p_link_id': link_a})[0] == 409
    assert call('POST', RETIRE, yomi_a, {'p_link_id': link_a}) == (200, True)
    assert call('POST', RETIRE, yomi_a, {'p_link_id': link_a}) == (200, True)
    assert call('POST', STATE, yomi_a, {'p_link_id': link_a})[0] == 409
    status, relink = link(yomi_a, key_a)
    assert status == 200 and relink != link_a
    assert call('POST', base.CHAPTER, yomi_a, receipt)[0] == 409
    # Rollback/kill switch blocks active operations, but changes no consent/history.
    sql('update ' + GATE + ' set enabled=false,rollout_enabled=false')
    assert call('POST', STATE, yomi_a, {'p_link_id': relink})[0] in (403, 409)
    assert sql('select count(*) from ' + READS) == '1'
    assert sql("select count(*) from " + LINKS + " where retired_at is null") == '2'
    assert sql('select not enabled and not rollout_enabled from ' + GATE) == 't'
    print('hosted upgrade proof: existing receipts and grants preserved, pilot/rollout isolation, old link retired, new link and gate OFF')

if __name__ == '__main__':
    upgrade()
    base.verify = verify
    base.main()
