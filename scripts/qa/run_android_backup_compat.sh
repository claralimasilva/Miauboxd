#!/usr/bin/env bash
set -euo pipefail
root=$(pwd)
legacy="$RUNNER_TEMP/miau-legacy"
git worktree add --detach "$legacy" 49924c07b1d5867dc067ed1290c9700d6f81f2ec
for dir in "$root" "$legacy"; do
  mkdir -p "$dir/integration_test"
  cp "$root/scripts/qa/android_backup_compat.dart" "$dir/integration_test/android_backup_compat_test.dart"
  (
    cd "$dir"
    python3 - <<'PY'
from pathlib import Path
p=Path("pubspec.yaml")
s=p.read_text()
assert s.count("dev_dependencies:\n")==1
if "\n  integration_test:" not in s:
    p.write_text(s.replace("dev_dependencies:\n", "dev_dependencies:\n  integration_test:\n    sdk: flutter\n", 1))
PY
    flutter pub get
    bash scripts/bootstrap-android.sh
    python3 - <<'PY'
from pathlib import Path
d=Path("android/app/src/debug/AndroidManifest.xml")
d.write_text('''<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.INTERNET" />
    <application android:usesCleartextTraffic="true" />
</manifest>
''')
PY
  )
done

secret=synthetic-local-testing-key-only-never-production-482603800
docker run -d --name box-pg -e POSTGRES_PASSWORD=fixture-only \
  -p 127.0.0.1:15432:5432 postgres:16
for i in {1..30}; do
  docker exec box-pg pg_isready -h 127.0.0.1 -U postgres && break
  sleep 2
done
awk '/^begin;/{exit} !/^\\ir/' supabase/sql/tests/books_backup_compat_test.sql \
  | docker exec -i box-pg psql -v ON_ERROR_STOP=1 -U postgres
docker exec -i box-pg psql -v ON_ERROR_STOP=1 -U postgres \
  < supabase/sql/batch_60_books_backup_compat.sql
docker exec -i box-pg psql -v ON_ERROR_STOP=1 -U postgres <<'SQL'
delete from public.miau_backups where app_id='miauboxd';
create role authenticator noinherit login password 'authenticator-fixture';
grant anon, authenticated to authenticator;
SQL
docker run -d --name box-postgrest --network host \
  -e PGRST_DB_URI=postgres://authenticator:authenticator-fixture@127.0.0.1:15432/postgres \
  -e PGRST_DB_SCHEMAS=public -e PGRST_DB_ANON_ROLE=anon \
  -e PGRST_DB_PRE_REQUEST=miau_oauth_private.pre_request \
  -e PGRST_SERVER_HOST=127.0.0.1 -e PGRST_SERVER_PORT=13000 -e PGRST_ADMIN_SERVER_PORT=13001 \
  -e PGRST_JWT_SECRET="$secret" postgrest/postgrest:v12.2.12
for i in {1..30}; do
  if curl -fsS http://127.0.0.1:13001/ready >/dev/null; then break; fi
  sleep 2
done
curl -fsS http://127.0.0.1:13001/ready >/dev/null
adb reverse tcp:13000 tcp:13000

jwt=$(python3 - "$secret" <<'PY'
import base64, hashlib, hmac, json, sys, time
def encode(raw):
    return base64.urlsafe_b64encode(raw).rstrip(b"=")
def segment(data):
    return encode(json.dumps(data, separators=(",", ":")).encode())
unsigned=b".".join([segment({"alg":"HS256","typ":"JWT"}),
    segment({"role":"authenticated","sub":"cafe0000-0000-4000-8000-000000000001",
             "client_id":"fixture-allowed","exp":int(time.time())+7200})])
print((unsigned+b"."+encode(hmac.new(sys.argv[1].encode(), unsigned, hashlib.sha256).digest())).decode())
PY
)
echo "::add-mask::$jwt"
for stage in new-write old-sync new-read; do
  dir="$root"
  if [ "$stage" = old-sync ]; then dir="$legacy"; fi
  (
    cd "$dir"
    flutter test integration_test/android_backup_compat_test.dart -d emulator-5554 \
      --dart-define="COMPAT_STAGE=$stage" --dart-define="COMPAT_JWT=$jwt"
  )
done
