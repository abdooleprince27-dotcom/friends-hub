========================================================================
FRIENDS HUB (ملتقى الأصدقاء) — CONNECT. CHAT. SHARE.
دليل البناء والتثبيت الكامل من الهاتف فقط عبر GitHub Actions وSupabase
========================================================================

1) قائمة الملفات وعددها بالضبط داخل حزمة FRIENDS-HUB-apk-build.zip
------------------------------------------------------------------------
يحتوي الملف المضغوط على (13 ملفاً إجمالاً):

أ) ملفات الجذر المطلوب رفعها إلى مستودع GitHub (12 ملفاً في الجذر):
  1.  index.html
  2.  package.json
  3.  capacitor.config.json
  4.  app-files.zip              (يحتوي ملفات css/ وjs/ وassets/ وmanifest.json)
  5.  build-apk.yml.txt          (نسخة نصية لنسخ ولصق Workflow من الهاتف)
  6.  README-APK.txt             (هذا الدليل)
  7.  .env.example               (نموذج المتغيرات بدون أي مفاتيح سرية)
  8.  001_schema_tables.sql      (إنشاء الجداول والفهارس والمشغلات)
  9.  002_rls_policies.sql       (تفعيل سياسات الحماية RLS)
  10. 003_rpc_functions.sql      (دوال الخادم الآمنة للمجموعات وQR والمحادثات)
  11. 004_storage_and_realtime.sql (التخزين السحابي الخاص + Realtime)
  12. SUPABASE-SETUP.md          (دليل إعداد Supabase بالتفصيل)

ب) ملف الـ Workflow النظامي (ملف واحد داخل مجلد):
  13. .github/workflows/build-apk.yml

ملاحظة: جميع الملفات أصغر بكثير من حد 25MB المسموح به في GitHub.

========================================================================
2) طريقة إنشاء مستودع Public باسم friends-hub من الهاتف
------------------------------------------------------------------------
1. افتح المتصفح وسجّل الدخول إلى حسابك في GitHub:
   https://github.com/abdooleprince27-dotcom
2. اضغط علامة (+) في الأعلى ثم اختر New repository.
3. في خانة Repository name اكتب بالضبط: friends-hub
4. اختر Public.
5. فعّل خيار Add a README file (أو اتركه فارغاً ثم ارفع الملفات على فرع main).
6. اضغط Create repository.
   سيصبح رابط المستودع:
   https://github.com/abdooleprince27-dotcom/friends-hub

========================================================================
3) طريقة رفع الملفات من الهاتف
------------------------------------------------------------------------
1. فك ضغط الملف FRIENDS-HUB-apk-build.zip على هاتفك (باستخدام مدير الملفات أو ZArchiver).
2. افتح مستودعك في المتصفح:
   https://github.com/abdooleprince27-dotcom/friends-hub
3. اضغط زر Add file ثم Upload files.
4. اضغط choose your files وحدد ملفات الجذر الـ 12 المذكورة أعلاه دفعة واحدة
   (تأكد من تضمين index.html وpackage.json وcapacitor.config.json وapp-files.zip
   وملفات SQL الأربعة و.env.example وbuild-apk.yml.txt وREADME-APK.txt وSUPABASE-SETUP.md).
   ملاحظة: لا تحاول رفع مجلد .github من شاشة Upload files لأن متصفح الهاتف
   يتجاهل المجلدات المخفية؛ سننشئه مباشرة في الخطوة (6) عبر الرابط الجاهز.
5. في أسفل الصفحة اختر Commit directly to the main branch واضغط Commit changes.

========================================================================
4) طريقة إعداد Supabase وتشغيل ملفات SQL
------------------------------------------------------------------------
1. افتح https://supabase.com وأنشئ مشروعاً جديداً باسم friends-hub.
2. افتح SQL Editor → New query.
3. انسخ محتوى كل ملف SQL وشغّله (Run) بالترتيب التالي حصراً:
   - أولاً:  001_schema_tables.sql
   - ثانياً: 002_rls_policies.sql
   - ثالثاً: 003_rpc_functions.sql
   - رابعاً: 004_storage_and_realtime.sql
4. من Project Settings → API انسخ فقط:
   - Project URL
   - anon public key
   (تحذير: لا تنسخ ولا تشارك service_role أبداً).

========================================================================
5) طريقة إضافة بيانات الاتصال العامة إلى إعدادات المشروع
------------------------------------------------------------------------
لديك طريقتان (اختر ما يناسبك):
• الطريقة أ (مستحسنة — عبر GitHub Secrets):
  افتح: https://github.com/abdooleprince27-dotcom/friends-hub/settings/secrets/actions
  أضف Secret باسم VITE_SUPABASE_URL وقيمته رابط Project URL.
  أضف Secret باسم VITE_SUPABASE_ANON_KEY وقيمته مفتاح anon public.
  (اختيارياً لتفعيل المكالمات: VITE_WEBRTC_STUN_URL وVITE_WEBRTC_TURN_URL
  وVITE_WEBRTC_TURN_USER وVITE_WEBRTC_TURN_PASS).

• الطريقة ب (مباشرة داخل التطبيق):
  يمكنك بناء APK الآن، وعند فتح التطبيق على هاتفك سيطلب منك إدخال
  Project URL وAnon Public Key مرة واحدة ويحفظهما محلياً بأمان.

========================================================================
6) طريقة إنشاء ملف GitHub Actions Workflow من الهاتف
------------------------------------------------------------------------
1. افتح الرابط المباشر التالي من متصفح الهاتف:
   https://github.com/abdooleprince27-dotcom/friends-hub/new/main?filename=.github/workflows/build-apk.yml
2. افتح الملف build-apk.yml.txt على هاتفك وانسخ محتواه بالكامل (Select All -> Copy).
3. الصق المحتوى بالكامل في محرر GitHub في الصفحة المفتوحة.
4. اضغط زر Commit changes... في الأعلى.
5. تأكد من اختيار Commit directly to the main branch ثم اضغط Commit changes.

========================================================================
7) تشغيل البناء وتنزيل FRIENDS-HUB.apk وتثبيته على Android
------------------------------------------------------------------------
1. افتح تبويب Actions في مستودعك:
   https://github.com/abdooleprince27-dotcom/friends-hub/actions
2. سترى عملية بناء جارية باسم "Build FRIENDS HUB Android APK" (يمكنك أيضاً
   تشغيلها يدوياً بالضغط على اسم الـ Workflow ثم Run workflow).
3. انتظر من 3 إلى 6 دقائق حتى تتحول الدائرة إلى علامة صح خضراء (✓).
4. ارجع للصفحة الرئيسية للمستودع واضغط على Releases (أو افتح الرابط):
   https://github.com/abdooleprince27-dotcom/friends-hub/releases
5. افتح أحدث إصدار (مثال: FRIENDS HUB Build #1 بوسم build-1).
6. اضغط على قسم Assets.
7. اضغط على FRIENDS-HUB.apk لتنزيله على هاتفك
   (كما يتوفر كنسخة احتياطية داخل Artifacts في صفحة الـ Action).
8. افتح ملف FRIENDS-HUB.apk على هاتف Android ووافق على خيار
   "التثبيت من مصادر غير معروفة" عند الطلب، ثم اضغط تثبيت (Install).

========================================================================
8) طريقة التحقق من اتصال التطبيق بقاعدة البيانات
------------------------------------------------------------------------
1. افتح التطبيق وسجّل حساباً جديداً (أو سجّل الدخول).
2. اذهب إلى تبويب "الحساب" (👤) في الأسفل.
3. اضغط على "🩺 فحص الاتصال بقاعدة البيانات السحابية".
4. ستظهر لك نتيجة فحص حيّة لكل من:
   - المصادقة (Supabase Auth)
   - جدول profiles وسياسات RLS
   - جدول groups والمجموعات
   - دوال الخادم (SQL RPCs)
   - التخزين السحابي (Supabase Storage)
   - حالة المكالمات (WebRTC STUN/TURN)

========================================================================
9) طريقة معالجة أخطاء البناء في GitHub Actions
------------------------------------------------------------------------
- تأكد من رفع الملفات الأربعة الأساسية في الجذر:
  index.html و package.json و capacitor.config.json و app-files.zip
- تأكد من وجود صلاحية الكتابة في المستودع:
  Settings -> Actions -> General -> Workflow permissions -> Read and write permissions.
- إذا فشل البناء وظهرت خطوة حمراء (✗):
  افتح الخطوة الحمراء، وانسخ آخر 10 أسطر من السجل (Log) وأرسلها لي فوراً
  وسأحلل السبب وأعطيك الإصلاح الدقيق مباشرة.
========================================================================
