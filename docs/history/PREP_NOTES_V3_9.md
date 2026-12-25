# ShamOrder v3.9 — تقرير تجهيز المشروع للتطوير التدريجي الآمن

## الملفات المعدّلة أو المضافة
- `.gitignore` (جديد): حماية ملفات الأسرار (`.env`, `*.jks`, `key.properties`, `local.properties`) ومجلدات البناء و`supabase/.temp/`.
- `.env.example` (جديد): قالب واضح للمتغيرات المطلوبة دون أي مفاتيح حقيقية.
- `pubspec.yaml` (معدّل): توسيع قيد `intl` إلى `>=0.19.0 <0.21.0` لتفادي تعارض `flutter_localizations` في إصدارات Flutter الحديثة، وتحديث رقم الإصدار إلى `3.9.0+1`.
- `codemagic.yaml` (معدّل): تشغيل `flutter create` فقط عند غياب مجلد `android/` مع `--org com.shamorder`، وتوسيع فحص الأسرار ليشمل مفاتيح `AIza...`.

## لم يتم حذفه أو استبداله
- تم الحفاظ بالكامل على `lib/` و`test/` و`supabase/migrations/0001..0016` و`supabase/tests/` و`supabase/functions/`.

## الأوامر المطلوب تشغيلها محلياً
```bash
flutter create --org com.shamorder --project-name shamorder --platforms=android,ios .
flutter pub get
flutter analyze
flutter test
supabase db reset
psql "$DATABASE_URL" -f supabase/tests/001_security_rls_and_rpc.sql
psql "$DATABASE_URL" -f supabase/tests/002_v37_security_and_integrity.sql
psql "$DATABASE_URL" -f supabase/tests/003_authz_and_security_matrix.sql
psql "$DATABASE_URL" -f supabase/tests/004_financial_and_gps.sql
python3 supabase/tests/run_concurrency_tests.py
```

## حالة التحقق والمتبقي
- لم تُنفَّذ أوامر `flutter` أو `psql` داخل هذه البيئة لعدم توفرها، لذا **لا يُدَّعى أن المشروع قد تم بناؤه بنجاح**.
- المتبقي محلياً: توليد `android/` و`ios/` و`pubspec.lock`، نسخ أذونات `android_ios_config/AndroidManifest_snippet.xml` وربط `MAPS_API_KEY` في `android/app/build.gradle`، وضبط أسرار SMS/FCM في Supabase.
