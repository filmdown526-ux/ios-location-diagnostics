# Diagnostik Lokasi untuk iPhone 11 dan iOS 17

Aplikasi SwiftUI terpisah ini mengamati fix yang dikirim Core Location ke aplikasi di foreground. Satu sesi **Tiga siklus** meliputi baseline fisik, jendela sebelum set, observasi simulasi, dan pemulihan setelah clear. Set dan clear dijalankan operator di GeoBridge. Perekam hanya menandai waktunya. Rekaman dan ekspor disimpan pada iPhone.

Implementasi mengikuti [rencana diagnostik](docs/07-DIAGNOSTIC-TEST-PLAN.md). Proyek memakai framework sistem dan tidak membutuhkan paket eksternal.

## Pasang dari Xcode

1. Buka [LocationDiagnostics.xcodeproj](LocationDiagnostics.xcodeproj/project.pbxproj) dengan Xcode 15 atau lebih baru pada macOS. Buka folder proyek Xcode di Finder untuk membuka project secara langsung.
2. Pilih target **LocationDiagnostics**, atur **Signing & Capabilities** ke Team Anda, dan ganti bundle identifier bila perlu. Deployment target adalah iOS 17.0.
3. Pilih iPhone 11 di Xcode dan jalankan target. Perangkat memerlukan Trust, izin penandatanganan pengembangan, dan Developer Mode sesuai konfigurasi Xcode. Scheme menyetel simulasi lokasi Xcode mati untuk sesi ini. Setelah aplikasi terpasang, buka aplikasi dari Home Screen sewaktu iPhone terhubung ke host GeoBridge.
4. Pada peluncuran awal, pilih **Minta izin saat app digunakan**. Untuk merekam transisi izin sejak status belum diminta, mulai **Kontrol izin** terlebih dahulu dan gunakan tombol tersebut saat merekam.

Target tersebut dapat dibangun untuk Simulator sebagai pemeriksaan UI. Pengukuran efek GeoBridge memerlukan perangkat fisik.

## Lakukan tiga siklus

- Bekukan paket host, iOS build, mode driver, sambungan, tempat pengukuran, dan kondisi izin selama satu blok. Untuk referensi awal paket dari workspace ini, SHA-256 seluruh arsip `GeoBridge-Windows-v3.zip` adalah `34977e18309df7957c01ebc1d214b74705ad75140568ea4f18c8b322ea23d842`. Jika memakai paket lain, masukkan hash artefak yang benar-benar dijalankan. Untuk distribusi onedir, identifikasi juga isi folder runtime, karena EXE saja tidak mencakup modul Python di `_internal`.
- Di GeoBridge, pastikan sesi sebelumnya sudah di-clear, termasuk state yang bisa mengirim ulang target saat reconnect. Gunakan titik tetap sintetis, mode instant, dan drift nol untuk kasus terkontrol. Siapkan DDI sebelumnya. Selama pengukuran gunakan satu sumber simulasi dan biarkan aplikasi diagnostik di foreground.
- Di **Tiga siklus**, isi alias perangkat, koordinat referensi fisik, asal referensi, dan target sintetis. Kedua titik harus berjarak lebih dari 60 meter agar area pengamatan 30 meter terpisah. Gunakan pengukuran independen untuk klaim error absolut. Isi ID/hash paket, versi pmd3/driver, status DDI, dan kondisi lab bila tersedia. Catatan dapat mencakup Wi-Fi, visibilitas, baterai, layanan lokasi, dan offset jam host beserta ketidakpastiannya.
- Mulai rekaman dan tunggu baseline **120 detik** serta jendela pre-set **30 detik**. Setelah itu, ketuk **Tandai set di host** tepat sebelum mengirim set di GeoBridge. Masukkan ID korelasi yang diketahui sebelumnya bila ada. Simpan timestamp kirim, reply/error, dan command ID yang diterbitkan GeoBridge pada log host.
- Setelah jendela simulasi **120 detik**, ketuk **Tandai clear di host** tepat sebelum mengirim clear. Rekam setidaknya **120 detik** lagi. Aplikasi mengizinkan siklus berikutnya setelah tiga fix segar berurutan dengan timestamp meningkat berada dalam 30 meter dari referensi fisik. Kesegaran memakai umur fix 0–10 detik dan fix harus berasal dari jendela setelah marker. Pada akhir siklus ketiga, perekaman berhenti otomatis.
- Bila pemulihan belum terukur, lanjutkan observasi atau tekan **Hentikan rekaman**. Hasil disimpan dengan `recovery_unresolved`. Setelah penghentian di tengah simulasi, lakukan clear di GeoBridge sebelum memulai sesi baru. Studi mencatat siklus pemulihan dan apakah target simulasi juga terukur. Hasil tanpa kedatangan ke target tetap terlihat di laporan.
- Untuk eksperimen Precise aktif dan nonaktif, akhiri sesi sebelum mengubah pengaturan, lalu jalankan ulang dengan setup yang sama. Baseline dan pre-set dapat berakhir tanpa tiga fix stabil agar jendela set tetap dapat diukur saat Reduced Accuracy. JSONL mencatat kondisi itu pada marker. Jika Reduced Accuracy juga menghalangi verifikasi pemulihan, ekspor sesi parsial sebagai unresolved dan verifikasi lokasi fisik secara independen sebelum mengulang. Untuk izin denied, gunakan **Kontrol izin**. Sesi tersebut menyimpan status dan error yang tersedia tanpa membuat fix palsu.

## Ekspor dan baca JSONL

Pilih **Ekspor JSONL lokal** pada sesi yang selesai atau terhenti. Aplikasi menyalin berkas ke **File → Di iPhone Saya → Diagnostik Lokasi → JSONL**. Berkas juga tersedia lewat File Sharing pada host yang memasangkan iPhone. Rekaman asli dan folder ekspor dikecualikan dari backup aplikasi dan memakai perlindungan file iOS. Ekspor memuat lokasi mentah. Simpan salinannya di penyimpanan lab dengan akses terbatas.

Setiap baris menyimpan ID sesi, nomor trial, fase, jenis event, UTC callback/marker, dan detik monotonik. Sampel menyimpan koordinat, accuracy, altitude, speed, course, timestamp fix, izin dan provenance dari Core Location. Nilai SDK yang finite dan invalid dipertahankan dengan flag validitas. Angka nonfinite menjadi JSON `null`. Saat `source_information_available` bernilai false, kedua flag sumber tetap `null`. Event tanpa fix mempunyai field lokasi dan sumber `null`. Sesi menyimpan timeout setelah 60 detik tanpa callback pada jendela yang diawasi, perubahan izin, error, dan sebab berhenti.

`sample_index` dan `callback_index` mulai ulang setiap trial. Array dalam satu callback memiliki satu waktu callback dan beberapa baris fix. `set_marker` dan `clear_marker` merekam aksi operator pada iPhone. Bandingkan dengan log host hanya jika ada offset dan ketidakpastian jam. Timestamp yang berulang, umur negatif, fase di luar jendela pengukuran, serta target/pemulihan yang belum terukur tetap dapat ditelusuri. Label pemulihan berarti fix kembali memenuhi kriteria spasial dan waktu terhadap referensi fisik. Metadata sumber disimpan terpisah untuk interpretasi.

Gunakan Python 3.8 atau lebih baru untuk laporan C–E dari folder ini.

```sh
python tools/analyze_jsonl.py full-accuracy.jsonl reduced-accuracy.jsonl > comparison.json
```

Ringkasan per fase memuat hitungan fix, timeout/error, median/p95 jarak dan akurasi, umur fix, interval callback, waktu menuju fix, dan distribusi flag sumber. Data mentah tetap berada dalam JSONL. Jika aplikasi terputus saat menyimpan, ekspor rekaman parsial. Penganalisis melaporkan baris terakhir yang terpotong. Sesi tanpa `session_end` diberi status tersendiri.

## Verifikasi pengembangan

```sh
swift test
xcodebuild -project LocationDiagnostics.xcodeproj -scheme LocationDiagnostics \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
python -B -m unittest discover -s tools -v
```

Tes Swift memeriksa transisi tiga siklus, kegagalan pemulihan, kesegaran timestamp, dan bentuk JSONL. Tes Python memeriksa agregasi serta penanganan rekaman yang terpotong. Pemeriksaan pada iPhone perlu mengonfirmasi prompt izin, log baseline, marker set/clear, pemulihan, dan ekspor melalui File.
