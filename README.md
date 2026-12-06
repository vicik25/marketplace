# LapakKita — Backend

Marketplace kuliner lokal untuk UMKM (Techcomfest 2027). Repo ini berisi **backend Supabase**
(SQL + fungsi klien JavaScript). Folder `frontend/` masih kosong.

Backend ini sudah disesuaikan dengan **Rancangan-revisi.docx**: pembayaran manual (tunai, QRIS,
transfer) yang dikonfirmasi toko, nomor antrean harian, pesan cepat ke pelanggan, dan notifikasi.

## Struktur folder

```
backend/
├── supabase/                    ← jalankan berurutan di SQL Editor Supabase
│   ├── 01 – 06                  ASLI (tidak diubah): ekstensi, 16 tabel, fungsi, RLS, storage, data dummy
│   ├── 07_payment_schema.sql    REVISI: kolom/tabel baru (struktur saja)
│   ├── 08_payment_functions.sql REVISI: checkout, unggah bukti, konfirmasi, tolak bukti
│   ├── 09_order_status_rules.sql REVISI: aturan status yang bergantung pada pembayaran
│   ├── 10_notifications.sql     REVISI: pencatatan notifikasi + pesan cepat
│   ├── 11_payment_storage.sql   REVISI: bucket privat bukti bayar
│   ├── 12_review_fixes.sql      PERBAIKAN dari review (bukan dari rancangan; bisa dilepas)
│   └── 13_seed_payment.sql      DATA DUMMY pembayaran
├── api.js                       pintu masuk tunggal (hanya meneruskan ke folder api/)
├── api/                         fungsi klien, dipecah per area tanggung jawab
│   ├── helpers.js               utilitas murni (nomor WA, jam buka)
│   ├── auth.js                  daftar, masuk, sesi, profil
│   ├── marketplace.js           foodcourt, daftar toko, halaman toko
│   ├── orders.js                checkout, riwayat, ulasan
│   ├── payments.js              QRIS/transfer: info toko, bukti, konfirmasi, tolak
│   ├── owner.js                 PIN, produk+HPP, POS, papan pesanan, pesan cepat
│   ├── media.js                 unggah gambar publik (logo, banner, produk, QRIS)
│   ├── reports.js               laporan dan biaya
│   └── notifications.js         notifikasi dan Realtime
├── supabaseClient.js · config.example.js
└── tests/                       lihat tests/README.md
frontend/                        kosong (belum dikerjakan)
```

Prinsip pemisahan: **file 01–06 tidak disentuh**. Setiap perubahan ada di file baru bernomor lanjutan,
satu topik per file, dengan kepala file yang menyebut bagian rancangan yang dilayani. Fungsi lama yang
diubah (`create_order`, `update_order_status`, `mark_cash_payment_paid`) ditulis ulang utuh di file
barunya, dan setiap baris yang berbeda dari aslinya diberi tanda `[REVISI-08]` atau `[REVISI-09]`.

## Cara menjalankan

1. Buat proyek Supabase. Di **Authentication → Providers → Email**, matikan **Confirm email**
   (login memakai email semu `62xxx@lapakkita.app` tanpa OTP).
2. Buka SQL Editor, jalankan `01` sampai `13` **berurutan**. File 07–13 aman dijalankan ulang.
3. Salin `backend/config.example.js` menjadi `backend/config.js`, isi `url` dan `anonKey`.
4. Akun dummy: sandi `password123`, PIN kasir `1234` (1 admin, 3 pemilik, 2 pelanggan).

## Peta: bagian rancangan → file → fungsi

| Bagian rancangan | Yang berubah | SQL | Fungsi klien (`api/`) |
|---|---|---|---|
| 2 · Metode pembayaran toko | Toko aktifkan tunai/QRIS/transfer sendiri; default hanya tunai | 07 (`stores.metode_bayar_aktif`) | `saveStorePaymentSettings` |
| 2, 5.1 · QRIS dan rekening toko | Tabel baru, hanya pemilik + pelanggan yang punya pesanan di toko itu | 07 (`store_payment_info`) | `getStorePaymentInfo`, `uploadStoreQris` |
| 4.7 · Checkout | Pilih metode, nomor antrean harian | 08 `create_order`, `next_queue_number` | `createOrder` |
| 4.8 · Riwayat | Unggah bukti; lihat alasan bukti ditolak | 08 `submit_payment_proof`, 11 | `uploadPaymentProof`, `fetchMyOrders` |
| 4.11 · Pesanan masuk | Lihat bukti, Konfirmasi lunas, Tolak bukti | 08 `confirm_payment`, `reject_payment_proof`, 11 | `getPaymentProofUrl`, `confirmPayment`, `rejectPaymentProof` |
| 4.11 · Hubungi pelanggan | Pesan cepat 1 pesanan atau semua aktif | 10 `send_quick_message` | `sendQuickMessage` |
| 5.3 · Ubah status | QRIS/transfer baru bisa "Mulai proses" setelah lunas | 09 `update_order_status` | `updateOrderStatus` |
| 5.3, 4.11 · Notifikasi | Dicatat otomatis oleh database | 10 `notify_on_order_change` | `fetchNotifications`, `subscribeNotifications` |
| 5.2 · Storage | Bucket privat bukti bayar | 11 | — |
| 5.1 · Status bayar | Tambah `waiting_confirmation` | 07 | — |

**Siapa boleh memanggil apa** (semua dicek di dalam fungsi, bukan hanya di tampilan):

| Fungsi | Pelanggan | Pemilik/kasir toko itu | Admin |
|---|:-:|:-:|:-:|
| `create_order`, `submit_payment_proof` | ✔ (pesanannya sendiri) | – | – |
| `confirm_payment`, `reject_payment_proof`, `send_quick_message` | – | ✔ | – |
| `update_order_status` | batalkan, hanya saat status *placed* | ✔ | – |
| `notify_user`, `next_queue_number` | tidak bisa dipanggil klien | tidak bisa | tidak bisa |

## Keputusan yang saya ambil — tolong dicek tim

1. **Bukti ditolak → status kembali `unpaid`, bukan `failed`.** Rancangan tidak konsisten: 5.1 menulis
   `failed (bukti ditolak)`, sedangkan 5.3 menulis "kembali unpaid disertai alasan dan pelanggan bisa
   mengunggah ulang". Saya ikuti 5.3 karena itu yang memungkinkan unggah ulang. Nilai `failed` tetap
   diizinkan tetapi tidak dipakai. *Sebaiknya samakan teks 5.1 di dokumen.*
2. **"Selesai" ditolak bila belum lunas** (09, ditandai di dalam fungsi). Ini tambahan dari review:
   `get_report` hanya menghitung pesanan `completed` + `paid`, jadi pesanan yang diselesaikan sebelum
   dilunasi akan hilang dari laporan. Hapus satu blok `IF` di 09 bila tim memilih aturan lain.
3. **Pemilik boleh membatalkan pesanan yang sudah diterima tetapi belum dibayar** (09 butir c).
   Ini menjalankan kalimat rancangan 5.5 "sementara pemilik bisa membatalkan secara manual". Pesanan yang
   sudah lunas tidak bisa dibatalkan lewat jalur ini.
4. **Notifikasi dicatat oleh trigger database**, bukan oleh Edge Function (rancangan 5.3 menyebut Edge
   Function). Alasannya satu tempat untuk semua aturan, dan riwayat dalam aplikasi pasti sama dengan
   push. Edge Function nanti cukup membaca baris baru di `notifications` lalu mengirim FCM.
5. **Bukti bayar disimpan sebagai path**, bukan URL, karena bucket privat. Dibaca lewat
   `getPaymentProofUrl` (tautan sementara 5 menit).
6. **Nomor antrean hanya untuk pesanan online.** Pesanan POS tidak punya nomor antrean (kosong).
7. Flag lama `metode_aktif.bayar_kasir` tidak dipakai lagi; sumber kebenaran metode bayar adalah
   `stores.metode_bayar_aktif`. Toko lama otomatis mewarisi nilainya.

## Belum dikerjakan / sengaja tidak diubah

- **Edge Function FCM** (kirim push) — belum ada. Database sudah menyiapkan isinya.
- **Batas waktu bayar** — belum diputuskan tim (rancangan 5.5), jadi belum ada pembatalan otomatis.
  Status `expired` sudah diizinkan untuk dipakai nanti.
- **Frontend** — kosong, tidak disentuh.
- `handle_payment_gateway_webhook` (03) dibiarkan: gateway ditunda ke pengembangan lanjutan.
- **Temuan review yang belum diperbaiki**, silakan putuskan: (a) PIN 4 digit tidak dibatasi jumlah
  percobaan; (b) pemilik toko bisa mengisi `venue_id` foodcourt mana pun tanpa persetujuan admin;
  (c) booking meja tidak pernah ditandai `completed`/`expired` (meja tetap terlepas sendiri lewat
  rentang waktu, jadi tidak berdampak ke pemesanan).
- Gambar pada rancangan sudah diperbarui, tetapi **skema ERD** di dokumen perlu dicek ulang
  terhadap kolom di 07.

## Pengujian

`bash backend/tests/run_sql_tests.sh` dan `bash backend/tests/js/run.sh`. Detail dan batasannya
ada di `backend/tests/README.md`.
