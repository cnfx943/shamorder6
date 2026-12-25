# ShamOrder v3.9 Verified — تقرير مراجعة الربط والأمان

## 1. ما تم فحصه وربطه فعلياً
- تم التحقق برمجياً من تطابق أسماء ومعاملات جميع دوال `rpc()` السابقة في `lib/services/supabase_repository.dart` مع تعريفات `public.*` في `supabase/migrations/` (14/14 مطابقة).
- تم ربط **13 دالة SQL كانت غير مستدعاة بعد** داخل `backend_repository.dart` و`supabase_repository.dart`:
  - المندوب والتتبع: `set_driver_online_status`, `admin_assign_driver`, `release_order_assignment`, `record_driver_location`, `get_order_latest_location`.
  - الإشعارات: `unregister_device_token`.
  - المطابقة المالية: `reconcile_driver_balances`, `reconcile_store_balances`.
  - الإدارة: `admin_set_store_active`, `admin_update_fee_rule`, `admin_update_shamcash_settings`, `admin_update_driver_settings`, `admin_set_user_active`.

## 2. الإصلاحات الأمنية الحرجة
- **`supabase/functions/notify_push/index.ts`:**
  - إصلاح ثغرة **Fail-Open**: أصبح `Webhook` يُعيد `HTTP 500` عند غياب `NOTIFY_WEBHOOK_SECRET` بدلاً من تمرير الطلب.
  - إضافة مقارنة زمن ثابت (`timingSafeEqualStr`) لترويسة `x-webhook-secret`.
  - استبدال الرمز الثابت `FCM_ACCESS_TOKEN` بتجديد تلقائي لـ OAuth2 (RS256 JWT) عبر `FCM_SERVICE_ACCOUNT_JSON` مع تخزين مؤقت في الذاكرة.

## 3. حالة الاختبارات والبناء (بكل شفافية)
- **تم التحقق منها في بيئة العزل:** تطابق أسماء ومعاملات **27/27** دالة `RPC` بين Dart وSQL.
- **لم تُنفَّذ (الأدوات غير مثبتة في بيئة العزل):** `flutter pub get`، `flutter analyze`، `flutter test`، بناء ملف `APK`، اختبارات `pgTAP`، وسكربت التزامن `run_concurrency_tests.py`. لا يُدَّعى نجاح أي بناء أو اختبار لم يُشغَّل فعلياً.

## 4. المتبقي محلياً قبل `v4.0`
- توليد `android/` و`ios/` و`pubspec.lock` محلياً وبناء APK التجريبي.
- استبدال الاستدعاءات المحلية في `settings_screen.dart` و`app_state.dart` بالأساليب الجديدة داخل `SupabaseShamOrderRepository`.
- ربط `auth_send_otp` ببيانات مزوّد SMS السوري وتمرير `FCM_SERVICE_ACCOUNT_JSON` و`NOTIFY_WEBHOOK_SECRET` في `supabase secrets set`.
- إنشاء `Database Webhook` في لوحة Supabase على `INSERT` لجدول `public.notifications` مع ترويسة `x-webhook-secret`.
