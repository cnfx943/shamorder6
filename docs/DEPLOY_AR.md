# دليل النشر من Chrome فقط (بدون تثبيت أي برنامج)

الترتيب مهم. المدة التقريبية: 45 دقيقة.

## 0) ما تحتاجه
حساب Supabase، حساب GitHub، حساب Google Cloud (لمفتاح الخرائط). كلها مجانية للبدء.

## 1) إنشاء مشروع Supabase
1. supabase.com ← **New project**. اختر اسماً ومنطقة قريبة، واكتب **Database password** وخزّنه (ستحتاجه لاحقاً).
2. **Authentication ← Sign In / Providers ← Email**: عطّل **Confirm email** (كما طلبت: بلا تأكيد بريد).
3. (لدخول العملاء برمز OTP) **Providers ← Phone**: يتطلب مزوّد SMS يدعم سوريا. بدونه يعمل دخول الموظفين والتسجيل بالبريد فقط.
4. **Project Settings ← API**: انسخ **Project URL** و **anon public key**.
   `PROJECT_REF` هو الجزء الأول من الـ URL: `https://<PROJECT_REF>.supabase.co`.
5. من أيقونة حسابك ← **Account Preferences ← Access Tokens ← Generate new token**، وانسخه.

## 2) مفتاح Google Maps
Google Cloud Console ← مشروع جديد ← **APIs & Services ← Library ← Maps SDK for Android ← Enable**
← **Credentials ← Create API key**. قيّده لاحقاً (الخطوة 6) باسم الحزمة `com.shamorder.app` وبصمة SHA-1. فعّل الفوترة وضع حداً شهرياً للإنفاق.

## 3) رفع المشروع إلى GitHub
1. فك ضغط الملف على جهازك.
2. github.com ← **New repository** ← اختر **Private** (مهم) ← Create.
3. **uploading an existing file** ← اسحب **محتويات** المجلد (وليس المجلد نفسه) إلى الصفحة ← Commit changes.
   عدد الملفات أقل من 100 فيتم الرفع دفعة واحدة.
4. تأكد أن المسار `.github/workflows/` ظهر في المستودع وفيه 3 ملفات. إن لم يظهر (بعض المتصفحات تتجاهل المجلدات المخفية):
   **Add file ← Create new file**، اكتب في خانة الاسم `.github/workflows/build_android.yml`، والصق محتوى
   `docs/ci_workflows/build_android.yml`. كرر مع `create_keystore.yml` و `deploy_supabase.yml`.

## 4) إضافة الأسرار (Secrets)
المستودع ← **Settings ← Secrets and variables ← Actions ← New repository secret**. أنشئ:

| الاسم | القيمة |
|---|---|
| `SUPABASE_URL` | Project URL |
| `SUPABASE_ANON_KEY` | anon public key |
| `GOOGLE_MAPS_API_KEY` | مفتاح الخرائط |
| `SUPABASE_ACCESS_TOKEN` | توكن الحساب (الخطوة 1.5) |
| `SUPABASE_PROJECT_REF` | PROJECT_REF |
| `SUPABASE_DB_PASSWORD` | كلمة سر قاعدة البيانات |

**لا تضع أبداً مفتاح `service_role` في GitHub أو في التطبيق.**

## 5) نشر قاعدة البيانات والدوال
المستودع ← **Actions ← Deploy Supabase ← Run workflow**. ينفّذ الترحيلات 0001 إلى 0020 وينشر الدوال الأربع.
إن فشلت خطوة الترحيل: افتح Supabase ← **SQL Editor**، والصق محتوى `supabase/ALL_IN_ONE.sql` على **مشروع جديد فارغ** ثم Run.

بعدها في Supabase ← **Edge Functions ← Secrets** أضف ما تحتاجه الدوال (راجع `.env.example`):
`SMS_PROVIDER_URL`, `SMS_PROVIDER_API_KEY`, `NOTIFY_WEBHOOK_SECRET`, `FCM_SERVICE_ACCOUNT_JSON`.

## 6) مفتاح توقيع التطبيق (مرة واحدة)
1. **Actions ← Create Android signing key ← Run workflow**.
2. بعد اكتماله افتح التشغيل ← نزّل الـ artifact `shamorder-signing-key` ← افتح `SECRETS_TO_COPY.txt`.
3. أنشئ 4 أسرار بالقيم الموجودة فيه: `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`.
4. **احفظ ملف `shamorder-upload.jks` في مكان آمن خارج GitHub** (فقدانه يعني استحالة تحديث التطبيق على Google Play بنفس الهوية)، ثم احذف تشغيل الـ workflow من GitHub.
5. ارجع إلى Google Cloud وقيّد مفتاح الخرائط: Android apps ← الحزمة `com.shamorder.app` + بصمة SHA-1 المكتوبة في `SECRETS_TO_COPY.txt`. وإذا رفعت على Google Play مع Play App Signing، أضف أيضاً بصمة SHA-1 التي تعرضها لك Play Console.

## 7) بناء APK و AAB
**Actions ← Build ShamOrder Android ← Run workflow** (يعمل تلقائياً أيضاً عند كل رفع إلى main).
عند النجاح افتح **Releases** (يمين صفحة المستودع): ستجد `ShamOrder-release.apk` للتثبيت المباشر و `ShamOrder-release.aab` لرفعه إلى Google Play.
الفشل في الخطوة الأولى يعني سراً ناقصاً (الرسالة تسمّيه). التحليل والاختبارات غير مانعة افتراضياً؛ لجعلها مانعة شغّل البناء يدوياً واكتب `strict = true`.

## 8) أول حساب أدمن
سجّل حساباً من التطبيق، ثم في Supabase ← SQL Editor:
```sql
update public.profiles
set role = 'admin'
where id = (select id from auth.users where email = 'your@email.com');
```
(يعمل من المحرر لأنه ينفّذ بصلاحية المالك، أما من التطبيق فمحظور بعد الإصلاح 0020.)
باقي الموظفين يُنشأون من لوحة الأدمن داخل التطبيق.

## 9) تحقق نهائي
- Supabase ← Database ← Extensions: فعّل `pgtap` ثم شغّل ملفات `supabase/tests/*.sql` في SQL Editor، خصوصاً `005_profile_guard_v20.sql`.
- جرّب بحساب عميل: `update profiles set role='admin'` يجب أن يفشل.
- ثبّت الـ APK على هاتف حقيقي واختبر GPS والخريطة والكاميرا.
