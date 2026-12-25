# ShamOrder v3 — ملخّص التعديلات المطبّقة

تم تطبيق جميع التحسينات الهندسية والأمنية الممكنة بأمان دون حذف بيانات مناطق دمشق الـ 18 أو منطق العمل الأساسي، ودون إضافة أي مفاتيح أو كلمات سر ثابتة أو تكاملات خارجية وهمية.

## ما تم إنجازه داخل المشروع:
1. **قاعدة البيانات والخادم (`supabase/`):**
   - `migrations/0001_schema.sql`: كامل الجداول (PostgreSQL + PostGIS)، القيود، فهرس منع تكرار `payment_ref`، جدول `wallet_ledger` غير قابل للتعديل أو الحذف.
   - `migrations/0002_seed_18_zones.sql`: ترحيل كافة مناطق دمشق وريفها الـ 18 بإحداثياتها الفعلية.
   - `migrations/0003_rls.sql`: سياسات Row Level Security لكل جدول + `VIEW` آمن للمندوبين يخفي بيانات العميل قبل الاستلام.
   - `migrations/0004_rpc.sql`: دوال الخادم الذرية (`place_order`, `verify_shamcash_payment`, `claim_order`, `complete_delivery`, `settle_courier_cash`, `topup_courier_balance`).
   - `functions/README.md`: مواصفات `auth_send_otp` و`notify_push`.

2. **الإصلاحات الأمنية والمعمارية في `lib/`:**
   - إزالة كافة كلمات السر ورموز PIN الثابتة (`admin123`, `1111`, `2222`, `SHAM-ORDER-DEMO-9081`) من الكود والواجهة.
   - إضافة `lib/config/app_config.dart` وتحديث `lib/config/maps_config.dart` للقراءة عبر `--dart-define`.
   - استخراج `lib/services/phone_utils.dart` (تحقق، تطبيع، وإخفاء PII).
   - ترقية `lib/models/models.dart` بـ enums (`OrderStatus`, `PaymentStatus`, `UserRole`, `LedgerEntryType`) و`fromJson`/`toJson` وسجل مالي.
   - تحديث `lib/services/delivery_calculator.dart` لفحص وقوع العنوان داخل مناطق التغطية.
   - ترقية `lib/services/app_state.dart`: سلة مركزية، إصلاح انهيارات `firstWhere`، تحرير الطلبات عند حذف الموظف، منع تكرار رقم شام كاش، وتوثيق الدفتر المالي وسجل التدقيق.
   - استبدال `OnlineOnlyGate` في `lib/main.dart` بشريط تنبيه علوي غير مدمّر.
   - تحديث الشاشات (`home_map_screen`, `cart_screen`, `tracking_screen`, `settings_screen`):
     - `dispose()` للمتحكمات والخريطة.
     - تنبيهات واضحة عند تعذّر GPS.
     - أزرار `+ / - / حذف` داخل السلة وتأكيد قبل تغيير المتجر.
     - إزالة زر المحاكاة من شاشة التتبع وربطها الحي بـ `AppState` مع الإلغاء قبل التحضير فقط.
     - إخفاء رقم هاتف العميل عن المندوبين غير المستلِمين للطلب.
     - إضافة قسم مراجعة حوالات شام كاش وتأكيد تسوية العهدة برقم إيصال.
   - إضافة `test/shamorder_core_test.dart` و`analysis_options.yaml` وتحديث `codemagic.yaml`.

## متبقي للربط الفعلي (يحتاج قرارك وبياناتك الحقيقية):
- تشغيل `supabase db push` على مشروع Supabase (سحابي أو استضافة ذاتية) وتمرير `SUPABASE_URL` و`SUPABASE_ANON_KEY`.
- تمرير `GOOGLE_MAPS_API_KEY` مقيّد بـ Package Name وSHA-1 أو استبدال طبقة الخريطة بـ OpenStreetMap.
- اختيار مزوّد رسائل OTP في سوريا لبرمجة `auth_send_otp`.
- استكمال ربط `ShamOrderRepository` بـ `supabase_flutter` بعد تشغيل `flutter pub get`.
- فصل بوابتي المندوب والمدير/المطاعم كـ `courier_app` و`admin_web` مستقلّين قبل النشر على Google Play.
