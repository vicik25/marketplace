#!/bin/bash
# Menjalankan uji API dengan Supabase TIRUAN (supabaseClient.js asli memuat CDN, tidak bisa jalan di Node).
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
TMP="$(mktemp -d)"
cp -r "$DIR/../../api" "$DIR/../../api.js" "$TMP/"
cp "$DIR/supabaseClient.mock.js" "$TMP/supabaseClient.js"
cp "$DIR/api.test.mjs" "$TMP/"
echo '{"type":"module"}' > "$TMP/package.json"
node "$TMP/api.test.mjs"
rm -rf "$TMP"
