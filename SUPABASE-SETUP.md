# دليل إعداد قاعدة البيانات السحابية — FRIENDS HUB (ملتقى الأصدقاء)

يعتمد تطبيق **FRIENDS HUB** على **Supabase** كقاعدة بيانات سحابية حقيقية (PostgreSQL + Authentication + Realtime + Storage + Row Level Security).
> **ملاحظة أمنية مهمة:** مستودع GitHub يحفظ ملفات الـ SQL والـ Migration فقط لتتبع البنية، ولا يعمل كقاعدة بيانات تشغيلية. لا تضع أبداً مفتاح `service_role` السري داخل المستودع العام أو داخل تطبيق Android.

---

## الخطوة 1: إنشاء مشروع Supabase مجاني (من الهاتف)
1. افتح المتصفح وانتقل إلى: https://supabase.com
2. سجّل الدخول (يمكنك الدخول بحساب GitHub مباشرة).
3. اضغط **New Project**.
4. اختر اسم المشروع: `friends-hub`
5. اختر كلمة مرور قوية لقاعدة البيانات واحفظها في مكان آمن.
6. اختر أقرب منطقة جغرافية (Region) مثل `Frankfurt (eu-central-1)` أو `London`.
7. اضغط **Create new project** وانتظر دقيقة حتى يصبح المشروع جاهزاً (Active).

---

## الخطوة 2: تشغيل ملفات SQL بالترتيب الصحيح
من القائمة الجانبية في لوحة Supabase افتح **SQL Editor** ثم اضغط **New query**، وقم بتشغيل الملفات الأربعة التالية **بالترتيب الدقيق**:

1. **`001_schema_tables.sql`**: ينشئ الجداول الستة عشر (`profiles`, `user_settings`, `groups`, `conversations`, `group_members`, `group_invites`, `group_join_requests`, `conversation_members`, `messages`, `message_attachments`, `message_reads`, `friendships`, `user_blocks`, `user_reports`, `notifications`, `push_tokens`) والفهارس والمشغلات التلقائية (Triggers).
2. **`002_rls_policies.sql`**: ينشئ دوال التحقق الآمنة (بدون تكرار لا نهائي RLS Recursion) ويفعّل سياسات **Row Level Security** الصارمة على جميع الجداول.
3. **`003_rpc_functions.sql`**: ينشئ دوال الخادم (Server-Side RPCs) للتحقق من رموز الدعوة وQR وإنشاء المجموعات وإدارة الصلاحيات والمحادثات الفردية وحالات التسليم والقراءة والبحث الآمن وحذف الحساب.
4. **`004_storage_and_realtime.sql`**: ينشئ حاويات التخزين (`avatars` العامة للصور الشخصية و`chat-attachments` **الخاصة والمحمية بـ RLS** للمرفقات) ويفعّل **Supabase Realtime** على الجداول الأساسية.

> تأكد بعد كل ملف من ظهور رسالة **Success. No rows returned** قبل الانتقال للملف التالي.

---

## الخطوة 3: إعداد المصادقة (Authentication)
1. من قائمة Supabase افتح **Authentication → Providers → Email**.
2. تأكد من تفعيل **Enable Email provider**.
3. للتحقق الفوري أثناء التجربة يمكنك التحكم بخيار **Confirm email**:
   - تفعيله يطلب تأكيد البريد الإلكتروني (موصى به للإنتاج).
   - تعطيله يسمح بالدخول الفوري فور إنشاء الحساب.

---

## الخطوة 4: جلب بيانات الاتصال العامة (Public Keys)
1. من قائمة Supabase افتح **Project Settings → API**.
2. انسخ القيمتين العامتين فقط:
   - **Project URL**: مثال `https://abcdefghijkl.supabase.co`
   - **anon public key**: يبدأ بـ `eyJhbGciOi...`
3. ⚠️ **تحذير:** لا تنسخ ولا تستخدم `service_role` في التطبيق أو في GitHub Actions.

---

## الخطوة 5: ربط التطبيق بـ Supabase (طريقتان)

### الطريقة الأسهل (تلقائياً داخل GitHub Secrets قبل بناء APK):
1. افتح مستودعك: `https://github.com/abdooleprince27-dotcom/friends-hub/settings/secrets/actions`
2. أضف السرّين التاليين (Repository secrets):
   - الاسم: `VITE_SUPABASE_URL` — القيمة: رابط Project URL
   - الاسم: `VITE_SUPABASE_ANON_KEY` — القيمة: مفتاح anon public
3. عند تشغيل بناء APK، سيتم حقنهما تلقائياً في `www/js/env-config.js` دون كشفهما في الكود العام.

### الطريقة البديلة (من داخل التطبيق مباشرة بعد التثبيت):
إذا بنيت التطبيق قبل إضافة Secrets، ستظهر لك عند أول تشغيل شاشة **إعداد قاعدة البيانات السحابية**؛ الصق فيها `Project URL` و`Anon Public Key` واضغط **حفظ واختبار الاتصال**.

---

## الخطوة 6 (اختيارية): تفعيل المكالمات (WebRTC TURN/STUN) وإشعارات Android Push (FCM)
- **المكالمات الصوتية والمرئية:** البنية الكاملة (WebRTC + Supabase Realtime Signaling) مدمجة في التطبيق، لكنها تبقى معطّلة بوضوح حتى تزود التطبيق ببيانات خادم STUN وTURN (عبر GitHub Secrets: `VITE_WEBRTC_STUN_URL`, `VITE_WEBRTC_TURN_URL`, `VITE_WEBRTC_TURN_USER`, `VITE_WEBRTC_TURN_PASS` أو من داخل صفحة الحساب → إعدادات المكالمات).
- **إشعارات الخلفية Android Push (FCM):** جدول `push_tokens` وجدول `notifications` جاهزان. لتشغيل Push عند إغلاق التطبيق تماماً، أنشئ مشروع Firebase وأضف `google-services.json` عبر Workflow خاص وSupabase Edge Function ترسل إلى FCM HTTP v1 API عند إدراج سجل في `notifications`.
