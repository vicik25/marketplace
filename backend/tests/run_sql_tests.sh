#!/bin/bash
# Menguji SQL 01-13 pada PostgreSQL LOKAL dengan Supabase tiruan (skema auth/storage palsu).
# Ini BUKAN pengganti uji di proyek Supabase asli, tetapi menangkap kesalahan logika dan RLS.
# Pemakaian (butuh PostgreSQL terpasang dan hak superuser):  bash tests/run_sql_tests.sh
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
SQL="$DIR/../supabase"
DB=lapakkita_test
PSQL="psql -q -d $DB"

psql -q -d postgres -c "DROP DATABASE IF EXISTS $DB" -c "CREATE DATABASE $DB"
$PSQL -f "$DIR/sql/00_stub_supabase.sql" 2>&1 | grep -v "WARNING\|HINT\|already exists" || true
$PSQL -f "$DIR/sql/00_grants.sql"

for f in "$SQL"/[0-9][0-9]_*.sql; do
  echo "migrasi: $(basename "$f")"
  $PSQL -v ON_ERROR_STOP=1 -f "$f" 2>&1 | grep -v NOTICE || true
done

for t in "$DIR"/sql/0[1-9]_*.sql; do
  echo; echo "################ $(basename "$t")"
  $PSQL -f "$t" 2>&1 | grep -v "^$" | grep -v "set_config\|^-----\|^ *[0-9a-f-]\{36\} *$\|(1 row)\|CONTEXT"
done
echo; echo "Selesai. Baca hasilnya: baris ERROR di bawah judul '... harus error' memang disengaja."
