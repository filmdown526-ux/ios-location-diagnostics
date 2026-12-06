# Rancangan diagnostik Core Location

Gunakan aplikasi iOS terpisah milik tim. Jalankan di foreground, dengan SDK Xcode lokal dan iPhone 11 milik tim pada iOS 17.x. Jadikan Apple Maps observasi tambahan yang diberi label visual. Pengukuran utama berasal dari delegate di aplikasi diagnostik. Semua eksperimen di bawah berstatus **dirancang dan belum dijalankan**.

| ID · Klasifikasi · Keyakinan | Dasar dan bukti | Implikasi | Tindak lanjut |
|---|---|---|---|
| LAB-01 · INFERENCE · Tinggi | Target dari `edge-agent/app/location_service.py:118–142` dan `edge-agent/app/main.py:166–177` berasal dari command/state. | Perlu observer iOS untuk membedakan pengiriman, penerimaan dan ketepatan koordinat. | Implementasikan aplikasi Swift dengan `CLLocationManagerDelegate` dan ekspor lokal. |
| LAB-02 · INFERENCE · Tinggi | Set offline/clear dan TTL dapat melaporkan status yang berbeda dari efek perangkat, `edge-agent/app/location_service.py:143–157,197–223` dan `edge-agent/app/motion_engine.py:386–397`. | Satu siklus A/B/C harus melewati fase baseline ulang sebelum sampel berikutnya. | Tambahkan kontrol pemulihan dan tandai reproduksi yang gagal pulih. |
| LAB-03 · UNKNOWN · Tinggi | `edge-agent/app/drivers/base.py:37–45` tidak membawa waktu fix atau provenance. Build observer maupun perangkat fisik belum ada dalam bukti audit. | Hipotesis metadata, latensi dan izin harus diuji sebelum menyimpulkan perbedaan. | Mulai dengan A–E pada perangkat/build yang sama dan pertahankan artefak mentah lokal. |

## Desain aplikasi

Buat target Swift dengan minimum deployment iOS 17, bundle ID internal dan alasan `NSLocationWhenInUseUsageDescription`. Pada thread utama, buat dan simpan satu `CLLocationManager`, set delegate, catat status awal, minta When In Use melalui aksi pengguna, lalu gunakan `startUpdatingLocation()` setelah izin diberikan. Gunakan konfigurasi tetap antar ulangan, misalnya `kCLLocationAccuracyBest` dan `kCLDistanceFilterNone` untuk pengamatan foreground. Catat state gagal dari `didFailWithError`, izin dari `locationManagerDidChangeAuthorization`, serta setiap fix di array `didUpdateLocations`. Sediakan mulai/berhenti perekaman dan ekspor JSON Lines manual ke direktori lokal lab. Hindari analytics, background modes, dan upload otomatis.

Payload berikut satu record fix. Sebelum fix pertama, simpan record jenis `authorization`, `timeout` atau `error` terpisah dengan data yang memang tersedia.

```json
{
  "latitude": null,
  "longitude": null,
  "horizontal_accuracy": null,
  "vertical_accuracy": null,
  "altitude": null,
  "speed": null,
  "course": null,
  "timestamp": null,
  "source_information_available": null,
  "is_simulated_by_software": null,
  "is_produced_by_accessory": null,
  "authorization_status": null,
  "accuracy_authorization": null
}
```

- `latitude` hingga `course` diambil dari `CLLocation`. Simpan nilai negatif SDK yang finite sebagai bukti mentah dan beri flag invalid untuk analisis accuracy/speed/course. Untuk nilai nonfinite, tulis JSON null dan flag validitas. Jangan konversi invalid menjadi nol.
- `timestamp` diambil dari `location.timestamp` sebagai ISO-8601 UTC. Simpan waktu callback UTC dan monotonic sejak awal trial di envelope, bersama `session_id`, `trial_id`, `event`, dan `sample_index`.
- Untuk record dengan fix yang mempunyai properti source, tulis `source_information_available: true` dan kedua boolean asli. Untuk fix dengan objek source nil tulis false dan dua null. Sebelum fix, biarkan ketiganya null. Simpan status izin dan akurasi manager saat callback. Untuk kontrol izin denied, catat status dan event tanpa menciptakan fix.
- Gunakan pseudonim perangkat. Simpan log dua sisi di direktori lokal dengan akses terbatas. Catat build iOS dan aplikasi, versi bridge/driver/pmd3 dan hash runtime, metode sambungan, kondisi Wi-Fi/lokasi, Local Network bila relevan untuk setup, setting Precise, status layanan lokasi, DDI, mode driver, kondisi baterai, serta state foreground/lock. ID command disimpan di log host dan dikorelasikan dengan marker awal yang diberi waktu. Bandingkan waktu lintas host hanya bila offset dan ketidakpastian jam tercatat.

## Prosedur eksperimen

Tetapkan target uji sintetis yang cukup jauh dari referensi fisik agar kedua distribusi bisa dibedakan. Gunakan titik referensi yang diukur independen jika melaporkan error absolut. Pertahankan iPhone, versi OS, artefak, lokasi fisik, izin, kondisi visibilitas dan setting app tetap dalam satu blok. Gunakan dua kondisi izin utama pada eksperimen E dan ulangi eksperimen awal jika lingkungannya berubah. Siapkan DDI yang sesuai sebelum pengujian offline. Gunakan jaringan lab lokal dan capture lokal. Untuk baseline perbandingan, pilih mode instant titik tetap tanpa drift agar input ruang/waktu dapat dikontrol. Jalur routing publik dan integrasi eksternal tidak diperlukan.

| Eksperimen | Prosedur dan kontrol | Bukti / keluaran |
|---|---|---|
| A. Physical Location Baseline | Mulai dari sesi bersih, tanpa simulasi atau state aktif yang dapat me-reinject. Di lokasi fisik yang stabil, mulai standard updates dan rekam 120 detik setelah request. Jika tidak ada callback dalam 60 detik, tulis timeout dan lanjutkan jendela observasi. Catat fase startup dan steady-state secara terpisah. Ulangi sedikitnya 3 kali. | Time to first valid fix dengan monotonic per trial, count fix/timeout, horizontal dan vertical accuracy, sebaran jarak, source flags dan status izin. |
| B. Location Simulation Observation | Biarkan observer recording, tandai 30 detik pre-set lalu satu perintah titik tetap pada sesi driver terkendali. Catat waktu kirim, reply/error dan status host. Rekam 120 detik dari marker set. Lakukan clear, lanjut 120 detik. Ulangi 3 kali setelah baseline stabil kembali. Jika pemulihan gagal, beri status unresolved dan investigasi sebelum mengulang. | Fix pertama dekat target secara terukur, efek stop/clear dan apakah state host cocok dengan observasi di perangkat. Catat koneksi/tunnel secara terpisah. |
| C. Core Location Data Comparison | Pasangkan A/B dan fase setelah clear dalam blok yang sama. Bedakan sampel saat startup dari sampel steady-state dan pertandingan target. Hitung selisih lokasi terhadap referensi fisik dan terhadap koordinat target, untuk tiap fase. | Median/p95 jarak haversine, tingkat sampel invalid, proporsi nil source, flag true/false, speed/course dan status izin per fase. Laporkan jumlah trial yang dapat dibandingkan. |
| D. Timestamp and Accuracy Analysis | Simpan semua fix, termasuk yang lama. Hitung `callback_utc - fix_utc`, interval callback dari monotonic, dan latency dari marker command bila offset clock diketahui. Flag umur negatif dan duplikat timestamp. Pisahkan accuracy dilaporkan dari jarak terhadap referensi. | Median/p95 umur fix, variasi cadence, proporsi fix baru, accuracy valid, timeout, serta ketidakpastian sinkronisasi jam. |
| E. Permission and Authorization Analysis | Jalankan ulang A/B pada When In Use + Precise aktif, lalu When In Use + Precise nonaktif. Ambil state Not Determined sebelum prompt pada instalasi bersih jika memungkinkan. Uji denied sebagai kontrol terpisah melalui Settings/izin user. Jangan ubah izin di tengah trial kecuali eksperimen transisi yang diberi label. | Event perubahan izin, apa yang dikembalikan `accuracyAuthorization`, jumlah callback/error/timeout, dan apakah full/reduced mengubah hasil pada aplikasi sendiri. |

## Kriteria reproduksi dan hasil

Sebelum menjalankan trial, bekukan radius eksperimen, misalnya dalam 30 meter dari target, maksimum umur fix yang digunakan untuk label fresh, misalnya 10 detik, dan minimum tiga fix valid berturut-turut sebagai indikator fase stabil. Angka ini adalah definisi analisis lab, bukan kriteria Apple atau Atlas. Laporkan juga nilai mentah agar kesimpulan tidak bergantung pada satu ambang. Bedakan kegagalan build, USB/Trust, tunnel, channel/DVT, reply set, perubahan fix dan pemulihan. Sebutkan jumlah percobaan sukses dari total dan jumlah data hilang.

Untuk membedakan alat dari platform, aplikasi sendiri dapat memakai kontrol positif Xcode pada sesi pengujian terpisah apabila fasilitas SDK tersedia. Jangan menggabungkan dua sumber simulasi dalam satu trial. Jika perlu mengamati lokasi fisik saat perangkat target masih tersimulasi, gunakan perangkat kedua sebagai pembanding simultan dan catat perbedaan sensor serta posisinya. Prasyarat pengukuran tidak menyiratkan mekanisme validasi Atlas Capture.
