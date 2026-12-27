# CampusMate 🎓

Aplikasi manajemen akademik untuk mahasiswa: kelola mata kuliah, jadwal, tugas,
catatan, dan kalender dalam satu tempat — dengan bantuan AI untuk mengisi data
secara otomatis dari foto KRS maupun chat dosen.

Dibangun dengan **Flutter** + **Supabase** + **Gemini AI**.

## ✨ Fitur

| Fitur | Deskripsi |
|---|---|
| 🔐 **Autentikasi** | Daftar/masuk dengan email atau Google, reset password, sesi persisten |
| 📚 **Mata Kuliah** | CRUD mata kuliah (kode, SKS, dosen, warna) |
| 📸 **Impor KRS dari Foto** | Foto tabel KRS → AI mengisi mata kuliah + jadwal otomatis, dengan layar tinjauan & deteksi duplikat |
| 🗓️ **Jadwal Kuliah** | Jadwal mingguan per hari, deteksi bentrok, pengingat 30 menit sebelum kelas |
| ✅ **Tugas** | Deadline, prioritas, checklist sub-tugas (progres otomatis), filter & urutkan, pengingat H-3/H-1, hapus dengan undo |
| ✨ **Tangkap Cerdas** | Tempel chat WA dosen atau screenshot → AI menyimpulkan tugas & event, tinggal konfirmasi |
| 📝 **Catatan** | Editor rich text (Quill), terkait mata kuliah, pencarian full-text |
| 📅 **Kalender** | Kalender bulanan dengan penanda deadline tugas + event kustom, ekspor bulan yang ditampilkan sebagai berkas .ics |
| 🏠 **Dashboard** | Jadwal hari ini, deadline terdekat, event mendatang, statistik progres tugas |
| 🌙 **Mode Gelap** | Tema Material 3 terang/gelap, tersimpan antar sesi |

## Coba impor KRS

Unduh foto KRS sintetis [jelas](test/fixtures/krs/jelas.jpg),
[miring](test/fixtures/krs/miring.jpg), atau [buram](test/fixtures/krs/buram.jpg),
lalu pilih dari galeri lewat **Impor KRS dari Foto** di CampusMate.

| Kode | Mata kuliah | SKS | Hari | Jam | Ruang |
| --- | --- | --- | --- | --- | --- |
| IF101 | Dasar Pemrograman | 3 | Senin | 08.00–10.30 | Lab A |
| IF102 | Basis Data | 3 | Selasa | 10.00–12.30 | Ruang 203 |
| IF103 | Jaringan Komputer | 2 | Kamis | 13.00–14.40 | Lab B |

1. Di layar tinjauan, cocokkan nama, kode, hari, dan jam dengan tabel. Tekan
   **Koreksi** untuk membetulkan hasil atau menambah jadwal yang belum terbaca.
2. Centang mata kuliah yang ingin disimpan. Jika memilih mata kuliah yang sudah
   ada, CampusMate hanya menambahkan jadwal yang belum tersimpan.
3. Buka jadwal mingguan untuk memeriksa ketiga pertemuan. Jika tidak ada teks
   yang terbaca, ambil ulang foto dengan tabel yang tajam dan lurus.

<p>
  <img src="docs/krs-demo/01-tinjau.png" width="260" alt="Tinjauan tiga baris KRS dengan nama dan jadwal Basis Data salah pada hasil simulasi">
  <img src="docs/krs-demo/02-koreksi.png" width="260" alt="Form koreksi Basis Data dengan jadwal Selasa pukul 10:00 hingga 12:30">
</p>

Demo layar di atas menggunakan respons simulasi untuk memperlihatkan koreksi
sebelum menyimpan. Tes Flutter memakai tiga foto sintetis dan respons terkontrol.
Untuk mencoba pembacaan foto secara langsung, aktifkan Edge Function Gemini
sesuai petunjuk [menjalankan proyek](#-menjalankan-proyek).

## 🛠️ Teknologi

- **Flutter** (Dart 3, Material 3) — UI lintas platform
- **Riverpod 3** — state management (pola `Notifier` + state immutable)
- **go_router** — navigasi deklaratif
- **Supabase** — autentikasi, database Postgres (dengan RLS), storage avatar
- **Google Gemini** — pembacaan foto KRS & penyimpulan chat (model `gemini-flash-latest`), dipanggil
  lewat Supabase Edge Function sehingga API key tidak ikut di aplikasi
- **flutter_quill** — editor catatan rich text
- **flutter_local_notifications** — pengingat kelas & deadline
- **mocktail** — pengujian (254 tes unit/widget/alur)

## 📂 Struktur Proyek

Setiap fitur mengikuti clean architecture:

```
lib/
├── core/            # tema, router, konfigurasi env, klien AI & Supabase
├── features/
│   ├── auth/        # domain / data / presentation
│   ├── courses/     # termasuk impor KRS dari foto
│   ├── schedules/
│   ├── tasks/
│   ├── notes/
│   ├── calendar/
│   ├── dashboard/
│   └── smart_capture/  # tangkap cerdas (chat → tugas/event)
└── services/        # notifikasi, image picker
```

Dokumen perancangan ada di [docs/](docs/):
[SRS](docs/01_SRS.md) · [Rencana Implementasi](docs/02_IMPLEMENTATION_PLAN.md) ·
[Design System](docs/03_DESIGN_SYSTEM.md)

## 🚀 Menjalankan Proyek

### Prasyarat

- Flutter SDK (Dart ^3.11)
- Proyek [Supabase](https://supabase.com) (gratis)
- [Supabase CLI](https://supabase.com/docs/guides/local-development/cli/getting-started) dan API key
  [Google AI Studio](https://aistudio.google.com) (gratis), untuk fitur AI

### Langkah

1. **Clone & pasang dependensi**

   ```bash
   git clone https://github.com/Emil-02/Campus_Hub.git
   cd Campus_Hub
   flutter pub get
   ```

2. **Siapkan database** — jalankan berkas SQL di [supabase/migrations/](supabase/migrations/)
   secara berurutan lewat SQL Editor di dashboard Supabase.

3. **Buat file `.env`** di root proyek:

   ```env
   SUPABASE_URL=https://xxxx.supabase.co
   SUPABASE_ANON_KEY=kunci_anon_atau_publishable_anda
   ```

   > `.env` ikut terbungkus sebagai aset dan bisa dibaca siapa pun yang membongkar APK. Isi hanya
   > nilai yang memang boleh publik; jangan taruh key Gemini atau secret lain di sini. Build ulang
   > setelah mengubahnya.

4. **Aktifkan fitur AI** (impor KRS dan Tangkap Cerdas). Aplikasi memanggil Edge Function
   [`gemini`](supabase/functions/gemini/), yang menyimpan key Gemini di server, hanya melayani user
   yang sudah login, dan membatasi pemakaian per user per hari:

   ```bash
   supabase login
   supabase link --project-ref <project-ref>
   supabase secrets set GEMINI_API_KEY=kunci_gemini_anda
   supabase functions deploy gemini
   ```

   Opsional: `supabase secrets set AI_DAILY_LIMIT=50` (bawaan 50 permintaan per user per hari) dan
   `GEMINI_MODEL=gemini-flash-latest`. Batas harian memakai tabel `ai_usage` dari migrasi di langkah 2.

5. **Jalankan**

   ```bash
   flutter run
   ```

### Build Release (Android)

Siapkan keystore sendiri (tidak disertakan di repo):

```properties
# android/key.properties
storeFile=../keystore/nama-keystore.jks
storePassword=...
keyAlias=...
keyPassword=...
```

```bash
flutter build apk --release --split-per-abi
```

APK release memakai R8 minify + resource shrinking (arm64 ± 22 MB).

Untuk menerbitkan APK lewat GitHub Releases, tambahkan secret repositori berikut:

- `SUPABASE_URL` dan `SUPABASE_ANON_KEY` untuk backend aplikasi.
- `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, dan
  `ANDROID_KEY_PASSWORD` untuk penandatanganan Android.

Setelah semua secret tersedia, push tag `vX.Y.Z` yang sesuai dengan versi di `pubspec.yaml`
(tanpa nomor build). Workflow memverifikasi tanda tangan dan menerbitkan APK untuk
tiga ABI beserta `SHA256SUMS.txt`.

## 🧪 Pengujian

```bash
flutter analyze   # statis, tanpa temuan
flutter test      # unit, widget, dan alur (auth/tugas/jadwal/impor)

cd supabase/functions/gemini && deno test handler_test.ts   # Edge Function AI
```

Tes database (skema, RLS, dan kuota AI) ada di [supabase/tests/](supabase/tests/) dan berjalan
otomatis di GitHub Actions. Tes memakai akun sintetis yang dibuat di dalam transaksi dan
dihapus dengan rollback. Jalankan dari root repositori dengan Docker, Supabase CLI, dan `psql`:

```bash
supabase db start
supabase/tests/run-local.sh
```

## 📄 Lisensi

[MIT](LICENSE)

