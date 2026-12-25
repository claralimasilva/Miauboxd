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
MATCH = '/rpc/miauboxd_miauyomi_match_v1'
CONSENT = '/rpc/miauboxd_miauyomi_match_consent_v1'
BODY = {'p_ids': ['mal:manga:42']}
assert tuple(os.environ.get(k) for k in
             ('PGHOST', 'PGPORT', 'PGDATABASE', 'PGUSER', 'PGPASSWORD')) == (
                 '127.0.0.1', '5432', 'monitor_fixture', 'postgres', 'fixture-only')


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


def jwt(who, app, sid, *, key=SECRET, role='authenticated'):
    claims = {'role': role, 'sub': owner(who), 'client_id': client(app),
              'session_id': session(sid), 'exp': int(time.time()) + 600}
    message = b'.'.join(b64(json.dumps(part, separators=(',', ':')).encode())
                        for part in ({'alg': 'HS256', 'typ': 'JWT'}, claims))
    signature = b64(hmac.new(key.encode(), message, hashlib.sha256).digest())
    return (message + b'.' + signature).decode()


def call(method, path, token, payload=None):
    # Fixed loopback destination, no redirects, proxies, or external requests.
    assert path.startswith('/') and not path.startswith('//')
    connection = http.client.HTTPConnection('127.0.0.1', 3000, timeout=10)
    try:
        connection.request(method, path,
                           body=None if payload is None else json.dumps(payload),
                           headers={'Authorization': 'Bearer ' + token,
                                    'Content-Type': 'application/json'})
        response = connection.getresponse()
        raw = response.read(32 * 1024 + 1)
        assert len(raw) <= 32 * 1024, 'oversized response'
        return response.status, json.loads(raw or b'null')
    finally:
        connection.close()


def denied(result):
    code, _ = result
    assert code in (401, 403), ('expected authorization denial', code)


def success(result, record):
    code, rows = result
    assert code == 200 and isinstance(rows, list) and len(rows) == 1, code
    entry, = rows
    assert entry['record_id'] == record
    assert set(entry) == {'record_id', 'title', 'author', 'source', 'publisher',
                          'language', 'release_year', 'external_ids', 'more_candidates'}
    assert isinstance(entry['external_ids'], list) and len(entry['external_ids']) <= 12
    assert 'private' not in json.dumps(entry)
    return entry


# Only synthetic data created by fixture.sql. Revoke the fixture's previous
# opt-ins before running independent HTTP scenarios.
assert int(sql('show server_version_num')) // 10000 == 17
sql("delete from miauboxd_private.miauyomi_match_quota; "
    "delete from miauboxd_private.miauyomi_match_consent; "
    "create role authenticator noinherit login password 'fixture-rest-only'; "
    "grant authenticated, anon, service_role to authenticator; "
    "grant usage on schema miau_oauth_private to authenticated, anon, service_role")
a_yomi = jwt(1, 1, 1)
a_boxd = jwt(1, 2, 2)
b_yomi = jwt(2, 1, 4)
b_boxd = jwt(2, 2, 6)
container = None

try:
    container = subprocess.check_output([
        'docker', 'run', '--rm', '-d', '--network', 'host',
        '-e', 'PGRST_DB_URI=postgres://authenticator:fixture-rest-only@127.0.0.1:5432/monitor_fixture',
        '-e', 'PGRST_DB_SCHEMAS=public', '-e', 'PGRST_DB_ANON_ROLE=anon',
        '-e', 'PGRST_DB_PRE_REQUEST=miau_oauth_private.pre_request',
        '-e', 'PGRST_DB_POOL=4', '-e', 'PGRST_SERVER_HOST=127.0.0.1',
        '-e', 'PGRST_SERVER_PORT=3000', '-e', 'PGRST_JWT_SECRET',
        IMAGE], text=True, timeout=120, env=dict(os.environ, PGRST_JWT_SECRET=SECRET)).strip()
    # Wait on the actual mock endpoint; errors from valid JWT are then tested.
    until = time.monotonic() + 35
    while True:
        try:
            initial = call('POST', MATCH, a_yomi, BODY)
            if initial[0] != 503:
                break
        except (OSError, http.client.HTTPException):
            pass
        if time.monotonic() >= until:
            raise AssertionError('disposable PostgREST did not become ready')
        time.sleep(0.5)
    denied(initial)
    denied(call('POST', CONSENT, a_yomi, {'p_enabled': True}))
    code, _ = call('POST', CONSENT, a_boxd, {'p_enabled': True})
    assert code == 200, code
    row = success(call('POST', MATCH, a_yomi, BODY), 'mal:manga:42')
    assert row['external_ids'] == ['mal:manga:42', 'anilist:manga:70']
    exact = {'p_title': 'Same Title', 'p_author': 'A'}
    assert call('POST', MATCH, a_yomi, dict(exact, p_source='Synthetic Extension')) == (200, [])
    success(call('POST', MATCH, a_yomi, exact), 'mal:manga:42')
    assert call('POST', MATCH, a_yomi, {'p_title': 'Rooted Comic'}) == (200, [])
    assert sql("select day_count from miauboxd_private.miauyomi_match_quota where user_id='" + owner(1) + "'") == '4'
    assert call('POST', MATCH, jwt(1, 1, 1, key=secrets.token_hex(32)), BODY)[0] == 401
    denied(call('GET', MATCH + '?p_ids=%7Bmal%3Amanga%3A42%7D', a_yomi))
    denied(call('GET', '/miau_backups?select=payload', a_yomi))
    denied(call('POST', MATCH, jwt(2, 1, 1), BODY))  # mismatched owner/session
    denied(call('POST', MATCH, b_yomi, BODY))  # independent opt-in required
    denied(call('POST', MATCH, a_boxd, BODY))
    assert call('GET', CONSENT + '?p_enabled=false', a_boxd)[0] in (401, 403, 405)
    denied(call('POST', MATCH, jwt(1, 1, 1, role='service_role'), BODY))
    code, _ = call('POST', CONSENT, b_boxd, {'p_enabled': True})
    assert code == 200, code
    success(call('POST', MATCH, b_yomi, BODY), 'other-owner')
    code, _ = call('POST', CONSENT, a_boxd, {'p_enabled': False})
    assert code == 200, code
    denied(call('POST', MATCH, a_yomi, BODY))
    success(call('POST', MATCH, b_yomi, BODY), 'other-owner')
    # Seed future synthetic windows to exercise concurrency without timing
    # flakiness at minute/day boundaries. Older requests cannot rewind them.
    sql("update miauboxd_private.miauyomi_match_quota set minute_start=now()+interval '1 hour', "
        "minute_count=19, day_start=now()+interval '1 day', day_count=19 where user_id='"
        + owner(1) + "'")
    assert call('POST', CONSENT, a_boxd, {'p_enabled': True})[0] == 200
    with ThreadPoolExecutor(max_workers=2) as pool:
        results = list(pool.map(lambda _: call('POST', MATCH, a_yomi, BODY), range(2)))
    assert sorted(r[0] for r in results) == [200, 429], results
    assert sql("select minute_count || ':' || day_count from miauboxd_private.miauyomi_match_quota where user_id='"
               + owner(1) + "'") == '20:20'
    assert call('POST', MATCH, a_yomi, BODY)[0] == 429
    assert call('POST', MATCH, jwt(1, 4, 7), BODY)[0] == 429  # same owner, different verified client
    success(call('POST', MATCH, b_yomi, BODY), 'other-owner')
    assert call('POST', CONSENT, a_boxd, {'p_enabled': False})[0] == 200
    denied(call('POST', MATCH, a_yomi, BODY))
    assert call('POST', CONSENT, a_boxd, {'p_enabled': True})[0] == 200
    assert call('POST', MATCH, a_yomi, BODY)[0] == 429
    # Advance only the minute window; daily quota remains exhausted.
    sql("update miauboxd_private.miauyomi_match_quota set minute_start=now()-interval '2 minutes', "
        "minute_count=20, day_count=100 where user_id='" + owner(1) + "'")
    assert call('POST', MATCH, a_yomi, BODY)[0] == 429
    # Expired windows reset on the next accepted lookup.
    sql("update miauboxd_private.miauyomi_match_quota set day_start=now()-interval '2 days' where user_id='"
        + owner(1) + "'")
    success(call('POST', MATCH, a_yomi, BODY), 'mal:manga:42')
    assert sql("select minute_count || ':' || day_count from miauboxd_private.miauyomi_match_quota where user_id='"
               + owner(1) + "'") == '1:1'
    sql("update auth.oauth_consents set revoked_at=now() where user_id='"
        + owner(2) + "' and client_id='" + client(1) + "'")
    denied(call('POST', MATCH, b_yomi, BODY))
    print('PASS: signed JWT, exact POST, owner isolation, consent opt-in/revoke, backup denial')
finally:
    if container:
        subprocess.run(['docker', 'rm', '-f', container], check=True,
                       stdout=subprocess.DEVNULL, timeout=15)
