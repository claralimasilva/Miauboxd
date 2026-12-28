"""Synthetic CI only: signed loopback HTTP against disposable PG17/PostgREST."""
import base64
from concurrent.futures import ThreadPoolExecutor
import hashlib
import hmac
import http.client
import json
import os
import secrets
import subprocess
import time

IMAGE = ('ghcr.io/postgrest/postgrest:v16.8@'
         'sha256:5098cf05ce4a0fbbccff855f8d3c05238187db1698267e5d8af0281e24533337')
SECRET = secrets.token_hex(32)
CONFIRM = '/rpc/miauboxd_miauyomi_confirm_link_v1'
CHAPTER = '/rpc/miauboxd_miauyomi_record_chapter_v1'
CONSENT = '/rpc/miauboxd_miauyomi_progress_consent_v1'
assert tuple(os.environ.get(k) for k in
             ('PGHOST', 'PGPORT', 'PGDATABASE', 'PGUSER', 'PGPASSWORD')) == (
                 '127.0.0.1', '5432', 'chapter_fixture', 'postgres', 'fixture-only')


def sql(statement):
    return subprocess.check_output(
        ['psql', '-X', '-qAt', '-v', 'ON_ERROR_STOP=1', '-c', statement],
        text=True, timeout=15).strip()


def owner(n):
    return f'00000000-0000-4000-8000-{n:012d}'


def client(n):
    return f'10000000-0000-4000-8000-{n:012d}'


def session(n):
    return f'20000000-0000-4000-8000-{n:012d}'


def b64(value):
    return base64.urlsafe_b64encode(value).rstrip(b'=')


def jwt(who, app, sid, *, key=SECRET, role='authenticated', omit_client=False, expired=False):
    claims = {'role': role, 'sub': owner(who), 'client_id': client(app),
              'session_id': session(sid), 'exp': int(time.time()) + (-600 if expired else 600)}
    if omit_client:
        del claims['client_id']
    message = b'.'.join(b64(json.dumps(part, separators=(',', ':')).encode())
                        for part in ({'alg': 'HS256', 'typ': 'JWT'}, claims))
    signature = b64(hmac.new(key.encode(), message, hashlib.sha256).digest())
    return (message + b'.' + signature).decode()


def call(method, path, token, payload=None, *, books_client=False):
    # Fixed loopback destination, no redirects, proxies, or external requests.
    assert path.startswith('/') and not path.startswith('//')
    connection = http.client.HTTPConnection('127.0.0.1', 3000, timeout=10)
    try:
        headers = {'Authorization': 'Bearer ' + token,
                   'Content-Type': 'application/json'}
        if books_client:
            headers['x-client-info'] = 'miauboxd-books-v1'
        connection.request(method, path,
                           body=None if payload is None else json.dumps(payload),
                           headers=headers)
        response = connection.getresponse()
        raw = response.read(32 * 1024 + 1)
        assert len(raw) <= 32 * 1024, 'oversized response'
        return response.status, json.loads(raw or b'null')
    finally:
        connection.close()


def denied(result):
    code, _ = result
    assert code in (401, 403), ('expected authorization denial', code)


def verify():
    a_yomi = jwt(1, 1, 1)
    a_boxd = jwt(1, 2, 2)
    b_yomi = jwt(2, 1, 4)
    b_boxd = jwt(2, 2, 6)
    enable = {'p_enabled': True}
    disable = {'p_enabled': False}
    selection = {
        'record_id': 'mal:manga:42', 'title': 'Same Title', 'author': 'A',
        'source': 'AniList', 'publisher': 'Publisher', 'language': 'pt',
        'release_year': '2020',
    }
    confirm = {'p_work_key': 'a' * 64, 'p_selection': selection, 'p_catalog_id': 'anilist:manga:70'}
    chapter = {
        'p_link_id': '30000000-0000-4000-8000-000000000001',
        'p_chapter_key': 'b' * 64, 'p_chapter_label': 'Capítulo 12.5',
    }
    until = time.monotonic() + 35
    while True:
        try:
            initial = call('POST', CONFIRM, a_yomi, confirm)
            if initial[0] != 503:
                break
        except (OSError, http.client.HTTPException):
            pass
        if time.monotonic() >= until:
            raise AssertionError('PostgREST fixture unavailable')
        time.sleep(0.5)

    denied(initial)
    denied(call('POST', CONSENT, a_yomi, enable))
    denied(call('POST', CONSENT, jwt(1, 2, 2, omit_client=True), enable))
    assert call('POST', CONSENT, a_boxd, enable) == (200, True)
    denied(call('POST', CONFIRM, a_boxd, confirm))
    denied(call('POST', CONFIRM, b_yomi, confirm))
    denied(call('POST', CONFIRM, jwt(1, 3, 3), confirm))
    denied(call('POST', CONFIRM, jwt(1, 1, 5), confirm))  # expired DB session
    denied(call('POST', CONFIRM, jwt(1, 1, 4), confirm))  # mismatched session owner
    denied(call('POST', CONFIRM, jwt(1, 1, 1, expired=True), confirm))
    denied(call('POST', CONFIRM, jwt(1, 1, 1, key=secrets.token_hex(32)), confirm))
    denied(call('POST', CONFIRM, jwt(1, 1, 1, role='anon'), confirm))
    assert call('GET', CONFIRM, a_yomi)[0] in (401, 403, 404, 405)
    denied(call('GET', '/miau_backups?select=payload', a_yomi))
    # A valid request must reach the existing function for the authorized
    # client; only then does the Miauyomi denial prove the hook blocks it.
    backup_path = '/rpc/miauboxd_books_backup_fetch'
    code, backup = call('POST', backup_path, a_boxd, {}, books_client=True)
    assert code == 200 and len(backup) == 1
    assert backup[0]['revision'] == 1
    assert backup[0]['payload']['private'] == 'do-not-return-A'
    assert backup[0]['payload']['library']['entries'][0]['id'] == 'mal:manga:42'
    denied(call('POST', backup_path, a_yomi, {}, books_client=True))

    assert call('POST', CHAPTER, a_yomi, chapter)[0] == 409
    assert call('POST', CONFIRM, a_yomi, dict(confirm, p_work_key='missing'))[0] == 400
    assert call('POST', CONFIRM, a_yomi, dict(confirm, p_selection=[selection]))[0] == 400
    assert call('POST', CONFIRM, a_yomi, dict(confirm, p_selection=dict(selection, title='Stale')))[0] == 409
    assert call('POST', CONFIRM, a_yomi, dict(confirm, p_catalog_id='anilist:manga:99'))[0] == 409
    before = sql('select entries::text from miauboxd_private.backup_books order by user_id')
    with ThreadPoolExecutor(max_workers=4) as pool:
        confirmations = list(pool.map(lambda _: call('POST', CONFIRM, a_yomi, confirm), range(4)))
    status, link_id = confirmations[0]
    assert status == 200 and all(response == (200, link_id) for response in confirmations)
    assert sql('select count(*) from miauboxd_private.miauyomi_work_links') == '1'
    chapter['p_link_id'] = link_id

    other_edition = dict(selection, record_id='own-other', author='B',
                         source='Kitsu', publisher=None, language=None, release_year=None)
    assert call('POST', CONFIRM, a_yomi, dict(confirm, p_selection=other_edition, p_catalog_id=None))[0] == 409
    assert call('POST', CONSENT, b_boxd, enable) == (200, True)
    assert call('POST', CHAPTER, b_yomi, chapter)[0] == 409
    assert call('POST', CONFIRM, b_yomi, confirm)[0] == 409
    assert call('POST', CHAPTER, a_yomi, dict(chapter, p_chapter_label='  '))[0] == 400
    with ThreadPoolExecutor(max_workers=4) as pool:
        reads = list(pool.map(lambda _: call('POST', CHAPTER, a_yomi, chapter), range(4)))
    assert reads == [(200, True)] * 4
    read_row = sql('select row_to_json(r) from miauboxd_private.miauyomi_chapter_reads r')
    assert json.loads(read_row)['chapter_label'] == chapter['p_chapter_label']
    assert call('POST', CHAPTER, a_yomi, dict(chapter, p_chapter_label='Renomeado')) == (200, True)
    assert sql('select row_to_json(r) from miauboxd_private.miauyomi_chapter_reads r') == read_row
    assert sql('select entries::text from miauboxd_private.backup_books order by user_id') == before

    assert call('POST', CONSENT, a_boxd, disable) == (200, False)
    denied(call('POST', CHAPTER, a_yomi, chapter))
    denied(call('POST', CONFIRM, a_yomi, confirm))
    assert call('POST', CONSENT, a_boxd, enable) == (200, True)
    assert call('POST', CHAPTER, a_yomi, chapter) == (200, True)
    sql("update auth.oauth_consents set revoked_at=now() where client_id='" + client(1)
        + "' and user_id='" + owner(1) + "'")
    denied(call('POST', CHAPTER, a_yomi, chapter))
    sql("update auth.oauth_consents set revoked_at=null")
    with_duplicate = """update miauboxd_private.backup_books
        set entries = entries || jsonb_build_array(entries->0)
        where user_id='""" + owner(1) + "' and app_id='miauboxd'"
    sql(with_duplicate)
    assert call('POST', CONFIRM, a_yomi, confirm)[0] == 409
    assert call('POST', CHAPTER, a_yomi, chapter)[0] == 409
    sql("""update miauboxd_private.backup_books
        set entries=jsonb_set(entries - (jsonb_array_length(entries)-1),
                              '{0,entry,bookIsbn}', '"9780000000002"')
        where user_id='""" + owner(1) + "' and app_id='miauboxd'")
    assert call('POST', CHAPTER, a_yomi, chapter)[0] == 409
    sql("update miauboxd_private.backup_books set entries=entries-0 where user_id='"
        + owner(1) + "' and app_id='miauboxd'")
    assert call('POST', CHAPTER, a_yomi, chapter)[0] == 409
    assert sql('select row_to_json(r) from miauboxd_private.miauyomi_chapter_reads r') == read_row

    assert sql("""select has_table_privilege('authenticated',
        'miauboxd_private.miauyomi_chapter_reads', 'SELECT') or
        has_table_privilege('miauboxd_miauyomi_progress_writer',
        'miauboxd_private.backup_books', 'UPDATE') or
        has_table_privilege('miauboxd_miauyomi_progress_writer',
        'public.miau_backups', 'SELECT')""") == 'f'


def main():
    assert int(sql('show server_version_num')) // 10000 == 17
    sql("create role authenticator noinherit login password 'fixture-rest-only'; "
        "grant authenticated, anon, service_role to authenticator; "
        "grant execute on function miau_oauth_private.pre_request() to anon, service_role")
    container = subprocess.check_output([
        'docker', 'run', '--rm', '-d', '--network', 'host',
        '-e', 'PGRST_DB_URI=postgres://authenticator:fixture-rest-only@127.0.0.1:5432/chapter_fixture',
        '-e', 'PGRST_DB_SCHEMAS=public', '-e', 'PGRST_DB_ANON_ROLE=anon',
        '-e', 'PGRST_DB_PRE_REQUEST=miau_oauth_private.pre_request',
        '-e', 'PGRST_DB_POOL=4', '-e', 'PGRST_SERVER_HOST=127.0.0.1',
        '-e', 'PGRST_SERVER_PORT=3000', '-e', 'PGRST_JWT_SECRET',
        IMAGE], text=True, timeout=120, env=dict(os.environ, PGRST_JWT_SECRET=SECRET)).strip()
    try:
        verify()
    finally:
        subprocess.run(['docker', 'stop', container], check=True, timeout=20)


if __name__ == '__main__':
    main()
