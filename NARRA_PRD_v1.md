# NARRA --- Product Requirements Document (PRD)

**Versi:** 1.0\
**Tanggal:** 23 Desember 2026\
**Platform target:** Android\
**Status:** Draft spesifikasi untuk MVP\
**Nama produk:** NARRA --- Immersive Ebook Reader\
**Tagline:** Every story has its own rhythm.

------------------------------------------------------------------------

## 1. Ringkasan Produk

NARRA adalah aplikasi pembaca ebook Android yang dapat mengimpor PDF
dari penyimpanan perangkat, mengekstrak teks, menampilkan konten dalam
antarmuka membaca yang nyaman, dan membacakannya menggunakan
Text-to-Speech (TTS).

Pembeda utama NARRA adalah **Adaptive Pacing**: sistem menyesuaikan
tempo, pitch (jika didukung mesin TTS), dan jeda pembacaan berdasarkan
suasana serta intensitas narasi. Tujuannya bukan menggantikan audiobook
profesional, melainkan membuat pengalaman membaca dan mendengarkan lebih
imersif.

NARRA dirancang sebagai aplikasi **local-first**. Pengguna tetap dapat
mengimpor dan membaca buku tanpa akun atau koneksi internet. Analisis AI
merupakan fitur tambahan dan tidak boleh menjadi ketergantungan untuk
fungsi dasar.

### 1.1 Masalah yang ingin diselesaikan

-   Pengguna memiliki ebook PDF tetapi ingin mendengarkannya tanpa
    membuat audiobook secara manual.
-   PDF reader standar tidak menyediakan pengalaman narasi yang dinamis.
-   TTS standar cenderung menggunakan tempo yang sama untuk seluruh
    teks.
-   Pengguna membutuhkan pengalaman membaca dan mendengarkan yang
    tersinkronisasi.

### 1.2 Nilai utama

1.  Mengubah teks PDF yang dapat diekstrak menjadi narasi suara.
2.  Menyinkronkan posisi pembacaan dengan teks di layar.
3.  Menyesuaikan tempo pembacaan berdasarkan konteks cerita.
4.  Menyimpan koleksi dan progres secara lokal.
5.  Memberi pengguna kendali untuk mengubah atau menonaktifkan
    penyesuaian otomatis.

------------------------------------------------------------------------

## 2. Tujuan dan Bukan Tujuan

### 2.1 Tujuan MVP

-   Aplikasi dapat berjalan di perangkat Android.
-   Pengguna dapat memilih dan mengimpor PDF dari penyimpanan lokal.
-   Aplikasi dapat mengekstrak dan menampilkan teks PDF yang didukung.
-   Aplikasi dapat membacakan teks menggunakan Android TTS.
-   Pengguna dapat play, pause, resume, dan berpindah paragraf.
-   Aplikasi menyimpan progres membaca.
-   Terdapat Adaptive Pacing versi rule-based yang dapat berjalan tanpa
    internet.
-   UI memiliki halaman Home, Library, Reader, Now Playing, dan
    Settings.

### 2.2 Bukan tujuan MVP

-   Menghasilkan audiobook dengan kualitas studio.
-   Meniru suara aktor, penulis, atau tokoh nyata.
-   Menghasilkan dialog multi-karakter dengan voice acting penuh.
-   Menjamin deteksi emosi atau suasana cerita selalu benar.
-   OCR sempurna untuk semua dokumen hasil scan.
-   Sinkronisasi cloud, akun pengguna, dan lintas perangkat.
-   Distribusi atau penjualan ebook.
-   Menghapus DRM atau melewati proteksi dokumen.
-   Mengunduh buku dari sumber tidak resmi.

------------------------------------------------------------------------

## 3. Target Pengguna dan Skenario

### 3.1 Target pengguna

Pembaca ebook yang memiliki file PDF sendiri dan ingin membaca atau
mendengarkan konten melalui perangkat Android.

### 3.2 Skenario utama

1.  Pengguna membuka NARRA.
2.  Pengguna menekan tombol Import PDF.
3.  Pengguna memilih PDF dari file picker Android.
4.  Aplikasi memeriksa apakah PDF memiliki teks yang dapat diekstrak.
5.  Aplikasi menyimpan metadata dan menampilkan buku di Library.
6.  Pengguna membuka buku dan memilih Read Along atau Listen.
7.  Pengguna menekan Play.
8.  TTS membacakan teks per paragraf atau per unit teks.
9.  Teks yang sedang dibacakan disorot dan tampilan mengikuti posisi
    pembacaan.
10. Adaptive Pacing menentukan profil tempo untuk unit teks berikutnya.
11. Progres disimpan secara berkala dan ketika pengguna keluar dari
    reader.

------------------------------------------------------------------------

## 4. Prinsip Produk

-   **Local-first:** fungsi inti tidak membutuhkan server.
-   **User control:** Adaptive Pacing dapat dimatikan dan kecepatan
    manual tetap tersedia.
-   **Transparent AI:** jika analisis AI digunakan, hasilnya adalah
    rekomendasi, bukan kebenaran mutlak.
-   **Graceful fallback:** jika analisis gagal, gunakan tempo default.
-   **Privacy by design:** file buku dan teksnya tidak dikirim ke
    layanan eksternal tanpa persetujuan pengguna.
-   **Incremental delivery:** implementasi dimulai dari PDF, TTS, dan
    penyimpanan lokal sebelum AI.

------------------------------------------------------------------------

## 5. Ruang Lingkup Fitur

Prioritas: - **P0:** wajib untuk MVP. - **P1:** penting, dikerjakan jika
P0 stabil. - **P2:** pengembangan setelah MVP.

### 5.1 Home

  -----------------------------------------------------------------------
  Fitur                   Prioritas               Deskripsi
  ----------------------- ----------------------- -----------------------
  Continue Reading        P0                      Menampilkan buku
                                                  terakhir dibuka dan
                                                  progresnya

  Recently Added          P0                      Menampilkan buku yang
                                                  baru diimpor

  Library shortcut        P0                      Navigasi menuju koleksi

  Empty state             P0                      Petunjuk ketika belum
                                                  ada buku
  -----------------------------------------------------------------------

### 5.2 Library

  -----------------------------------------------------------------------
  Fitur                   Prioritas               Deskripsi
  ----------------------- ----------------------- -----------------------
  Import PDF              P0                      Memilih PDF melalui
                                                  Android file picker

  Book list/grid          P0                      Menampilkan koleksi
                                                  buku

  Book details            P0                      Judul, penulis jika
                                                  tersedia, jumlah
                                                  halaman, progres

  Search library          P1                      Mencari berdasarkan
                                                  judul

  Remove from library     P0                      Menghapus entri buku
                                                  dari aplikasi

  Delete source file      P2                      Penghapusan file sumber
                                                  harus meminta
                                                  konfirmasi terpisah
  -----------------------------------------------------------------------

**Catatan:** Menghapus buku dari Library tidak otomatis menghapus file
asli. Perilaku ini harus dijelaskan di UI.

### 5.3 Reader

  -----------------------------------------------------------------------
  Fitur                   Prioritas               Deskripsi
  ----------------------- ----------------------- -----------------------
  Extracted text view     P0                      Menampilkan teks hasil
                                                  ekstraksi

  Chapter/section         P1                      Navigasi berdasarkan
  navigation                                      struktur yang
                                                  terdeteksi

  Paragraph navigation    P0                      Sebelumnya/berikutnya

  Text size               P1                      Mengubah ukuran huruf

  Theme                   P1                      Dark, light, sepia

  Reading progress        P0                      Menyimpan posisi
                                                  terakhir

  Text highlight          P1                      Menandai unit teks yang
                                                  sedang dibacakan

  Auto-scroll             P1                      Mengikuti teks yang
                                                  sedang dibacakan
  -----------------------------------------------------------------------

### 5.4 Narration / TTS

  -----------------------------------------------------------------------
  Fitur                   Prioritas               Deskripsi
  ----------------------- ----------------------- -----------------------
  Play                    P0                      Memulai pembacaan

  Pause/resume            P0                      Mengontrol pembacaan

  Stop                    P0                      Menghentikan sesi

  Previous/next paragraph P0                      Navigasi unit teks

  Speed control           P0                      Mengatur kecepatan
                                                  global

  Voice selection         P1                      Memilih voice yang
                                                  tersedia pada perangkat

  Pitch control           P1                      Jika didukung engine
                                                  TTS

  Background playback     P1                      Membaca saat layar
                                                  tidak aktif; perlu
                                                  pengujian Android

  Playback queue          P1                      Menjaga urutan unit
                                                  teks

  Audio focus handling    P2                      Menangani interupsi
                                                  audio sistem secara
                                                  lebih lengkap
  -----------------------------------------------------------------------

### 5.5 Adaptive Pacing

  Fitur                 Prioritas   Deskripsi
  --------------------- ----------- ----------------------------------------------
  Adaptive toggle       P0          Mengaktifkan/menonaktifkan tempo adaptif
  Rule-based profiles   P0          Aturan lokal untuk kategori narasi
  Intensity indicator   P1          Indikator kategori/intensitas saat ini
  AI story analysis     P2          Analisis konteks menggunakan Gemini
  User override         P1          Pengguna dapat mengubah tempo rekomendasi
  Analysis cache        P2          Menyimpan hasil analisis agar tidak berulang

### 5.6 Settings

-   Default narration speed.
-   Adaptive Pacing on/off.
-   Default voice dari daftar voice perangkat.
-   Pitch jika didukung.
-   Preferensi tema dan ukuran teks.
-   Opsi menghapus cache analisis.
-   Informasi privasi dan pemrosesan teks.

------------------------------------------------------------------------

## 6. Adaptive Pacing --- Spesifikasi Perilaku

### 6.1 Definisi

Adaptive Pacing adalah mekanisme yang menentukan parameter pembacaan
untuk setiap unit teks berdasarkan kategori narasi. Pada MVP,
klasifikasi dilakukan menggunakan aturan sederhana dan metadata lokal.
AI belum menjadi dependensi wajib.

### 6.2 Parameter

Setiap unit teks dapat memiliki: - `mood`: calm, dialogue, romantic,
tense, action, emotional, unknown. - `intensity`: angka 0--1. - `rate`:
kecepatan relatif terhadap kecepatan dasar. - `pitch`: nilai relatif,
hanya jika engine mendukung. - `pause_after_ms`: jeda setelah unit
teks. - `source`: rule_based, ai, manual, fallback. - `confidence`:
tingkat keyakinan klasifikasi, bila tersedia.

### 6.3 Nilai awal yang dapat diuji

Nilai berikut adalah titik awal eksperimen, bukan aturan universal.

  Mood          Rate relatif   Jeda setelah unit
  ----------- -------------- -------------------
  Calm                  1.00              300 ms
  Dialogue              1.00              250 ms
  Romantic              0.92              450 ms
  Tense                 0.90              600 ms
  Action                1.10              150 ms
  Emotional             0.88              700 ms
  Unknown               1.00              300 ms

Rate akhir = kecepatan dasar pengguna × rate relatif. Terapkan batas
aman sesuai kemampuan engine TTS. Jangan mengubah kecepatan secara
ekstrem antarparagraf karena hasilnya dapat terdengar patah-patah.

### 6.4 Rule-based MVP

Aturan sederhana dapat menggunakan: - Tanda baca dan panjang kalimat. -
Kata atau frasa pemicu yang dapat dikonfigurasi. - Pola tanda seru atau
tanda tanya. - Konteks paragraf sebelumnya dan berikutnya, jika
tersedia.

**Batasan:** pencocokan kata kunci tidak benar-benar memahami emosi.
Kata "lari" tidak selalu berarti adegan aksi, dan tanda seru tidak
selalu berarti marah atau tegang. Karena itu, klasifikasi rule-based
harus dianggap perkiraan.

### 6.5 AI analysis --- fase lanjutan

Gemini dapat menerima beberapa paragraf sekaligus beserta konteks
terbatas, lalu mengembalikan metadata terstruktur. Jangan mengirim
seluruh buku dalam satu permintaan.

Contoh output konseptual:

``` json
{
  "segments": [
    {
      "segment_id": "p_001",
      "mood": "tense",
      "intensity": 0.78,
      "rate": 0.9,
      "pause_after_ms": 600,
      "confidence": 0.81
    }
  ]
}
```

Validasi output AI sebelum digunakan. Batasi rate dan pause ke rentang
yang telah ditentukan aplikasi. Jika respons invalid, timeout, kuota
habis, atau internet tidak tersedia, gunakan fallback lokal.

### 6.6 Aturan konsistensi

-   Jangan menganalisis setiap paragraf sebagai konteks yang sepenuhnya
    terpisah.
-   Analisis beberapa paragraf dalam satu jendela konteks.
-   Hindari perubahan tempo yang terlalu sering.
-   Jangan mengubah pengaturan manual pengguna secara diam-diam.
-   Sediakan opsi mematikan Adaptive Pacing.
-   Jangan menyatakan sistem "memahami emosi" secara sempurna.

------------------------------------------------------------------------

## 7. Alur Sistem dan Arsitektur

### 7.1 Arsitektur tingkat tinggi

``` text
                  ANDROID APP
                       |
          +------------+------------+
          |                         |
       UI Layer                Application Layer
          |                         |
          |              +----------+----------+
          |              |                     |
          |         Library Manager       Reading Session
          |              |                     |
          +--------------+---------------------+
                         |
                    Domain Layer
                         |
          +--------------+----------------+
          |              |                |
       PDF Parser    Narration Engine   Progress Manager
          |              |
          |         Adaptive Pacing
          |              |
          |        +-----+------+
          |        |            |
          |     Rule-based   AI Analyzer
          |        |         (future)
          |        +-----+------+
          |              |
          |          TTS Adapter
          |              |
          |       Android TTS Engine
          |
                  Data Layer
          +--------------+----------------+
          |              |                |
       Local DB       File Storage      Preferences
       (SQLite)       (PDF URI/path)    (settings)
```

### 7.2 Rekomendasi teknologi

  --------------------------------------------------------------------------
  Area                    Pilihan                    Catatan
  ----------------------- -------------------------- -----------------------
  Mobile                  Flutter + Dart             Target Android

  PDF rendering           `pdfrx` atau paket PDF     Validasi kompatibilitas
                          yang masih aktif           versi
                          dipelihara                 

  PDF text extraction     `syncfusion_flutter_pdf`   Periksa batas lisensi
                          atau alternatif yang       sebelum distribusi
                          sesuai lisensi             

  File selection          `file_picker` atau Android Hindari meminta akses
                          Storage Access Framework   seluruh storage jika
                                                     tidak perlu

  TTS                     Plugin Flutter TTS yang    Uji voice dan callback
                          membungkus Android         di perangkat nyata
                          TextToSpeech               

  Database                SQLite melalui             Cocok untuk data
                          Drift/sqflite              relasional lokal

  State management        Riverpod atau solusi       Pilih satu, jangan
                          konsisten lain             campur tanpa alasan

  AI                      Gemini API, fase lanjutan  API key tidak boleh
                                                     ditanam sebagai secret
                                                     permanen di aplikasi
                                                     produksi

  Testing                 Flutter test + integration Uji di perangkat
                          test                       Android
  --------------------------------------------------------------------------

### 7.3 Keputusan arsitektur

-   Tidak membutuhkan backend untuk MVP.
-   PDF tetap berada di perangkat.
-   Database menyimpan metadata dan progres, bukan salinan penuh PDF.
-   Teks hasil ekstraksi dapat disimpan lokal sebagai cache jika
    diperlukan.
-   TTS menggunakan engine yang tersedia pada perangkat.
-   AI analyzer dibuat sebagai interface/service terpisah agar dapat
    diganti atau dinonaktifkan.

------------------------------------------------------------------------

## 8. Desain Database Lokal

Database yang direkomendasikan: SQLite.

### 8.1 Tabel `books`

Menyimpan metadata ebook.

  Kolom           Tipe             Keterangan
  --------------- ---------------- ------------------------------
  id              TEXT / UUID      Primary key
  title           TEXT             Judul buku
  author          TEXT, nullable   Penulis
  source_uri      TEXT             URI file dari Android
  file_name       TEXT             Nama file
  file_size       INTEGER          Ukuran byte
  page_count      INTEGER          Jumlah halaman
  cover_path      TEXT, nullable   Lokasi thumbnail/cover cache
  import_status   TEXT             pending, ready, failed
  created_at      TEXT             Waktu impor
  updated_at      TEXT             Waktu perubahan

### 8.2 Tabel `reading_progress`

Menyimpan posisi membaca per buku.

  Kolom                Tipe             Keterangan
  -------------------- ---------------- -------------------------
  id                   TEXT / UUID      Primary key
  book_id              TEXT             Foreign key ke books.id
  current_page         INTEGER          Halaman terakhir
  current_segment_id   TEXT, nullable   Unit teks terakhir
  progress_percent     REAL             Persentase progres
  last_opened_at       TEXT             Terakhir dibuka
  updated_at           TEXT             Terakhir disimpan

Relasi: satu buku memiliki nol atau satu record progres aktif.

### 8.3 Tabel `text_segments`

Menyimpan unit teks hasil ekstraksi.

  Kolom             Tipe                Keterangan
  ----------------- ------------------- -------------------------
  id                TEXT / UUID         Primary key
  book_id           TEXT                Foreign key ke books.id
  sequence_no       INTEGER             Urutan pembacaan
  page_number       INTEGER, nullable   Halaman sumber
  paragraph_index   INTEGER             Urutan paragraf
  content           TEXT                Isi teks
  start_offset      INTEGER, nullable   Offset jika tersedia
  end_offset        INTEGER, nullable   Offset jika tersedia
  created_at        TEXT                Waktu dibuat

Indeks yang disarankan: `(book_id, sequence_no)`.

### 8.4 Tabel `narration_metadata`

Menyimpan hasil klasifikasi narasi untuk setiap unit teks.

  Kolom              Tipe             Keterangan
  ------------------ ---------------- ----------------------------------
  id                 TEXT / UUID      Primary key
  segment_id         TEXT             Foreign key ke text_segments.id
  mood               TEXT             Kategori suasana
  intensity          REAL             Nilai 0--1
  rate_multiplier    REAL             Pengali kecepatan
  pitch_adjustment   REAL, nullable   Penyesuaian pitch
  pause_after_ms     INTEGER          Jeda setelah segmen
  source             TEXT             rule_based, ai, manual, fallback
  confidence         REAL, nullable   Nilai keyakinan
  analysis_version   TEXT             Versi aturan/model
  updated_at         TEXT             Waktu analisis

### 8.5 Tabel `user_settings`

Menyimpan preferensi pengguna.

  Kolom                     Tipe             Keterangan
  ------------------------- ---------------- ----------------------------
  id                        INTEGER          Primary key
  adaptive_pacing_enabled   BOOLEAN          Status Adaptive Pacing
  base_rate                 REAL             Kecepatan dasar
  selected_voice            TEXT, nullable   Identifier voice perangkat
  pitch                     REAL             Pitch dasar
  theme                     TEXT             dark, light, sepia
  font_size                 REAL             Ukuran teks
  auto_scroll_enabled       BOOLEAN          Auto-scroll

Untuk MVP satu pengguna lokal, satu record settings sudah cukup.

### 8.6 Relasi

``` text
books (1) -------- (0..1) reading_progress
books (1) -------- (N)    text_segments
text_segments (1) - (0..1) narration_metadata
```

### 8.7 Catatan database

-   Gunakan foreign key dan aktifkan enforcement-nya.
-   Hapus metadata turunan ketika sebuah buku dihapus dari Library.
-   Jangan menyimpan API key Gemini di tabel settings.
-   Simpan tanggal dalam format ISO 8601.
-   Pastikan migrasi database tersedia ketika skema berubah.
-   Untuk file PDF, gunakan URI yang dapat diakses kembali dengan
    mekanisme permission Android yang benar. Jangan menganggap path
    sementara selalu permanen.

------------------------------------------------------------------------

## 9. Struktur Folder Flutter

Struktur berikut adalah rekomendasi modular. Boleh disederhanakan untuk
MVP, tetapi tanggung jawab tiap bagian tetap dipisahkan.

``` text
lib/
├── main.dart
├── app/
│   ├── app.dart
│   ├── router.dart
│   └── theme/
│       ├── app_theme.dart
│       └── typography.dart
├── core/
│   ├── constants/
│   ├── errors/
│   ├── utils/
│   └── services/
├── features/
│   ├── home/
│   │   ├── presentation/
│   │   └── widgets/
│   ├── library/
│   │   ├── data/
│   │   ├── domain/
│   │   └── presentation/
│   ├── reader/
│   │   ├── data/
│   │   ├── domain/
│   │   └── presentation/
│   ├── narration/
│   │   ├── data/
│   │   ├── domain/
│   │   └── presentation/
│   └── settings/
│       ├── data/
│       ├── domain/
│       └── presentation/
├── shared/
│   ├── widgets/
│   └── models/
└── database/
    ├── app_database.dart
    ├── tables/
    └── migrations/
```

### Tanggung jawab modul

-   `library`: impor PDF, metadata, daftar buku, penghapusan entri.
-   `reader`: ekstraksi teks, tampilan bacaan, navigasi segmen.
-   `narration`: TTS, playback state, antrean segmen, Adaptive Pacing.
-   `settings`: preferensi pengguna.
-   `database`: tabel, query, migrasi.
-   `core`: error, helper, dan service lintas fitur.

------------------------------------------------------------------------

## 10. Alur Teknis Fitur Utama

### 10.1 Import PDF

1.  Buka file picker.
2.  Pengguna memilih PDF.
3.  Validasi ekstensi, MIME type, dan ukuran file.
4.  Simpan URI dan metadata dasar.
5.  Coba ekstrak metadata dan teks.
6.  Buat record `books`.
7.  Pecah teks menjadi `text_segments`.
8.  Tandai status `ready` jika berhasil.
9.  Jika gagal, tampilkan alasan dan opsi mencoba ulang.

### 10.2 Text extraction

-   Ekstrak teks per halaman jika library mendukung.
-   Normalisasi whitespace tanpa menghapus tanda baca penting.
-   Pecah teks menjadi paragraf atau unit yang dapat dibacakan.
-   Pertahankan urutan halaman dan urutan segmen.
-   Abaikan halaman yang kosong dengan penanganan yang jelas.
-   Jangan menganggap semua PDF memiliki struktur bab yang dapat
    dikenali.

### 10.3 TTS playback

1.  Ambil segmen berikutnya.
2.  Ambil metadata pacing.
3.  Hitung rate akhir.
4.  Kirim teks ke TTS.
5.  Tandai segmen aktif.
6.  Tunggu callback selesai.
7.  Terapkan jeda jika diperlukan.
8.  Lanjutkan ke segmen berikutnya.
9.  Simpan progres secara berkala.

**Penting:** callback TTS dan perilaku antrean harus diuji. Jangan
mengandalkan timer perkiraan durasi suara sebagai satu-satunya cara
menentukan kapan segmen selesai.

### 10.4 Playback state

State minimum: - idle - loading - playing - paused - stopped -
completed - error

Pastikan tombol Play/Pause tidak membuat dua sesi TTS berjalan
bersamaan.

------------------------------------------------------------------------

## 11. Desain UI/UX

### 11.1 Design system

-   Arah visual: premium, minimalis, immersive.
-   Background: charcoal / near-black.
-   Accent: violet atau electric purple.
-   Teks utama: off-white.
-   Teks sekunder: abu-abu.
-   Font bacaan: serif yang nyaman dibaca.
-   Font navigasi: sans-serif.
-   Radius dan spacing konsisten.
-   Animasi halus dan tidak mengganggu pembacaan.

### 11.2 Halaman

**Home** - Continue Reading. - Recently Added. - Ringkasan Library. -
Empty state untuk pengguna baru.

**Library** - Grid/list buku. - Cover atau placeholder. - Judul,
penulis, progres. - Tombol Import PDF. - Search jika masuk prioritas P1.

**Reader** - Judul dan informasi buku. - Teks dengan line-height
nyaman. - Segmen aktif diberi highlight. - Kontrol play/pause dan
navigasi. - Kontrol kecepatan dan Adaptive Pacing. - Progress pembacaan.

**Now Playing** - Cover/placeholder. - Judul buku. - Indikator
mood/intensitas jika tersedia. - Progress. - Kontrol playback. -
Kecepatan dan status Adaptive Pacing.

**Settings** - Voice. - Base speed. - Adaptive Pacing. - Theme. - Font
size. - Privacy information.

### 11.3 Aksesibilitas

-   Ukuran teks dapat diperbesar.
-   Kontras teks memadai.
-   Tombol memiliki ukuran tap yang layak.
-   Status playback tidak hanya dibedakan melalui warna.
-   Kontrol utama mudah dijangkau dengan satu tangan.

------------------------------------------------------------------------

## 12. Batasan dan Risiko

### 12.1 Batasan PDF

-   PDF hasil scan mungkin tidak memiliki text layer.
-   Layout dua kolom, tabel, footnote, dan header dapat diekstrak dengan
    urutan yang salah.
-   Font encoding tertentu dapat menghasilkan karakter rusak.
-   PDF terenkripsi atau dilindungi password mungkin tidak dapat
    diproses.
-   Ilustrasi dan teks yang tertanam dalam gambar membutuhkan OCR, yang
    tidak termasuk MVP.
-   File sangat besar dapat membuat proses ekstraksi lambat atau
    menyebabkan penggunaan memori tinggi.

### 12.2 Batasan TTS

-   Kualitas suara bergantung pada engine dan voice yang terpasang di
    perangkat.
-   Tidak semua bahasa atau voice tersedia.
-   Pitch dan rate tidak selalu memiliki kualitas yang sama pada setiap
    engine.
-   Pelafalan nama, istilah asing, singkatan, dan dialog dapat keliru.
-   TTS Android bukan pengganti voice acting manusia.
-   Jeda antarsegmen mungkin terasa tidak natural jika unit teks terlalu
    pendek.

### 12.3 Batasan Adaptive Pacing

-   Intensitas cerita bersifat subjektif.
-   Rule-based tidak memahami konteks sastra secara mendalam.
-   AI dapat salah mengklasifikasikan suasana atau menghasilkan
    parameter yang tidak valid.
-   Pergantian tempo terlalu sering dapat mengganggu pengalaman.
-   Genre dan gaya penulisan berbeda-beda; satu konfigurasi tidak cocok
    untuk semua buku.

### 12.4 Batasan perangkat

-   Performa bergantung pada RAM, CPU, versi Android, dan engine TTS.
-   Background playback memerlukan pengelolaan lifecycle dan kemungkinan
    foreground service.
-   Permission akses file harus mengikuti mekanisme Android.
-   Pengujian emulator saja tidak cukup; perlu perangkat fisik.

### 12.5 Batasan layanan AI

-   Membutuhkan koneksi internet.
-   Dapat terkena batas kuota, biaya, latency, dan perubahan API.
-   Teks buku yang dikirim ke layanan AI dapat diproses oleh pihak
    ketiga sesuai kebijakan layanan.
-   Jangan mengirim konten tanpa pemberitahuan dan persetujuan pengguna.
-   Untuk distribusi produksi, jangan menaruh secret API key di binary
    aplikasi. Gunakan backend/proxy yang aman atau mekanisme resmi yang
    sesuai.

### 12.6 Hak cipta dan privasi

-   NARRA adalah alat pembaca file yang dipilih pengguna, bukan sumber
    atau katalog ebook.
-   Pengguna bertanggung jawab memastikan mereka memiliki hak untuk
    mengakses dan memproses file yang digunakan.
-   Jangan menyediakan fitur untuk membobol DRM, menghapus proteksi,
    atau mendistribusikan ulang buku.
-   File lokal tidak dikirim ke cloud kecuali pengguna secara sadar
    mengaktifkan fitur yang membutuhkannya.
-   Jelaskan secara eksplisit jika teks dikirim ke AI eksternal.

------------------------------------------------------------------------

## 13. Non-Functional Requirements

  -----------------------------------------------------------------------
  Area                                Persyaratan
  ----------------------------------- -----------------------------------
  Performance                         Home dan Library harus tetap
                                      responsif

  Reliability                         Kegagalan ekstraksi tidak boleh
                                      membuat aplikasi crash

  Persistence                         Progres disimpan setelah perubahan
                                      posisi penting dan saat sesi
                                      ditutup

  Offline                             Import, baca, database, dan TTS
                                      lokal dapat berjalan tanpa internet
                                      jika engine tersedia

  Privacy                             Tidak ada upload PDF otomatis

  Maintainability                     Modul PDF, TTS, pacing, dan
                                      database dipisahkan

  Accessibility                       Ukuran teks dan kontras dapat
                                      digunakan dengan nyaman

  Compatibility                       Target Android ditentukan
                                      berdasarkan versi Flutter/plugin
                                      yang dipilih dan diuji pada
                                      perangkat fisik

  Error handling                      Pesan error harus menjelaskan
                                      masalah dan langkah pemulihan
  -----------------------------------------------------------------------

------------------------------------------------------------------------

## 14. Acceptance Criteria / Definition of Done

MVP dinyatakan layak jika:

1.  Aplikasi dapat dibuka tanpa crash pada perangkat Android pengujian.
2.  Pengguna dapat mengimpor PDF melalui file picker.
3.  Buku yang berhasil diimpor muncul di Library.
4.  PDF dengan text layer dapat diekstrak dan dibaca.
5.  PDF tanpa teks menampilkan pesan bahwa OCR belum didukung.
6.  Pengguna dapat memulai, menjeda, melanjutkan, dan menghentikan TTS.
7.  Pengguna dapat berpindah ke paragraf sebelumnya dan berikutnya.
8.  Tidak ada dua proses TTS yang berjalan bersamaan.
9.  Progres membaca tersimpan setelah aplikasi ditutup dan dibuka
    kembali.
10. Adaptive Pacing dapat diaktifkan dan dimatikan.
11. Rate dan jeda tidak melewati batas validasi aplikasi.
12. Jika analisis pacing gagal, TTS tetap dapat berjalan dengan
    pengaturan default.
13. Menghapus entri Library tidak menghapus file sumber tanpa
    konfirmasi.
14. UI menampilkan loading, empty state, dan error state yang sesuai.

------------------------------------------------------------------------

## 15. Rencana Implementasi

### Fase 0 --- Fondasi dan UI

-   Buat proyek Flutter.
-   Setup theme dan routing.
-   Buat Home, Library, Reader, Now Playing, Settings.
-   Siapkan state management.

### Fase 1 --- PDF dan Library

-   File picker.
-   Validasi PDF.
-   Ekstraksi teks.
-   Database buku dan segmen.
-   Daftar Library.

### Fase 2 --- TTS

-   Integrasi Android TTS.
-   Playback state.
-   Kontrol play/pause/stop.
-   Navigasi paragraf.
-   Simpan progres.

### Fase 3 --- Adaptive Pacing lokal

-   Definisikan model metadata.
-   Implementasikan rule-based classifier.
-   Implementasikan rate dan pause.
-   Tambahkan toggle dan fallback.

### Fase 4 --- Stabilitas

-   Uji file PDF yang berbeda.
-   Uji lifecycle aplikasi.
-   Uji playback saat layar mati jika didukung.
-   Perbaiki crash dan bug.
-   Build APK debug/release untuk pengujian.

### Fase 5 --- Pengembangan lanjutan

-   Gemini story analysis.
-   Cache hasil analisis.
-   Voice presets.
-   Chapter detection.
-   OCR opsional.
-   Background playback yang lebih matang.

### Rencana dua hari (target realistis)

**Hari 1** - Setup proyek dan UI. - Navigasi. - Import PDF. - Ekstraksi
teks dasar. - Simpan daftar buku lokal.

**Hari 2** - Integrasi TTS. - Kontrol playback. - Simpan progres. -
Rule-based pacing sederhana. - Pengujian dan build APK.

Jika integrasi PDF atau TTS memakan waktu lebih lama, prioritaskan satu
alur end-to-end yang berfungsi daripada banyak halaman yang hanya berupa
mockup. Gemini AI analysis tidak dijadikan syarat selesai untuk MVP dua
hari.

------------------------------------------------------------------------

## 16. Strategi Pengujian

### Test PDF

-   PDF teks satu kolom.
-   PDF beberapa halaman.
-   PDF dua kolom.
-   PDF dengan tabel atau footnote.
-   PDF hasil scan.
-   PDF rusak atau terenkripsi.
-   PDF berukuran besar.

### Test TTS

-   Play, pause, resume, stop.
-   Pindah paragraf saat sedang membaca.
-   Mengakhiri sesi.
-   Mengubah speed.
-   Voice tidak tersedia.
-   Aplikasi masuk background.
-   Ada panggilan atau audio lain yang menginterupsi.

### Test Adaptive Pacing

-   Semua kategori mood memiliki parameter valid.
-   Rate akhir tetap dalam batas.
-   Pause tidak negatif dan tidak berlebihan.
-   Adaptive Pacing OFF menggunakan kecepatan manual.
-   Metadata hilang menggunakan fallback.
-   Analisis gagal tidak menghentikan TTS.

### Test persistence

-   Tutup dan buka aplikasi.
-   Buka kembali buku yang sama.
-   Pastikan progres dan pengaturan masih ada.
-   Hapus buku dan pastikan data turunannya dibersihkan.

------------------------------------------------------------------------

## 17. Metrik Keberhasilan MVP

-   Persentase PDF teks yang berhasil diimpor dan diekstrak.
-   Persentase sesi TTS yang selesai tanpa error.
-   Waktu dari menekan Play hingga suara mulai.
-   Keberhasilan pemulihan progres setelah aplikasi dibuka kembali.
-   Jumlah crash selama pengujian.
-   Penilaian pengguna terhadap naturalness tempo.

Metrik ini digunakan untuk evaluasi internal. Jangan mengklaim kualitas
narasi adaptif sebelum diuji pada berbagai genre dan perangkat.

------------------------------------------------------------------------

## 18. Keputusan yang Masih Terbuka

Hal berikut perlu diputuskan selama implementasi: 1. Paket PDF final
berdasarkan kompatibilitas dan lisensi. 2. Paket TTS Flutter yang paling
stabil pada perangkat target. 3. Apakah cover diambil dari halaman
pertama PDF atau menggunakan placeholder. 4. Batas ukuran PDF yang
direkomendasikan. 5. Apakah teks hasil ekstraksi disimpan permanen atau
dibuat ulang saat dibutuhkan. 6. Model dan format respons Gemini untuk
analisis narasi. 7. Apakah background playback masuk MVP atau fase
lanjutan.

------------------------------------------------------------------------

## 19. Ringkasan Keputusan Produk

**NARRA MVP adalah aplikasi Android local-first untuk mengimpor PDF,
mengekstrak teks, membacakan teks dengan Android TTS, menyimpan progres,
dan menerapkan Adaptive Pacing rule-based.**

Gemini AI adalah peningkatan fase berikutnya, bukan fondasi yang harus
tersedia agar aplikasi berfungsi.

Prioritas pembangunan: 1. PDF dapat diimpor. 2. Teks dapat diekstrak. 3.
Teks dapat dibacakan. 4. Progres dapat disimpan. 5. Tempo dapat
disesuaikan. 6. AI meningkatkan kualitas analisis setelah alur dasar
stabil.

**Prinsip akhir:** lebih baik NARRA memiliki satu alur membaca yang
benar-benar berfungsi daripada tampilan lengkap dengan fitur inti yang
belum bekerja.
