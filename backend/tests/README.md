# Pengujian

Dua jenis uji, keduanya lokal dan tanpa internet.

**SQL** — `bash tests/run_sql_tests.sh`
Menjalankan migrasi 01-13 pada PostgreSQL lokal dengan skema `auth` dan `storage` tiruan,
lalu memainkan skenario memakai role asli `anon` dan `authenticated` agar RLS ikut teruji.
Pada skenario, baris `ERROR` di bawah judul bertuliskan "harus error" adalah hasil yang benar.

**JavaScript** — `bash tests/js/run.sh`
Memuat semua modul `backend/api/` dengan Supabase tiruan: memastikan 36 fungsi lama
masih ada, fungsi baru ada, dan validasi sisi klien bekerja.

Batasan: ini bukan uji di Supabase sungguhan (Auth, Realtime, dan Storage asli tidak ikut).
Setelah migrasi dijalankan di proyek Supabase, ulangi alur utama sekali dari frontend.
