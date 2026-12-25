# ShamOrder v3.7 — ملخّص التنفيذ (المراحل M1–M10)

تم تطبيق حزمة التعديلات الأمنية والهندسية الكاملة كنسخة محدثة دون حذف أي بيانات من مناطق دمشق وريفها الـ 18:

## الترحيلات الجديدة (`supabase/migrations/`)
- `0007_data_integrity_and_audit.sql`: إخفاء `commission_rate` عن غير المخوّلين، منع تكرار `menu_item_id`، التحقق من ملكية `delivery_address_id` ومسار `receipt_path`، تفعيل `check_rate_limit` في `place_order`، وإضافة `write_audit_log`.
- `0008_auth_profile_hardening.sql`: دعم حسابات الموظفين/الإدارة عبر البريد الإلكتروني دون كسر قيد رقم الهاتف السوري للعملاء، وإضافة جدول `otp_request_logs`.
- `0009_authz_and_rls_hardening.sql`: إصلاح ثغرة تجاوز `NULL NOT IN (...)` عبر `public.require_role(...)` في كافة دوال `SECURITY DEFINER`، وحصر تعديل الإشعارات عبر `mark_notification_read`، ومنع موظف المطبخ من تعديل القائمة والأسعار.
- `0010_realtime_publications.sql`: تفعيل `supabase_realtime` لجداول الطلبات والتاريخ والدفعات والإشعارات والتتبع.
- `0011_order_state_machine.sql`: Trigger صارم يمنع أي انتقال غير قانوني لحالة الطلب على مستوى قاعدة البيانات.
- `0012_driver_assignment.sql`: فحص `is_online` وسقف العهدة `max_cash_limit_syp` وحد الطلبات النشطة `max_active_orders` في `claim_order`، مع دوال `set_driver_online_status` و`admin_assign_driver` و`release_order_assignment`.
- `0013_financial_reconciliation.sql`: حماية `complete_delivery` من إدراج `0` في `financial_transactions`، فهرس منع تكرار `receipt_ref`، ودالتي مطابقة الأرصدة `reconcile_driver_balances` و`reconcile_store_balances`.
- `0014_location_tracking.sql`: دوال `record_driver_location` (بمعدل مقيّد وحدود جغرافية لسوريا) و`get_order_latest_location`.
- `0015_notification_triggers.sql`: Trigger لإشعارات دورة حياة الطلب دون تسريب PII، ودالة `unregister_device_token`.
- `0016_admin_management_rpcs.sql`: دوال الإدارة المدققة (`admin_set_store_active`, `admin_update_fee_rule`, `admin_update_shamcash_settings`, `admin_update_driver_settings`, `admin_set_user_active`).

## Edge Functions (`supabase/functions/`)
- `auth_send_otp/index.ts`: تحقق من الصيغة السورية وتقييد المعدل (3/15 دقيقة لكل رقم).
- `notify_push/index.ts`: إرسال FCM HTTP v1 وحذف الرموز المنتهية.

## اختبارات وواجهة Flutter
- `supabase/tests/002_v37_security_and_integrity.sql`: اختبارات pgTAP تغطي M1–M10.
- `lib/services/error_mapper.dart`: رسائل عربية لأخطاء تحديد المعدل وسقف العهدة وانتقالات الحالة وتكرار الإيصالات.

## ملاحظات مهمة قبل الإطلاق
- لم تتوفر أدوات `flutter` أو `dart` أو `psql` داخل بيئة العزل، لذا يُرجى تشغيل `supabase db push` و`psql` للاختبارات و`flutter test` محلياً بعد ربط مشروع Supabase.
- يتطلب تفعيل `auth_send_otp` و`notify_push` ضبط الأسرار عبر `supabase secrets set` (`SMS_PROVIDER_URL`, `SMS_PROVIDER_API_KEY`, `FCM_PROJECT_ID`, `FCM_ACCESS_TOKEN`, `NOTIFY_WEBHOOK_SECRET`).
