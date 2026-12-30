"""Native add proof; synthetic PG17/PostgREST loopback only, never hosted.
Run with the same fixture and environment as test_writer_generation.py.
The migration must also be reviewed against the hosted upgrade layout.
"""
from pathlib import Path
import copy
import json
import re
import subprocess
import time
import http.client
import uuid
from concurrent.futures import ThreadPoolExecutor

import test_writer_generation as writer
from test_writer_generation import base, call, sql, jwt, literal

HERE = Path(__file__).resolve().parent
ROOT = '/rpc/'
PREP = ROOT + 'miauboxd_miauyomi_prepare_add_v1'
COMMIT = ROOT + 'miauboxd_miauyomi_commit_add_v1'
VERIFY = ROOT + 'miauboxd_miauyomi_verify_catalog_v1'
READ = ROOT + 'miauboxd_miauyomi_read_link_v1'
FETCH = ROOT + 'miauboxd_books_backup_fetch'
UPLOAD = ROOT + 'miauboxd_books_backup_upload'
REMOVE_PREP = ROOT + 'miauboxd_books_prepare_native_removals_v1'
UPLOAD61 = ROOT + 'miauboxd_books_backup_upload_v61'
DELETE61 = ROOT + 'miauboxd_books_backup_delete_v61'
ADOPT_PREP = ROOT + 'miauboxd_books_prepare_native_adoption_v1'
UPLOAD62 = ROOT + 'miauboxd_books_backup_upload_v62'
NATIVE = 'miauboxd_private.miauyomi_native_gate'
GEN = 'miauboxd_private.miauyomi_generation_gate'

def fetch(boxd):
    code, rows = call('POST', FETCH, boxd, {}, books_client=True)
    assert code == 200 and len(rows) == 1, (code, rows)
    return rows[0]['revision'], rows[0]['payload']

def request(key, selection, enable=False, distinct=False):
    return {'p_request_id':str(uuid.uuid4()), 'p_work_key':key,
            'p_selection':selection, 'p_confirm_distinct':distinct,
            'p_enable_account_consent':enable}

def prepare(tok, req):
    code, result = call('POST', PREP, tok, req)
    assert code == 200 and result['state'] == 'ready', (code,result)
    assert len(result['candidates']) == 1
    return result['candidates'][0]

def commit(tok, req, candidate):
    return call('POST', COMMIT, tok, {
        'p_request_id':req['p_request_id'],
        'p_work_key':req['p_work_key'],
        'p_receipt':candidate['receipt'],
        'p_consent':True,
        'p_enable_account_consent':req['p_enable_account_consent'],
    })

def upload(boxd, revision, doc):
    return call('POST', UPLOAD, boxd, {
       'snapshot':doc,'expected_revision':revision
    },books_client=True)

def account_consent(owner):
    # Read both actual persisted rows from the disposable fixture, not the
    # response or a fabricated grant. NULL represents an absent consent row.
    return json.loads(sql(
        "select jsonb_build_array("
        "(select jsonb_build_array(epoch,enabled) from miauboxd_private.miauyomi_match_consent where user_id="+literal(owner)+"),"
        "(select jsonb_build_array(epoch,enabled) from miauboxd_private.miauyomi_progress_consent where user_id="+literal(owner)+"))"
    ))

def role_only_jwt(role):
    # Real service credentials have no end-user sub/client_id. These JWTs use
    # only the loopback harness's random signing secret, never a real project.
    claims={'role':role,'exp':int(time.time())+600}
    message=b'.'.join(base.b64(json.dumps(part,separators=(',',':')).encode())
        for part in ({'alg':'HS256','typ':'JWT'},claims))
    signature=base.b64(base.hmac.new(base.SECRET.encode(),message,base.hashlib.sha256).digest())
    return (message+b'.'+signature).decode()


def apply_guard_fix_fixture():
    # Production SQL pins the exact live pre_request before/after hashes.
    # The fixture reconstructs the same guard on its own baseline, so replace
    # just those two literal fingerprints with disposable fixture fingerprints.
    # The SQL statements, full before/after block, role checks and postflight
    # are otherwise identical to what would be reviewed for deployment.
    migration=(HERE/'native_add_pre_request_fix.sql').read_text()
    old=re.search(r'old_block constant text:=\$old\$([\s\S]*?)\$old\$;',migration).group(1)
    new=re.search(r'new_block constant text:=\$new\$([\s\S]*?)\$new\$;',migration).group(1)
    definition="pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure)"
    before=sql("select md5("+definition+")")
    after=sql("select md5(replace("+definition+","+literal(old)+","+literal(new)+"))")
    assert before!=after
    for production,fixture in (
            ('a52f4467a9a57e5fc65fa510999bb89a',before),
            ('ef9b50c830e1df12b195fc781ff6530b',after)):
        assert migration.count(production)==1
        migration=migration.replace(production,fixture)
    result=subprocess.run(['psql','-X','-v','ON_ERROR_STOP=1',
        '-c','set role fixture_host_postgres','-f','-'],input=migration,
        text=True,check=True,timeout=30)
    assert result.returncode==0 and sql("select md5("+definition+")")==after


def parent_lock(role,claims,owner):
    # Directly verify the same advisory lock for authorized OAuth and legacy
    # writers, and no lock for a service/anonymous request without an owner.
    # All statements and lock lifetime are inside this disposable transaction.
    assert role in ('authenticated','service_role','anon')
    key="hashtextextended("+literal(owner)+",2587396104)"
    result=sql("begin; set local role "+role+"; "
        "select set_config('request.jwt.claims',"+literal(json.dumps(claims))+",true); "
        "select set_config('request.path','/miau_backups',true); "
        "select set_config('request.method','PATCH',true); "
        "select miau_oauth_private.pre_request(); "
        "select exists(select 1 from pg_locks where pid=pg_backend_pid() "
        "and locktype='advisory' and granted and objsubid=1 "
        "and classid::bigint=(("+key+" >> 32) & 4294967295::bigint) "
        "and objid::bigint=("+key+" & 4294967295::bigint)); rollback;")
    return result.splitlines()[-1]


def verify_service_guard_regression():
    assert sql("select has_function_privilege('service_role','miau_oauth_private.app_allowed(text)','EXECUTE')")=='f'
    service=role_only_jwt('service_role')
    anon=role_only_jwt('anon')
    yomi=jwt(2,1,4)
    legacy=jwt(1,2,2,omit_client=True)
    quota=ROOT+'miau_catalog_reserve'
    payload={'p_scope':'native-guard-regression','p_limit':1}
    # Prove the real regression first (not an untested workaround). This
    # invokes the actual versioned reserve body through PostgREST's hook.
    code,reason=call('POST',quota,service,payload)
    assert code==403 and reason['code']=='42501' and 'app_allowed' in reason['message'],(code,reason)
    assert sql("select count(*) from public.miau_catalog_quota")== '0'
    native_before=sql('select enabled from '+NATIVE+' where singleton')
    generation_before=sql('select enabled from '+GEN+' where singleton')
    apply_guard_fix_fixture()
    assert sql('select enabled from '+NATIVE+' where singleton')==native_before
    assert sql('select enabled from '+GEN+' where singleton')==generation_before
    assert sql("select has_function_privilege('service_role','miau_oauth_private.app_allowed(text)','EXECUTE')")=='f'
    assert sql("select has_function_privilege('anon','miau_oauth_private.app_allowed(text)','EXECUTE')")=='f'
    assert call('POST',quota,service,payload)==(200,True)
    assert call('POST',quota,service,payload)==(200,False)
    assert call('GET','/miauyomi_verified_manga_cache?select=provider',service)==(200,[])
    for tok in (anon,yomi,legacy):
        base.denied(call('POST',quota,tok,payload))
    for tok in (anon,legacy,service):
        base.denied(call('POST',VERIFY,tok,{}))
    assert fetch(legacy)[0]==1
    assert parent_lock('authenticated',{'role':'authenticated','sub':base.owner(1)},base.owner(1))=='t'
    assert parent_lock('authenticated',{'role':'authenticated','sub':base.owner(1),
        'client_id':base.client(2),'session_id':base.session(2)},base.owner(1))=='t'
    assert parent_lock('service_role',{'role':'service_role'},base.owner(1))=='f'
    assert parent_lock('anon',{'role':'anon'},base.owner(1))=='f'
    base.denied(call('PATCH','/miau_backups?user_id=eq.'+base.owner(2)+'&app_id=eq.miauboxd',
        yomi,{'payload':{}}))
    print('Native guard proof: reserve reproduced 403, then passed; exact owner lock and ACL preserved')


def verify_native_cover_and_initial_status():
    # Upgrade after existing native records already exist: no backfill of
    # status, poster or automatic marker for any previously created work.
    before=sql("select count(*) from miauboxd_private.miauyomi_native_protection")
    assert int(before)>0
    subprocess.run(['psql','-X','-v','ON_ERROR_STOP=1',
        '-c','set role fixture_host_postgres','-f',
        str(HERE/'native_add_public_metadata_initial_status_candidate.sql')],
        check=True,timeout=30)
    # Hosted has a standalone chapters_v1 route; this disposable history
    # fixture installs one shared Boxd history/chapters/consent/diary block.
    # Keep the production migration byte-for-byte unchanged. Adapt the
    # full, exact fixture block (including its authorization predicate),
    # not a guessed substring or a permissive hash. PG computes the exact
    # before/after fingerprints of this freshly installed fixture only.
    migration=(HERE/'native_logical_chapters_v2_candidate.sql').read_text()
    old=re.search(r'old_block constant text:=\$old\$([\s\S]*?)\$old\$;',migration).group(1)
    new=re.search(r'new_block constant text:=\$new\$([\s\S]*?)\$new\$;',migration).group(1)
    assert old=="if route = '/rpc/miauboxd_miauyomi_chapters_v1' then"
    assert new=="if route in ('/rpc/miauboxd_miauyomi_chapters_v1','/rpc/miauboxd_miauyomi_chapters_v2') then"
    fixture_old=""" if route in ('/rpc/miauboxd_miauyomi_history_v1','/rpc/miauboxd_miauyomi_chapters_v1','/rpc/miauboxd_miauyomi_work_consent_v1','/rpc/miauboxd_miauyomi_diary_v1') then
   if auth.uid() is not null and auth.jwt()->>'role'='authenticated'
      and auth.jwt()->>'client_id' is not null
      and current_setting('request.method',true)='POST'
      and miau_oauth_private.app_allowed('miauboxd') then return; end if;
   raise insufficient_privilege using message='Monitor permission denied';
 end if;"""
    fixture_new=fixture_old.replace(
        "'/rpc/miauboxd_miauyomi_chapters_v1',",
        "'/rpc/miauboxd_miauyomi_chapters_v1','/rpc/miauboxd_miauyomi_chapters_v2',")
    assert (HERE/'hosted_history_candidate.sql').read_text().count(fixture_old)==1
    definition="pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure)"
    assert sql("select (length("+definition+")-length(replace("+definition+","+
        literal(fixture_old)+",'')))=length("+literal(fixture_old)+")")=='t'
    assert sql("select strpos("+definition+","+literal(old)+")=0 and strpos("+definition+
        ",'/rpc/miauboxd_miauyomi_chapters_v2')=0")=='t'
    acl_query=("select jsonb_build_array(proowner,proacl::text) from pg_proc "
        "where oid='miau_oauth_private.pre_request()'::regprocedure")
    acl_before=sql(acl_query)
    before_guard=sql("select md5("+definition+")")
    after_guard=sql("select md5(replace("+definition+","+literal(fixture_old)+","+literal(fixture_new)+"))")
    # Pin the full fixture definition observed in failing native CI job
    # 163037690901, not any function that happens to contain this block.
    assert before_guard=='0cc1265351987a99c7cbbdcab73d1fec'
    assert re.fullmatch(r'[0-9a-f]{32}',after_guard) and before_guard!=after_guard
    assert migration.count('ef9b50c830e1df12b195fc781ff6530b')==1
    assert migration.count('2848ee8d12e95b6db6ce565e7a826c26')==1
    migration=migration.replace('$old$'+old+'$old$','$old$'+fixture_old+'$old$')
    migration=migration.replace('$new$'+new+'$new$','$new$'+fixture_new+'$new$')
    migration=migration.replace('ef9b50c830e1df12b195fc781ff6530b',before_guard)
    migration=migration.replace('2848ee8d12e95b6db6ce565e7a826c26',after_guard)
    subprocess.run(['psql','-X','-v','ON_ERROR_STOP=1','-c','set role fixture_host_postgres',
        '-f','-'],input=migration,text=True,check=True,timeout=30)
    assert sql("select md5("+definition+")")==after_guard
    assert sql(acl_query)==acl_before
    assert sql("select (length("+definition+")-length(replace("+definition+","+
        literal(fixture_new)+",'')))=length("+literal(fixture_new)+")")=='t'
    assert sql("select strpos("+definition+","+literal(fixture_old)+")=0")=='t'
    assert sql("select not has_function_privilege('service_role','miau_oauth_private.app_allowed(text)','execute') "
        "and not has_function_privilege('anon','miau_oauth_private.app_allowed(text)','execute') "
        "and has_function_privilege('authenticated','miau_oauth_private.app_allowed(text)','execute')")=='t'
    assert sql("select count(*) from miauboxd_private.miauyomi_native_protection where initial_status_pending")== '0'
    assert sql("select count(*) from miauboxd_private.miauyomi_native_protection")==before
    # Defensive SQL verification even for malformed service cache metadata.
    valid='https://s4.anilist.co/file/anilistcdn/media/manga/cover/large/bx12345-test.jpg'
    poster_checks=[
        ('anilist','12345',valid,valid),
        ('anilist','12346',valid,''),
        ('anilist','12345',valid+'?token=not-public',''),
        ('anilist','12345','https://private.invalid/12345.jpg',''),
        ('mal','42','https://cdn.myanimelist.net/images/manga/1/2.jpg','https://cdn.myanimelist.net/images/manga/1/2.jpg'),
        ('kitsu','555','https://media.kitsu.app/manga/555/large.jpg','https://media.kitsu.app/manga/555/large.jpg'),
        ('kitsu','555','https://media.kitsu.app/manga/poster_images/555/medium.png','https://media.kitsu.app/manga/poster_images/555/medium.png'),
        ('kitsu','555','https://media.kitsu.app/manga/556/large.jpg',''),
    ]
    for provider,catalog_id,poster,expected in poster_checks:
        assert sql("select miauboxd_private.native_verified_poster("+literal(json.dumps({'poster':poster}))+"::jsonb,"+
            literal(provider)+","+literal(catalog_id)+")")==expected
    assert sql("select miauboxd_private.native_verified_poster('{}'::jsonb,'anilist','12345')")== ''
    assert sql("select miauboxd_private.native_verified_poster("+literal(json.dumps({'poster':valid}))+"::jsonb,null,null)")== ''

    # New isolated synthetic account, both apps, no real credentials.
    owner=base.owner(3)
    sql("insert into auth.users(id) values("+literal(owner)+"); "
        "insert into auth.sessions(id,oauth_client_id,user_id,not_after) values"
        "("+literal(base.session(31))+","+literal(base.client(1))+","+literal(owner)+",now()+interval '1 hour'),"
        "("+literal(base.session(32))+","+literal(base.client(2))+","+literal(owner)+",now()+interval '1 hour'); "
        "insert into auth.oauth_consents(client_id,user_id,revoked_at) values"
        "("+literal(base.client(1))+","+literal(owner)+",null),"
        "("+literal(base.client(2))+","+literal(owner)+",null)")
    yomi,boxd=jwt(3,1,31),jwt(3,2,32)

    chapters_v1=ROOT+'miauboxd_miauyomi_chapters_v1'
    chapters_v2=ROOT+'miauboxd_miauyomi_chapters_v2'
    def chapter_request(row):
        identity=[row.get(key) for key in ('id','incarnation_id','kind','title',
            'bookAuthor','source','bookPublisher','bookLanguage','releaseYear',
            'externalIds','bookIsbn','bookFanfic','platforms')]
        return {'p_record_id':row['id'],'p_incarnation_id':row['incarnation_id'],'p_identity':identity}
    def check_acl():
        for role in ('anon','authenticated','service_role'):
            assert sql("select has_function_privilege("+literal(role)+
                ",'miauboxd_private.native_initial_status_after_catalog(uuid,bigint)','execute')")=='f'
        for role in ('anon','service_role'):
            assert sql("select has_function_privilege("+literal(role)+
                ",'public.miauboxd_miauyomi_chapters_v2(text,text,jsonb,bigint,integer,integer,text)','execute')")=='f'
        assert sql("select has_function_privilege('authenticated',"+
            "'public.miauboxd_miauyomi_chapters_v2(text,text,jsonb,bigint,integer,integer,text)','execute')")=='t'
    check_acl()
    # The migration runs AFTER the loopback PostgREST container has already
    # loaded its schema. Prove the exact PostgreSQL RPC and grant exist before
    # asking that disposable process to reload its cache.
    signature='public.miauboxd_miauyomi_chapters_v2(text,text,jsonb,bigint,integer,integer,text)'
    assert sql("select pronargdefaults=4 and prosecdef "
        "and pg_get_userbyid(proowner)='miauboxd_miauyomi_projection_reader' "
        "and proargnames=ARRAY['p_record_id','p_incarnation_id','p_identity',"
        "'p_expected_revision','p_offset','p_limit','p_expected_progress_digest']::text[] "
        "from pg_proc where oid="+literal(signature)+"::regprocedure")=='t'
    sql("select pg_notify('pgrst','reload schema')")

    def first_v2_page(args):
        # Only this initial read-only synthetic probe may wait for the exact
        # new route to enter the schema cache. All subsequent assertions keep
        # their original single request. A permission, contract, data, or
        # other 404/error still fails immediately; no blind retry.
        until=time.monotonic()+5
        while True:
            code,response=call('POST',chapters_v2,boxd,dict(args,p_limit=13))
            missing=(code==404 and isinstance(response,dict)
                and response.get('code')=='PGRST202'
                and 'public.miauboxd_miauyomi_chapters_v2(' in response.get('message',''))
            if not missing:
                return code,response
            assert time.monotonic()<until,('schema reload did not expose exact v2 RPC',code,response)
            time.sleep(.05)

    def send_catalog(link,items,previous_revision=0):
        import hashlib
        from decimal import Decimal, ROUND_HALF_UP
        digest_lines=[]
        for item in items:
            num=item['chapter_number']
            canonical='' if num is None else str(int((Decimal(str(num))*1000).quantize(Decimal('1'),rounding=ROUND_HALF_UP)))
            label_hash=hashlib.sha256(item['chapter_label'].encode()).hexdigest()
            digest_lines.append(f"{item['position']}|{item['chapter_key']}|{'1' if item['is_read'] else '0'}|{canonical}|{label_hash}")
        manifest=hashlib.sha256('\n'.join(digest_lines).encode()).hexdigest()
        batch=str(uuid.uuid4())
        common={'p_link_id':link,'p_batch_id':batch}
        page_count=(len(items)+99)//100
        code,begin=call('POST',ROOT+'miauboxd_miauyomi_catalog_begin_v1',yomi,dict(common,
            p_expected_revision=previous_revision,p_total_chapters=len(items),p_page_count=page_count,p_manifest_digest=manifest))
        assert code==200,(code,begin)
        for page in range(page_count):
            assert call('POST',ROOT+'miauboxd_miauyomi_catalog_page_v1',yomi,dict(common,
                p_page_index=page,p_items=items[page*100:(page+1)*100]))==(200,True)
        result=call('POST',ROOT+'miauboxd_miauyomi_catalog_finalize_v1',yomi,common)
        assert result==(200,{'catalog_revision':previous_revision+1,'total_chapters':len(items)}),result
        assert call('POST',ROOT+'miauboxd_miauyomi_catalog_finalize_v1',yomi,common)==result

    metadata={'provider':'anilist','id':'12345','title':'Cover fixture comic',
        'author':'Synthetic author','artist':'','synopsis':'','genres':['Drama'],'poster':valid}
    sql("insert into public.miauyomi_verified_manga_cache values('anilist','12345',"+
        literal(json.dumps(metadata))+"::jsonb,now()+interval '10 minutes')")
    req=request('d'*64,{'kind':'catalog','provider':'anilist','id':'12345'},enable=True)
    choice=prepare(yomi,req)
    code,linked=commit(yomi,req,choice)
    assert code==200 and linked['state']=='linked'
    rev,doc=fetch(boxd)
    row=doc['library']['entries'][0]
    assert row['poster']==valid and row['status']=='planned' and row['history']==[]
    assert sql("select initial_status_pending from miauboxd_private.miauyomi_native_protection where user_id="+literal(owner)+" and record_id="+literal(row['id']))=='t'
    items=[{'position':i,'chapter_key':f'{i+1:064x}','chapter_label':f'Capítulo {n}',
        'chapter_number':n,'is_read':n<=45}
        for i,n in enumerate(list(range(1,52))+list(range(1,41)))]
    assert len(items)==91 and sum(item['is_read'] for item in items)==85
    send_catalog(linked['link_id'],items)
    rev_after,after=fetch(boxd)
    expected=copy.deepcopy(doc)
    expected['library']['entries'][0]['status']='active'
    assert rev_after==rev+1 and after==expected,(rev_after,rev)
    assert sql("select initial_status_pending from miauboxd_private.miauyomi_native_protection where user_id="+literal(owner)+" and record_id="+literal(row['id']))=='f'
    assert sql("select count(*) from miauboxd_private.miauyomi_chapter_reads where user_id="+literal(owner))=='0'
    # v1 remains raw. v2 reads the identical catalog without rewriting
    # any raw key or emitting a reading event. 91 rows -> 51 logical chapters.
    args=chapter_request(expected['library']['entries'][0])
    code,raw=call('POST',chapters_v1,boxd,args)
    assert code==200 and raw['progress']['total_chapters']==91 and raw['progress']['read_chapters']==85,(code,raw)
    code,grouped=first_v2_page(args)
    assert code==200,(code,grouped)
    assert grouped['progress']['total_chapters']==51
    assert grouped['progress']['raw_variant_count']==91
    assert grouped['progress']['read_chapters']==45
    assert grouped['progress']['unread_chapters']==6
    assert grouped['progress']['max_chapter_number']==45
    assert grouped['progress']['extra_read_count']==0 and grouped['progress']['latest_chapter_label'] is None
    digest=grouped['progress_digest']
    assert re.fullmatch(r'[0-9a-f]{64}',digest)
    assert call('POST',chapters_v2,boxd,dict(args,p_offset=13,p_limit=13))[0]==400
    assert call('POST',chapters_v2,boxd,dict(args,p_offset=13,p_limit=13,
        p_expected_revision=1,p_expected_progress_digest='0'*64))[0]==409
    pages=grouped['chapters']
    while grouped['has_more']:
        code,grouped=call('POST',chapters_v2,boxd,dict(args,p_offset=grouped['next_offset'],
            p_limit=13,p_expected_revision=1,p_expected_progress_digest=digest))
        assert code==200 and grouped['progress_digest']==digest,(code,grouped)
        pages.extend(grouped['chapters'])
    assert len(pages)==51 and len({row['group_key'] for row in pages})==51
    assert sum(row['variant_count'] for row in pages)==91
    assert all(row['grouping']=='number' and row['recorded_at'] is None for row in pages)
    assert all(row['chapter_key'] in {item['chapter_key'] for item in items} for row in pages)
    assert call('POST',chapters_v2,jwt(1,2,2),args)[0]==409
    base.denied(call('POST',chapters_v2,yomi,args))
    base.denied(call('POST',chapters_v2,role_only_jwt('service_role'),args))
    base.denied(call('POST',chapters_v2,role_only_jwt('anon'),args))
    # A manually changed status/cover on a new work must be left intact even
    # when its first catalog includes reads. The marker is consumed anyway.
    custom=request('e'*64,{'kind':'custom','title':'Manual choice fixture'})
    custom_choice=prepare(yomi,custom)
    code,manual=commit(yomi,custom,custom_choice)
    assert code==200
    base_rev,manual_doc=fetch(boxd)
    manual_row=next(e for e in manual_doc['library']['entries'] if e['id']==manual['record_id'])
    assert manual_row['poster']=='' and manual_row['status']=='planned'
    manual_row['poster']='https://manual.example.invalid/cover.jpg'
    manual_row['status']='paused'
    assert upload(boxd,base_rev,manual_doc)[0]==200
    modified_rev,modified_doc=fetch(boxd)
    # Mixed read scanlator variants, fractional chapters, explicit edition/part
    # ambiguity, extras and unknown numbers. No label guesses or raw key merge.
    mixed=[
        ('Capítulo 1.5',1.5,False),('Chapter 1.5',1.5,True),
        ('Capítulo 1.5 [PT-BR]',1.5,False),
        ('Volume 2 Chapter 1.5',1.5,False),('Volume 3 Chapter 1.5',1.5,True),
        ('Extra 1.5',1.5,False),('Special 1.5',1.5,False),
        ('Capítulo 1.5 Pt.2',1.5,False),
        ('Unnumbered one',None,True),('Unnumbered two',None,False),
        ('Capítulo 2.5',2.5,False),
    ]
    mixed_items=[{'position':i,'chapter_key':f'{1000+i:064x}',
        'chapter_label':label,'chapter_number':num,'is_read':read}
        for i,(label,num,read) in enumerate(mixed)]
    send_catalog(manual['link_id'],mixed_items)
    manual_args=chapter_request(manual_row)
    code,mixed_projection=call('POST',chapters_v2,boxd,manual_args)
    assert code==200,(code,mixed_projection)
    assert mixed_projection['progress']['raw_variant_count']==11
    assert mixed_projection['progress']['total_chapters']==9
    assert mixed_projection['progress']['read_chapters']==3
    assert mixed_projection['progress']['max_chapter_number']==1.5
    assert [g['variant_count'] for g in mixed_projection['chapters']]==[3,1,1,1,1,1,1,1,1]
    assert mixed_projection['chapters'][0]['is_read'] is True
    assert mixed_projection['chapters'][0]['grouping']=='number'
    assert all(g['grouping']=='raw' for g in mixed_projection['chapters'][1:8])
    assert mixed_projection['chapters'][8]['grouping']=='number'
    assert mixed_projection['progress']['latest_chapter_label'] is None

    assert fetch(boxd)==(modified_rev,modified_doc)
    assert sql("select initial_status_pending from miauboxd_private.miauyomi_native_protection where user_id="+literal(owner)+" and record_id="+literal(manual['record_id']))=='f'
    assert sql("select count(*) from miauboxd_private.miauyomi_chapter_reads where user_id="+literal(owner))=='0'
    # An actual reading event after page one changes v2's progress fence,
    # even though the catalog revision stays 1. Do not mix versions of pages.
    code,page_before=call('POST',chapters_v2,boxd,dict(manual_args,p_limit=2))
    assert code==200 and page_before['has_more']
    event_item=mixed_items[-1]
    assert call('POST',base.CHAPTER,yomi,{
        'p_link_id':manual['link_id'],'p_chapter_key':event_item['chapter_key'],
        'p_chapter_label':event_item['chapter_label'],'p_chapter_number':event_item['chapter_number'],
    })==(200,True)
    assert call('POST',chapters_v2,boxd,dict(manual_args,p_offset=2,p_limit=2,
        p_expected_revision=1,p_expected_progress_digest=page_before['progress_digest']))[0]==409
    code,reloaded=call('POST',chapters_v2,boxd,manual_args)
    assert code==200 and reloaded['catalog_revision']==1
    assert reloaded['progress_digest']!=page_before['progress_digest']
    assert reloaded['progress']['read_chapters']==4 and reloaded['progress']['max_chapter_number']==2.5
    assert reloaded['progress']['latest_chapter_label']==event_item['chapter_label']
    actual=next(ch for ch in reloaded['chapters'] if ch['chapter_key']==event_item['chapter_key'])
    assert actual['is_read'] is True and actual['read_source']=='event' and actual['recorded_at'] is not None
    assert all(ch['recorded_at'] is None for ch in reloaded['chapters'] if ch['chapter_key']!=event_item['chapter_key'])
    assert sql("select count(*) from miauboxd_private.miauyomi_chapter_reads where user_id="+literal(owner))=='1'
    # Empty first catalog permanently consumes the one-time status intent;
    # a later catalog with reads must not promote it.
    empty_req=request('c'*64,{'kind':'custom','title':'Empty first catalog fixture'})
    empty_choice=prepare(yomi,empty_req)
    code,empty_link=commit(yomi,empty_req,empty_choice)
    assert code==200
    empty_rev,empty_doc=fetch(boxd)
    empty_row=next(e for e in empty_doc['library']['entries'] if e['id']==empty_link['record_id'])
    send_catalog(empty_link['link_id'],[])
    assert fetch(boxd)==(empty_rev,empty_doc)
    assert sql("select initial_status_pending from miauboxd_private.miauyomi_native_protection where user_id="+literal(owner)+" and record_id="+literal(empty_row['id']))=='f'
    send_catalog(empty_link['link_id'],[dict(items[0],chapter_key='e'*64)],previous_revision=1)
    assert fetch(boxd)==(empty_rev,empty_doc)

    # A retired original link can never hand its pending intent to a re-link.
    retire_req=request('b'*64,{'kind':'custom','title':'Retire before catalog fixture'})
    retire_choice=prepare(yomi,retire_req)
    code,retire_link=commit(yomi,retire_req,retire_choice)
    assert code==200
    retire_rev,retire_doc=fetch(boxd)
    assert call('POST',ROOT+'miauboxd_miauyomi_retire_link_v1',yomi,{'p_link_id':retire_link['link_id']})==(200,True)
    relink_req=request('b'*64,{'kind':'custom','title':'Retire before catalog fixture'})
    relink_choice=prepare(yomi,relink_req)
    assert relink_choice['existing']
    code,relinked=commit(yomi,relink_req,relink_choice)
    assert code==200 and relinked['link_id']!=retire_link['link_id']
    assert relinked['record_id']==retire_link['record_id']
    send_catalog(relinked['link_id'],[dict(items[0],chapter_key='b'*64)])
    assert fetch(boxd)==(retire_rev,retire_doc)
    # Retired link yields changed projection digest (or an explicit unavailable
    # result), not reusable pagination with the old active-link fence.
    assert call('POST',ROOT+'miauboxd_miauyomi_retire_link_v1',yomi,{'p_link_id':linked['link_id']})==(200,True)
    assert call('POST',chapters_v2,boxd,dict(args,p_offset=13,p_limit=13,
        p_expected_revision=1,p_expected_progress_digest=digest))[0]==409
    code,retired=call('POST',chapters_v2,boxd,args)
    assert code==200 and retired['link_active'] is False
    assert retired['progress']['total_chapters']==51 and retired['progress']['read_chapters']==45
    assert sql("select count(*) from miauboxd_private.miauyomi_chapter_reads where user_id="+literal(owner))=='1'
    print('Native logical chapters proof: 91 raw/51 logical, read ANY, editions/extras/unknown distinct, pagination and retirement fence')
    print('Native cover/status proof: exact public poster, one-time untouched promotion, manual status preserved')



def verify_existing_western_comics():
    """Exact private matches, native reuse and no reclassification of stored data."""
    owner=base.owner(4)
    sql("insert into auth.users(id) values("+literal(owner)+"); "
        "insert into auth.sessions(id,oauth_client_id,user_id,not_after) values"
        "("+literal(base.session(41))+","+literal(base.client(1))+","+literal(owner)+",now()+interval '1 hour'),"
        "("+literal(base.session(42))+","+literal(base.client(2))+","+literal(owner)+",now()+interval '1 hour'); "
        "insert into auth.oauth_consents(client_id,user_id,revoked_at) values"
        "("+literal(base.client(1))+","+literal(owner)+",null),"
        "("+literal(base.client(2))+","+literal(owner)+",null)")
    yomi,boxd=jwt(4,1,41),jwt(4,2,42)
    hq={'id':'openlibrary:western-fixture','incarnation_id':'40000000-0000-4000-8000-000000000001',
        'kind':'book','title':'Synthetic western comic','bookAuthor':'Synthetic Author',
        'platforms':[],'genres':['Graphic novels','Comics & Graphic Novels'],
        'externalIds':[],'bookFanfic':False,'status':'planned','progress':0,'total':0,
        'poster':'https://example.invalid/cover.jpg','rating':0,'history':[]}
    criticism=dict(hq,id='openlibrary:criticism-fixture',
        incarnation_id='40000000-0000-4000-8000-000000000002',
        genres=['Graphic novels / History and criticism'])
    doc={'library':{'format':'miauboxd-library','version':1,'exportedAt':'2026-12-30T00:00:00Z',
        'entries':[hq,criticism]},'preferences':{}}
    assert upload(boxd,None,doc)[0]==200
    rev,before=fetch(boxd)
    assert sql("select miauboxd_private.monitor_comic_format("+literal(json.dumps(hq))+"::jsonb)")=='t'
    assert sql("select miauboxd_private.monitor_comic_format("+literal(json.dumps(criticism))+"::jsonb)")=='f'
    for role in ('anon','authenticated','service_role'):
        assert sql("select has_function_privilege("+literal(role)+
            ",'miauboxd_private.monitor_comic_format(jsonb)','execute')")=='f'
    req=request('8'*64,{'kind':'custom','title':hq['title']})
    code,result=call('POST',PREP,yomi,req)
    assert code==200 and result['state']=='account_consent_required',(code,result)
    req['p_enable_account_consent']=True
    choice=prepare(yomi,req)
    assert choice['existing'],choice
    assert fetch(boxd)==(rev,before) # prepare is read-only for the library
    assert commit(jwt(2,1,4),req,choice)[0]==409
    code,linked=commit(yomi,req,choice)
    assert code==200 and linked['record_id']==hq['id'],(code,linked)
    assert fetch(boxd)[1]==before # no append and no identity/attachment-key change
    writer.receipt.reset_quota()
    code,rows=call('POST',writer.receipt.MATCH,yomi,
        {'p_work_key':'7'*64,'p_title':hq['title']})
    assert code==200 and len(rows)==1 and rows[0]['record_id']==hq['id'],(code,rows)
    assert rows[0]['selection_receipt']
    code,rows=call('POST',writer.receipt.MATCH,jwt(2,1,4),
        {'p_work_key':'7'*64,'p_title':hq['title']})
    assert code==200 and rows==[],(code,rows)
    assert sql("select count(*) from "+writer.G+" where user_id="+literal(owner)+
        " and record_id="+literal(hq['id'])+" and generation=1")=='1'


def verify():
    yomi, boxd = jwt(2,1,4), jwt(2,2,6)
    other_yomi, other_boxd = jwt(1,1,1), jwt(1,2,2)
    until = time.monotonic()+35
    while True:
        try:
            initial = call('POST', VERIFY, yomi, {})
            if initial[0] != 503: break
        except (OSError,http.client.HTTPException):
            pass
        assert time.monotonic()<until
        time.sleep(.5)
    assert initial[0] == 409, initial
    verify_service_guard_regression()
    sql(f'update {GEN} set enabled=true; update {NATIVE} set enabled=true')
    assert call('POST',VERIFY,yomi,{}) == (200,True)
    base.denied(call('POST',VERIFY,boxd,{}))
    base.denied(call('POST',VERIFY,jwt(2,1,1),{}))
    # A permitted legacy DELETE (no protected native rows yet) also fences
    # an unused add receipt across delete/recreate ABA of parent revision 1.
    legacy_rev,legacy_doc=fetch(other_boxd)
    legacy_req=request('a'*64,{'kind':'custom','title':'Stale legacy receipt'})
    status,legacy_state=call('POST',PREP,other_yomi,legacy_req)
    assert status==200
    if legacy_state['state']=='account_consent_required':
        legacy_req['p_enable_account_consent']=True
    legacy_choice=prepare(other_yomi,legacy_req)
    legacy_path='/miau_backups?user_id=eq.'+base.owner(1)+'&app_id=eq.miauboxd'
    assert call('DELETE',legacy_path,other_boxd)[0] in (200,204)
    assert upload(other_boxd,None,legacy_doc)[0]==200
    recreated_legacy_rev,_=fetch(other_boxd)
    assert recreated_legacy_rev==legacy_rev==1
    assert commit(other_yomi,legacy_req,legacy_choice)[0]==409
    # Existing empty absent parent, no app switch and no pre-existing Boxd record.
    owner=base.owner(2)
    sql("delete from public.miau_backups where user_id="+literal(owner)+" and app_id='miauboxd'")
    sql("update miauboxd_private.miauyomi_match_consent set enabled=false where user_id="+literal(owner))
    sql("update miauboxd_private.miauyomi_progress_consent set enabled=false where user_id="+literal(owner))
    initial_consent=account_consent(owner)
    assert all(c is None or c[1] is False for c in initial_consent),initial_consent
    req=request('1'*64,{'kind':'custom','title':'Baby Dragon to the Duke’s Rescue',
      'author':'Autor','artist':'Artista','synopsis':'Exemplo','genres':['Drama']})
    code,body=call('POST',PREP,yomi,req)
    assert code==200 and body=={'state':'account_consent_required','candidates':[]},(code,body)
    req['p_enable_account_consent']=True
    choice=prepare(yomi,req)
    assert not choice['existing']
    assert sql("select count(*) from public.miau_backups where user_id="+literal(owner)+" and app_id='miauboxd'")=='0'
    assert account_consent(owner)==initial_consent  # prepare is not an opt-in
    assert commit(other_yomi,req,choice)[0]==409
    denied=dict(req,p_enable_account_consent=False)
    assert commit(yomi,denied,choice)[0]==409
    assert account_consent(owner)==initial_consent  # rejected commit changes nothing
    code,result=commit(yomi,req,choice)
    assert code==200 and result['state']=='linked',(code,result)
    committed_consent=account_consent(owner)
    assert all(c is not None and c[1] is True for c in committed_consent),committed_consent
    assert commit(yomi,req,choice)==(200,result)
    assert account_consent(owner)==committed_consent  # exact replay doesn't regrant
    assert call('POST',READ,yomi,{'p_link_id':result['link_id']})[0]==200
    rev,doc=fetch(boxd)
    assert doc['library']['format']=='miauboxd-library' and doc['library']['version']==1
    assert doc['preferences']=={}
    rows=doc['library']['entries']
    assert len(rows)==1 and rows[0]['id']==result['record_id'] and rows[0]['title']==choice['title']
    row=rows[0]
    assert row['incarnation_id'] and row['progress']==0 and row['history']==[]
    assert row['externalIds']==[] and row['sourceUrl']=='' and row['poster']==''
    assert sql("select generation from "+writer.G+" where user_id="+literal(owner)+" and record_id="+literal(row['id']))=='1'
    # Cloud delete/re-adopt can reuse revision 1 and the original local
    # incarnation. Neither old add nor old removal receipt may survive
    # this parent lifetime boundary. A fresh link and later removal work.
    stale_add=request('9'*64,{'kind':'custom','title':'Stale add ABA'})
    stale_choice=prepare(yomi,stale_add)
    assert account_consent(owner)==committed_consent
    redundant=dict(stale_add,p_request_id=str(uuid.uuid4()),p_enable_account_consent=True)
    assert call('POST',PREP,yomi,redundant)[0]==400
    assert account_consent(owner)==committed_consent
    exact=[{'record_id':row['id'],'incarnation_id':row['incarnation_id']}]
    code,stale_remove=call('POST',REMOVE_PREP,boxd,{'p_expected_revision':rev,'p_records':exact},books_client=True)
    assert code==200
    assert call('POST',DELETE61,boxd,{'p_expected_revision':rev,'p_confirm':True},books_client=True)==(200,True)
    code,restart=call('POST',ADOPT_PREP,boxd,{'p_expected_revision':None,'p_records':exact,'p_confirm':True},books_client=True)
    assert code==200
    assert call('POST',UPLOAD62,boxd,{'snapshot':doc,'expected_revision':None,'p_adoption_receipt':restart},books_client=True)[0]==200
    rev,recovered=fetch(boxd)
    assert rev==1 and recovered==doc
    assert commit(yomi,stale_add,stale_choice)[0]==409
    omitted_aba=copy.deepcopy(doc)
    omitted_aba['library']['entries']=[]
    assert call('POST',UPLOAD61,boxd,{'snapshot':omitted_aba,'expected_revision':rev,'p_removal_receipt':stale_remove},books_client=True)[0]==409
    assert fetch(boxd)==(rev,doc)
    assert call('POST',READ,yomi,{'p_link_id':result['link_id']})[0]==409
    fresh=request('1'*64,{'kind':'custom','title':row['title']})
    fresh_choice=prepare(yomi,fresh)
    assert fresh_choice['existing']
    code,fresh_result=commit(yomi,fresh,fresh_choice)
    assert code==200 and fresh_result['record_id']==row['id'] and fresh_result['link_id']!=result['link_id']
    result=fresh_result
    # Public result is not accepted from Kotlin unless server verified cache.
    cat=request('2'*64,{'kind':'catalog','provider':'anilist','id':'123'})
    assert call('POST',PREP,yomi,cat)[1]=={'state':'unavailable','candidates':[]}
    # Direct callers cannot use the custom-only flag to bypass catalog matching.
    malicious=dict(cat,p_confirm_distinct=True)
    assert call('POST',PREP,yomi,malicious)[0]==400
    meta={'provider':'anilist','id':'123','title':'Verified fictional comic',
          'author':'Public author','artist':'','synopsis':'','genres':['Drama']}
    sql("insert into public.miauyomi_verified_manga_cache values('anilist','123',"+
        literal(json.dumps(meta))+"::jsonb,now()+interval '10 minutes')")
    assert call('POST',PREP,yomi,malicious)[0]==400  # even with fresh verified metadata
    cand=prepare(yomi,cat)
    cat_result=commit(yomi,cat,cand)
    assert cat_result[0]==200,cat_result
    rev2,doc2=fetch(boxd)
    assert rev2==rev+1 and doc2['library']['entries'][0]==row
    assert doc2['library']['entries'][1]['externalIds']==['anilist:manga:123']
    # Reusing existing public row must not append another.
    again=request('3'*64,{'kind':'catalog','provider':'anilist','id':'123'})
    found=prepare(yomi,again)
    assert found['existing']
    assert commit(yomi,again,found)[0]==200
    assert fetch(boxd)==(rev2,doc2)
    # Parent mutation and stale/omitting uploads cannot silently alter order.
    before=fetch(boxd)
    path='/miau_backups?user_id=eq.'+owner+'&app_id=eq.miauboxd'
    parent_payload=copy.deepcopy(doc2)
    parent_payload['library']['entries']=[{'id':'legacy-dml','kind':'film','title':'Synthetic legacy row'}]
    assert call('PATCH',path,boxd,{'payload':parent_payload})[0] not in (200,201,204)
    connection=http.client.HTTPConnection('127.0.0.1',3000,timeout=10)
    try:
        connection.request('POST','/miau_backups?on_conflict=user_id,app_id',
            body=json.dumps({'user_id':owner,'app_id':'miauboxd','payload':parent_payload}),
            headers={'Authorization':'Bearer '+boxd,'Content-Type':'application/json',
                     'Prefer':'resolution=merge-duplicates,return=representation'})
        response=connection.getresponse()
        assert response.status not in (200,201,204)
        response.read()
    finally:
        connection.close()
    assert call('DELETE',path,boxd)[0] not in (200,201,204)
    omitted=copy.deepcopy(doc2)
    omitted['library']['entries']=omitted['library']['entries'][1:]
    assert upload(boxd,rev2,omitted)[0]==409
    assert fetch(boxd)==before
    # Explicit record-specific removal consumed atomically with v61 writer.
    code,receipt=call('POST',REMOVE_PREP,boxd,{'p_expected_revision':rev2,
       'p_records':[{'record_id':row['id'],'incarnation_id':row['incarnation_id']}]},books_client=True)
    assert code==200 and isinstance(receipt,str),(code,receipt)
    p={'snapshot':omitted,'expected_revision':rev2,'p_removal_receipt':receipt}
    assert call('POST',UPLOAD61,other_boxd,p,books_client=True)[0]==409
    assert call('POST',UPLOAD61,boxd,p,books_client=True)[0]==200
    rev3,doc3=fetch(boxd)
    assert rev3==rev2+1 and len(doc3['library']['entries'])==1
    assert call('POST',READ,yomi,{'p_link_id':result['link_id']})[0]==409
    assert upload(boxd,rev3,doc2)[0]==409
    assert fetch(boxd)==(rev3,doc3)
    # Direct malformed sidecar positions must roll back even on a raw writer.
    try:
        sql("update miauboxd_private.backup_books set entries=jsonb_set(entries,'{0,position}','99999') where user_id="+literal(owner))
        raise AssertionError('invalid sidecar positions accepted')
    except subprocess.CalledProcessError:
        pass
    assert fetch(boxd)==(rev3,doc3)
    # Concurrent prepare vs commit CAS and account revocation.
    a=request('4'*64,{'kind':'custom','title':'Distinct A'})
    b=request('5'*64,{'kind':'custom','title':'Distinct B'})
    ac=prepare(yomi,a); bc=prepare(yomi,b)
    with ThreadPoolExecutor(max_workers=2) as pool:
        results=[pool.submit(commit,yomi,a,ac),pool.submit(commit,yomi,b,bc)]
        statuses=sorted(f.result()[0] for f in results)
    assert statuses==[200,409],statuses
    revoke=request('6'*64,{'kind':'custom','title':'Revocation fixture'})
    rc=prepare(yomi,revoke)
    assert call('POST',ROOT+'miauboxd_miauyomi_progress_consent_v1',boxd,{'p_enabled':False})==(200,False)
    assert commit(yomi,revoke,rc)[0]==409
    # Re-enable account consent and explicitly link the selected catalog
    # record before cloud-only deletion. The old link is provably active now.
    assert call('POST',ROOT+'miauboxd_miauyomi_progress_consent_v1',boxd,{'p_enabled':True})==(200,True)
    linked=request('7'*64,{'kind':'catalog','provider':'anilist','id':'123'})
    nc=prepare(yomi,linked)
    code,last_link=commit(yomi,linked,nc)
    assert code==200 and call('POST',READ,yomi,{'p_link_id':last_link['link_id']})[0]==200
    # Six exact-title custom records, no first-five disclosure. Exact edition
    # qualifier returns one; matching a partial qualifier returns none.
    rev4,retained=fetch(boxd)
    duplicates=[]
    for index in range(6):
        clone=copy.deepcopy(row)
        clone.update(id='custom:'+str(uuid.uuid4()),incarnation_id=str(uuid.uuid4()),
            title='Ambiguous synthetic title',bookPublisher=f'Publisher {index}',bookLanguage='pt',releaseYear='2020')
        duplicates.append(clone)
    retained['library']['entries'].extend(duplicates)
    assert upload(boxd,rev4,retained)[0]==200
    ambiguity=request('8'*64,{'kind':'custom','title':'Ambiguous synthetic title'})
    assert call('POST',PREP,yomi,ambiguity)==(200,{'state':'unavailable','reason':'refine_exact_edition','candidates':[]})
    ambiguity['p_selection']['edition_qualifier']='Publisher 2 · pt · 2020'
    assert prepare(yomi,ambiguity)['existing']
    # Cloud-only delete doesn't mutate the retained local snapshot. A later
    # explicit re-adoption preserves IDs/incarnation/history, but advances
    # cloud lineage and generation; prior link cannot be restored.
    rev4,retained=fetch(boxd)
    generations=sql("select generation from "+writer.G+" where user_id="+literal(owner)+" and record_id="+literal(last_link['record_id']))
    generation_before=int(generations)
    assert call('POST',DELETE61,boxd,{'p_expected_revision':rev4,'p_confirm':True},books_client=True)==(200,True)
    assert call('POST',FETCH,boxd,{},books_client=True)==(200,[])
    assert upload(boxd,None,retained)[0]==409
    retained_native=[{'record_id':e['id'],'incarnation_id':e['incarnation_id']}
        for e in retained['library']['entries'] if e['id'].startswith('miauyomi-native:')]
    adopt={'p_expected_revision':None,'p_records':retained_native,'p_confirm':True}
    assert call('POST',ADOPT_PREP,other_boxd,adopt,books_client=True)[0]==409
    removed={'p_expected_revision':None,'p_records':[{'record_id':row['id'],'incarnation_id':row['incarnation_id']}],'p_confirm':True}
    assert call('POST',ADOPT_PREP,boxd,removed,books_client=True)[0]==409
    code,adopt_receipt=call('POST',ADOPT_PREP,boxd,adopt,books_client=True)
    assert code==200 and isinstance(adopt_receipt,str),(code,adopt_receipt)
    body={'snapshot':retained,'expected_revision':None,'p_adoption_receipt':adopt_receipt}
    assert call('POST',UPLOAD62,other_boxd,body,books_client=True)[0]==409
    assert call('POST',UPLOAD62,boxd,body,books_client=True)[0]==200
    rev_new,recovered=fetch(boxd)
    assert rev_new==1 and recovered==retained
    assert int(sql("select generation from "+writer.G+" where user_id="+literal(owner)+" and record_id="+literal(last_link['record_id'])))>generation_before
    assert sql("select lineage_epoch from miauboxd_private.miauyomi_native_protection where user_id="+literal(owner)+" and record_id="+literal(last_link['record_id']))=='2'
    assert call('POST',READ,yomi,{'p_link_id':last_link['link_id']})[0]==409
    assert call('POST',UPLOAD62,boxd,body,books_client=True)[0]==409
    verify_native_cover_and_initial_status()
    verify_existing_western_comics()
    sql(f'update {NATIVE} set enabled=false; update {GEN} set enabled=false')
    print('native add loopback proof: bootstrap, cache, replay, CAS, owner, explicit removal')

if __name__ == '__main__':
    writer.install_writer()
    # Match the hosted service role's BYPASSRLS only in this disposable PG17
    # fixture; use the actual versioned reserve function/table, no fake RPC.
    sql('alter role service_role bypassrls')
    subprocess.run(['psql','-X','-v','ON_ERROR_STOP=1','-f',
        str(HERE.parents[1]/'supabase/sql/batch_54_catalog_proxy.sql')],
        check=True,timeout=30)
    for name in ('native_add_candidate.sql','native_add_removal_candidate.sql','native_add_adoption_candidate.sql'):
        subprocess.run(['psql','-X','-v','ON_ERROR_STOP=1',
            '-c','set role fixture_host_postgres','-f',str(HERE / name)],check=True,timeout=30)
    subprocess.run(['psql','-X','-v','ON_ERROR_STOP=1',
        '-c','set role fixture_host_postgres','-f',str(HERE/'batch59_existing_comic_format.sql')],
        check=True,timeout=30)
    base.verify=verify
    base.main()
