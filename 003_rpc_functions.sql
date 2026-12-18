-- ============================================================================
-- FRIENDS HUB (ملتقى الأصدقاء) - Migration 003: Server-Side RPCs & Triggers
-- Run this file THIRD in Supabase SQL Editor.
-- All critical business rules (invites, permissions, joins, DMs, receipts)
-- are enforced on the PostgreSQL server.
-- ============================================================================

-- 1. Check username availability during signup
CREATE OR REPLACE FUNCTION public.check_username_available(p_username text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT NOT EXISTS (
        SELECT 1 FROM public.profiles WHERE lower(username) = lower(trim(p_username))
    );
$$;

-- 2. Resolve email from username for login (supports login by email OR username)
CREATE OR REPLACE FUNCTION public.resolve_login_email(p_identifier text)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
    v_ident text := lower(trim(p_identifier));
    v_email text;
BEGIN
    IF v_ident = '' THEN
        RETURN NULL;
    END IF;
    IF position('@' in v_ident) > 0 THEN
        RETURN v_ident;
    END IF;
    SELECT u.email INTO v_email
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE lower(p.username) = v_ident
    LIMIT 1;
    RETURN v_email;
END;
$$;

-- 3. Generate unique Group Number (FH-XXXXXX) & Cryptographic Invite Code
CREATE OR REPLACE FUNCTION public.generate_invite_code()
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
    v_code text;
BEGIN
    LOOP
        v_code := 'FH-' || upper(encode(gen_random_bytes(6), 'hex'));
        EXIT WHEN NOT EXISTS (SELECT 1 FROM public.group_invites WHERE code = v_code);
    END LOOP;
    RETURN v_code;
END;
$$;

CREATE OR REPLACE FUNCTION public.generate_group_number()
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
    v_num text;
BEGIN
    LOOP
        v_num := 'GRP-' || lpad(((abs(('x' || encode(gen_random_bytes(4), 'hex'))::bit(32)::int::bigint) % 900000) + 100000)::text, 6, '0');
        EXIT WHEN NOT EXISTS (SELECT 1 FROM public.groups WHERE group_number = v_num);
    END LOOP;
    RETURN v_num;
END;
$$;

-- 4. Create Group Securely (atomic group + conversation + owner member + initial invite)
CREATE OR REPLACE FUNCTION public.create_group_secure(
    p_name text,
    p_description text DEFAULT '',
    p_avatar_url text DEFAULT NULL,
    p_group_type text DEFAULT 'private',
    p_max_members integer DEFAULT 100,
    p_show_member_count boolean DEFAULT true
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid uuid := auth.uid();
    v_group_id uuid;
    v_conv_id uuid;
    v_group_num text;
    v_invite_code text;
    v_invite_id uuid;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required';
    END IF;
    IF char_length(trim(coalesce(p_name, ''))) < 2 THEN
        RAISE EXCEPTION 'اسم المجموعة يجب أن يحتوي على حرفين على الأقل';
    END IF;
    IF p_group_type NOT IN ('private', 'approval', 'code') THEN
        RAISE EXCEPTION 'نوع المجموعة غير صالح';
    END IF;

    v_group_num := public.generate_group_number();
    v_invite_code := public.generate_invite_code();

    INSERT INTO public.groups (
        group_number, name, description, avatar_url, owner_id,
        group_type, is_private, show_member_count_on_preview, max_members
    )
    VALUES (
        v_group_num, trim(p_name), coalesce(trim(p_description), ''), NULLIF(p_avatar_url, ''), v_uid,
        p_group_type, true, coalesce(p_show_member_count, true), greatest(2, least(coalesce(p_max_members, 100), 1000))
    )
    RETURNING id INTO v_group_id;

    INSERT INTO public.conversations (type, group_id, last_message_preview)
    VALUES ('group', v_group_id, 'تم إنشاء المجموعة')
    RETURNING id INTO v_conv_id;

    INSERT INTO public.group_members (group_id, user_id, role, added_by)
    VALUES (v_group_id, v_uid, 'owner', v_uid);

    INSERT INTO public.conversation_members (conversation_id, user_id)
    VALUES (v_conv_id, v_uid);

    INSERT INTO public.group_invites (group_id, code, created_by)
    VALUES (v_group_id, v_invite_code, v_uid)
    RETURNING id INTO v_invite_id;

    INSERT INTO public.messages (conversation_id, sender_id, message_type, content)
    VALUES (v_conv_id, v_uid, 'system', 'تم إنشاء المجموعة الخاصة بنجاح.');

    RETURN jsonb_build_object(
        'group_id', v_group_id,
        'conversation_id', v_conv_id,
        'group_number', v_group_num,
        'invite_id', v_invite_id,
        'invite_code', v_invite_code
    );
END;
$$;

-- 5. Create New Invite Link/Code with optional expiry & max uses
CREATE OR REPLACE FUNCTION public.create_group_invite(
    p_group_id uuid,
    p_expires_hours integer DEFAULT NULL,
    p_max_uses integer DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid uuid := auth.uid();
    v_code text;
    v_exp timestamptz := NULL;
    v_row public.group_invites;
BEGIN
    IF v_uid IS NULL OR NOT public.is_group_staff(p_group_id, v_uid) THEN
        RAISE EXCEPTION 'ليس لديك صلاحية إنشاء رمز دعوة لهذه المجموعة';
    END IF;
    IF p_expires_hours IS NOT NULL AND p_expires_hours > 0 THEN
        v_exp := now() + make_interval(hours => p_expires_hours);
    END IF;
    v_code := public.generate_invite_code();
    INSERT INTO public.group_invites (group_id, code, created_by, expires_at, max_uses)
    VALUES (p_group_id, v_code, v_uid, v_exp, CASE WHEN p_max_uses IS NOT NULL AND p_max_uses > 0 THEN p_max_uses ELSE NULL END)
    RETURNING * INTO v_row;

    RETURN to_jsonb(v_row);
END;
$$;

-- 6. Revoke Invite Code
CREATE OR REPLACE FUNCTION public.revoke_group_invite(p_invite_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_group_id uuid;
BEGIN
    SELECT group_id INTO v_group_id FROM public.group_invites WHERE id = p_invite_id;
    IF v_group_id IS NULL THEN
        RAISE EXCEPTION 'رمز الدعوة غير موجود';
    END IF;
    IF NOT public.is_group_staff(v_group_id, auth.uid()) THEN
        RAISE EXCEPTION 'ليس لديك صلاحية إبطال رمز الدعوة';
    END IF;
    UPDATE public.group_invites SET is_revoked = true WHERE id = p_invite_id;
    RETURN true;
END;
$$;

-- 7. Preview Group via Invite Code OR Group Number (NEVER leaks private data if invalid)
CREATE OR REPLACE FUNCTION public.preview_group_invite(p_code_or_number text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid uuid := auth.uid();
    v_clean text := upper(trim(coalesce(p_code_or_number, '')));
    v_invite public.group_invites;
    v_group public.groups;
    v_member_count integer;
    v_already_member boolean;
    v_pending boolean;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required';
    END IF;

    -- Extract code if full deep link was scanned from QR (e.g. friendshub://join/FH-XXXX)
    IF position('/JOIN/' in v_clean) > 0 THEN
        v_clean := split_part(v_clean, '/JOIN/', 2);
    END IF;

    -- Try invite code first
    SELECT * INTO v_invite
    FROM public.group_invites
    WHERE upper(code) = v_clean
    LIMIT 1;

    IF v_invite.id IS NOT NULL THEN
        IF v_invite.is_revoked THEN
            RETURN jsonb_build_object('valid', false, 'error', 'تم إبطال رمز الدعوة هذا');
        END IF;
        IF v_invite.expires_at IS NOT NULL AND v_invite.expires_at < now() THEN
            RETURN jsonb_build_object('valid', false, 'error', 'انتهت صلاحية رمز الدعوة');
        END IF;
        IF v_invite.max_uses IS NOT NULL AND v_invite.use_count >= v_invite.max_uses THEN
            RETURN jsonb_build_object('valid', false, 'error', 'تم استنفاد الحد الأقصى لاستخدام هذه الدعوة');
        END IF;
        SELECT * INTO v_group FROM public.groups WHERE id = v_invite.group_id;
    ELSE
        -- Fallback: group_number lookup ONLY allowed for 'approval' or 'code' groups (never strictly 'private' groups)
        SELECT * INTO v_group
        FROM public.groups
        WHERE upper(group_number) = v_clean
          AND group_type IN ('approval', 'code')
        LIMIT 1;
    END IF;

    IF v_group.id IS NULL THEN
        RETURN jsonb_build_object('valid', false, 'error', 'لم يتم العثور على مجموعة صالحة بهذا الرمز أو الرقم');
    END IF;

    SELECT count(*) INTO v_member_count FROM public.group_members WHERE group_id = v_group.id;
    v_already_member := public.is_group_member(v_group.id, v_uid);
    SELECT EXISTS (
        SELECT 1 FROM public.group_join_requests
        WHERE group_id = v_group.id AND user_id = v_uid AND status = 'pending'
    ) INTO v_pending;

    RETURN jsonb_build_object(
        'valid', true,
        'group_id', v_group.id,
        'name', v_group.name,
        'avatar_url', v_group.avatar_url,
        'group_type', v_group.group_type,
        'member_count', CASE WHEN v_group.show_member_count_on_preview THEN v_member_count ELSE NULL END,
        'max_members', v_group.max_members,
        'is_full', v_member_count >= v_group.max_members,
        'already_member', v_already_member,
        'pending_request', v_pending,
        'requires_approval', (v_group.group_type = 'approval')
    );
END;
$$;

-- 8. Join Group via Invite Code / Group Number (server-side validation & approval workflow)
CREATE OR REPLACE FUNCTION public.join_group_by_invite(
    p_code_or_number text,
    p_request_message text DEFAULT ''
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid uuid := auth.uid();
    v_clean text := upper(trim(coalesce(p_code_or_number, '')));
    v_invite public.group_invites;
    v_group public.groups;
    v_conv_id uuid;
    v_member_count integer;
    v_user_name text;
    v_admin_rec record;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required';
    END IF;

    IF position('/JOIN/' in v_clean) > 0 THEN
        v_clean := split_part(v_clean, '/JOIN/', 2);
    END IF;

    SELECT * INTO v_invite FROM public.group_invites WHERE upper(code) = v_clean FOR UPDATE;

    IF v_invite.id IS NOT NULL THEN
        IF v_invite.is_revoked THEN
            RAISE EXCEPTION 'تم إبطال رمز الدعوة هذا';
        END IF;
        IF v_invite.expires_at IS NOT NULL AND v_invite.expires_at < now() THEN
            RAISE EXCEPTION 'انتهت صلاحية رمز الدعوة';
        END IF;
        IF v_invite.max_uses IS NOT NULL AND v_invite.use_count >= v_invite.max_uses THEN
            RAISE EXCEPTION 'تم استنفاد عدد مرات استخدام هذه الدعوة';
        END IF;
        SELECT * INTO v_group FROM public.groups WHERE id = v_invite.group_id;
    ELSE
        SELECT * INTO v_group
        FROM public.groups
        WHERE upper(group_number) = v_clean
          AND group_type IN ('approval', 'code')
        LIMIT 1;
    END IF;

    IF v_group.id IS NULL THEN
        RAISE EXCEPTION 'رمز الدعوة أو رقم المجموعة غير صالح';
    END IF;

    SELECT id INTO v_conv_id FROM public.conversations WHERE group_id = v_group.id;

    IF public.is_group_member(v_group.id, v_uid) THEN
        RETURN jsonb_build_object('status', 'already_member', 'group_id', v_group.id, 'conversation_id', v_conv_id);
    END IF;

    SELECT count(*) INTO v_member_count FROM public.group_members WHERE group_id = v_group.id;
    IF v_member_count >= v_group.max_members THEN
        RAISE EXCEPTION 'المجموعة ممتلئة ولا تقبل أعضاء جدداً حالياً';
    END IF;

    SELECT full_name INTO v_user_name FROM public.profiles WHERE id = v_uid;

    -- Approval-required group
    IF v_group.group_type = 'approval' THEN
        INSERT INTO public.group_join_requests (group_id, user_id, invite_id, message, status)
        VALUES (v_group.id, v_uid, v_invite.id, left(coalesce(p_request_message, ''), 250), 'pending')
        ON CONFLICT DO NOTHING;

        FOR v_admin_rec IN
            SELECT user_id FROM public.group_members
            WHERE group_id = v_group.id AND role IN ('owner', 'admin', 'moderator')
        LOOP
            INSERT INTO public.notifications (user_id, actor_id, type, title, body, data, dedupe_key)
            VALUES (
                v_admin_rec.user_id, v_uid, 'join_request',
                'طلب انضمام جديد',
                coalesce(v_user_name, 'مستخدم') || ' يطلب الانضمام إلى ' || v_group.name,
                jsonb_build_object('group_id', v_group.id),
                'join_req:' || v_group.id::text || ':' || v_uid::text || ':' || v_admin_rec.user_id::text
            )
            ON CONFLICT (dedupe_key) DO NOTHING;
        END LOOP;

        RETURN jsonb_build_object('status', 'pending_approval', 'group_id', v_group.id, 'group_name', v_group.name);
    END IF;

    -- Direct join ('private' with valid invite, or 'code')
    IF v_invite.id IS NOT NULL THEN
        UPDATE public.group_invites SET use_count = use_count + 1 WHERE id = v_invite.id;
    END IF;

    INSERT INTO public.group_members (group_id, user_id, role)
    VALUES (v_group.id, v_uid, 'member')
    ON CONFLICT (group_id, user_id) DO NOTHING;

    INSERT INTO public.conversation_members (conversation_id, user_id)
    VALUES (v_conv_id, v_uid)
    ON CONFLICT (conversation_id, user_id) DO NOTHING;

    INSERT INTO public.messages (conversation_id, sender_id, message_type, content)
    VALUES (v_conv_id, v_uid, 'system', 'انضم ' || coalesce(v_user_name, 'عضو جديد') || ' إلى المجموعة.');

    RETURN jsonb_build_object(
        'status', 'joined',
        'group_id', v_group.id,
        'conversation_id', v_conv_id,
        'group_name', v_group.name
    );
END;
$$;

-- 9. Review Join Request (Approve / Reject)
CREATE OR REPLACE FUNCTION public.review_join_request(p_request_id uuid, p_decision text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid uuid := auth.uid();
    v_req public.group_join_requests;
    v_group public.groups;
    v_conv_id uuid;
    v_member_count integer;
    v_target_name text;
BEGIN
    IF p_decision NOT IN ('approved', 'rejected') THEN
        RAISE EXCEPTION 'قرار غير صالح';
    END IF;

    SELECT * INTO v_req FROM public.group_join_requests WHERE id = p_request_id FOR UPDATE;
    IF v_req.id IS NULL OR v_req.status <> 'pending' THEN
        RAISE EXCEPTION 'طلب الانضمام غير موجود أو تمت معالجته مسبقاً';
    END IF;

    IF NOT public.is_group_staff(v_req.group_id, v_uid) THEN
        RAISE EXCEPTION 'ليس لديك صلاحية مراجعة طلبات الانضمام';
    END IF;

    SELECT * INTO v_group FROM public.groups WHERE id = v_req.group_id;
    SELECT id INTO v_conv_id FROM public.conversations WHERE group_id = v_group.id;

    UPDATE public.group_join_requests
    SET status = p_decision, reviewed_by = v_uid, reviewed_at = now()
    WHERE id = p_request_id;

    IF p_decision = 'approved' THEN
        SELECT count(*) INTO v_member_count FROM public.group_members WHERE group_id = v_group.id;
        IF v_member_count >= v_group.max_members THEN
            RAISE EXCEPTION 'المجموعة ممتلئة';
        END IF;

        IF v_req.invite_id IS NOT NULL THEN
            UPDATE public.group_invites SET use_count = use_count + 1 WHERE id = v_req.invite_id;
        END IF;

        INSERT INTO public.group_members (group_id, user_id, role, added_by)
        VALUES (v_group.id, v_req.user_id, 'member', v_uid)
        ON CONFLICT (group_id, user_id) DO NOTHING;

        INSERT INTO public.conversation_members (conversation_id, user_id)
        VALUES (v_conv_id, v_req.user_id)
        ON CONFLICT (conversation_id, user_id) DO NOTHING;

        SELECT full_name INTO v_target_name FROM public.profiles WHERE id = v_req.user_id;
        INSERT INTO public.messages (conversation_id, sender_id, message_type, content)
        VALUES (v_conv_id, v_uid, 'system', 'تمت الموافقة على انضمام ' || coalesce(v_target_name, 'عضو') || '.');

        INSERT INTO public.notifications (user_id, actor_id, type, title, body, data, dedupe_key)
        VALUES (
            v_req.user_id, v_uid, 'join_approved',
            'تم قبول طلب انضمامك',
            'أصبحت الآن عضواً في مجموعة ' || v_group.name,
            jsonb_build_object('group_id', v_group.id, 'conversation_id', v_conv_id),
            'join_approved:' || p_request_id::text
        )
        ON CONFLICT (dedupe_key) DO NOTHING;
    END IF;

    RETURN jsonb_build_object('status', p_decision, 'group_id', v_group.id);
END;
$$;

-- 10. Manage Group Members (add / remove / promote / leave) with strict server-side role enforcement
CREATE OR REPLACE FUNCTION public.manage_group_member(
    p_group_id uuid,
    p_target_user_id uuid,
    p_action text,
    p_new_role text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid uuid := auth.uid();
    v_actor_role text;
    v_target_role text;
    v_conv_id uuid;
    v_group_name text;
    v_target_name text;
    v_max_members integer;
    v_member_count integer;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required';
    END IF;

    v_actor_role := public.get_group_role(p_group_id, v_uid);
    v_target_role := public.get_group_role(p_group_id, p_target_user_id);
    SELECT name, max_members INTO v_group_name, v_max_members FROM public.groups WHERE id = p_group_id;
    SELECT id INTO v_conv_id FROM public.conversations WHERE group_id = p_group_id;
    SELECT full_name INTO v_target_name FROM public.profiles WHERE id = p_target_user_id;

    IF v_actor_role IS NULL THEN
        RAISE EXCEPTION 'أنت لست عضواً في هذه المجموعة';
    END IF;

    IF p_action = 'leave' THEN
        IF v_actor_role = 'owner' THEN
            RAISE EXCEPTION 'لا يمكن لمالك المجموعة المغادرة قبل حذف المجموعة';
        END IF;
        DELETE FROM public.group_members WHERE group_id = p_group_id AND user_id = v_uid;
        DELETE FROM public.conversation_members WHERE conversation_id = v_conv_id AND user_id = v_uid;
        INSERT INTO public.messages (conversation_id, sender_id, message_type, content)
        VALUES (v_conv_id, v_uid, 'system', 'غادر ' || coalesce(v_target_name, 'عضو') || ' المجموعة.');
        RETURN jsonb_build_object('ok', true, 'action', 'left');

    ELSIF p_action = 'add' THEN
        IF v_actor_role NOT IN ('owner', 'admin', 'moderator') THEN
            RAISE EXCEPTION 'ليس لديك صلاحية إضافة أعضاء';
        END IF;
        IF public.is_blocked_between(v_uid, p_target_user_id) THEN
            RAISE EXCEPTION 'لا يمكن إضافة هذا المستخدم';
        END IF;
        SELECT count(*) INTO v_member_count FROM public.group_members WHERE group_id = p_group_id;
        IF v_member_count >= v_max_members THEN
            RAISE EXCEPTION 'المجموعة ممتلئة';
        END IF;
        INSERT INTO public.group_members (group_id, user_id, role, added_by)
        VALUES (p_group_id, p_target_user_id, 'member', v_uid)
        ON CONFLICT (group_id, user_id) DO NOTHING;
        INSERT INTO public.conversation_members (conversation_id, user_id)
        VALUES (v_conv_id, p_target_user_id)
        ON CONFLICT (conversation_id, user_id) DO NOTHING;
        INSERT INTO public.notifications (user_id, actor_id, type, title, body, data)
        VALUES (
            p_target_user_id, v_uid, 'group_invite',
            'تمت إضافتك إلى مجموعة',
            'تمت إضافتك إلى مجموعة ' || v_group_name,
            jsonb_build_object('group_id', p_group_id, 'conversation_id', v_conv_id)
        );
        RETURN jsonb_build_object('ok', true, 'action', 'added');

    ELSIF p_action = 'remove' THEN
        IF v_actor_role NOT IN ('owner', 'admin') THEN
            RAISE EXCEPTION 'ليس لديك صلاحية إزالة أعضاء';
        END IF;
        IF v_target_role = 'owner' OR (v_target_role = 'admin' AND v_actor_role <> 'owner') THEN
            RAISE EXCEPTION 'لا تملك صلاحية إزالة هذا العضو';
        END IF;
        DELETE FROM public.group_members WHERE group_id = p_group_id AND user_id = p_target_user_id;
        DELETE FROM public.conversation_members WHERE conversation_id = v_conv_id AND user_id = p_target_user_id;
        INSERT INTO public.messages (conversation_id, sender_id, message_type, content)
        VALUES (v_conv_id, v_uid, 'system', 'تمت إزالة ' || coalesce(v_target_name, 'عضو') || ' من المجموعة.');
        INSERT INTO public.notifications (user_id, actor_id, type, title, body, data)
        VALUES (
            p_target_user_id, v_uid, 'removed_from_group',
            'تمت إزالتك من مجموعة',
            'تمت إزالتك من مجموعة ' || v_group_name,
            jsonb_build_object('group_id', p_group_id)
        );
        RETURN jsonb_build_object('ok', true, 'action', 'removed');

    ELSIF p_action = 'promote' THEN
        IF p_new_role NOT IN ('admin', 'moderator', 'member') THEN
            RAISE EXCEPTION 'دور غير صالح';
        END IF;
        IF v_target_role = 'owner' THEN
            RAISE EXCEPTION 'لا يمكن تغيير دور مالك المجموعة';
        END IF;
        IF p_new_role = 'admin' AND v_actor_role <> 'owner' THEN
            RAISE EXCEPTION 'فقط مالك المجموعة يمكنه تعيين مسؤولين';
        END IF;
        IF v_actor_role NOT IN ('owner', 'admin') THEN
            RAISE EXCEPTION 'ليس لديك صلاحية تعديل أدوار الأعضاء';
        END IF;
        UPDATE public.group_members SET role = p_new_role
        WHERE group_id = p_group_id AND user_id = p_target_user_id;
        RETURN jsonb_build_object('ok', true, 'action', 'role_updated', 'role', p_new_role);

    ELSE
        RAISE EXCEPTION 'إجراء غير معروف';
    END IF;
END;
$$;

-- 11. Delete Group (Owner only)
CREATE OR REPLACE FUNCTION public.delete_group_secure(p_group_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.groups WHERE id = p_group_id AND owner_id = auth.uid()) THEN
        RAISE EXCEPTION 'فقط مالك المجموعة يمكنه حذفها';
    END IF;
    DELETE FROM public.groups WHERE id = p_group_id;
    RETURN true;
END;
$$;

-- 12. Get or Create 1-on-1 Direct Message Conversation
CREATE OR REPLACE FUNCTION public.get_or_create_dm(p_friend_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid uuid := auth.uid();
    v_key text;
    v_conv_id uuid;
BEGIN
    IF v_uid IS NULL OR p_friend_id IS NULL OR v_uid = p_friend_id THEN
        RAISE EXCEPTION 'معرّف الصديق غير صالح';
    END IF;
    IF public.is_blocked_between(v_uid, p_friend_id) THEN
        RAISE EXCEPTION 'لا يمكن بدء محادثة مع هذا المستخدم بسبب الحظر';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM public.friendships
        WHERE status = 'accepted'
          AND ((requester_id = v_uid AND addressee_id = p_friend_id)
            OR (requester_id = p_friend_id AND addressee_id = v_uid))
    ) THEN
        RAISE EXCEPTION 'يجب أن تكونا أصدقاء لبدء محادثة فردية';
    END IF;

    v_key := least(v_uid::text, p_friend_id::text) || ':' || greatest(v_uid::text, p_friend_id::text);
    SELECT id INTO v_conv_id FROM public.conversations WHERE dm_key = v_key;

    IF v_conv_id IS NULL THEN
        INSERT INTO public.conversations (type, dm_key, last_message_preview)
        VALUES ('direct', v_key, 'بدء محادثة جديدة')
        RETURNING id INTO v_conv_id;

        INSERT INTO public.conversation_members (conversation_id, user_id)
        VALUES (v_conv_id, v_uid), (v_conv_id, p_friend_id)
        ON CONFLICT DO NOTHING;
    END IF;

    RETURN v_conv_id;
END;
$$;

-- 13. Authentic Delivery & Read Receipt RPCs
CREATE OR REPLACE FUNCTION public.mark_messages_delivered(p_conversation_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid uuid := auth.uid();
    v_count integer := 0;
BEGIN
    IF v_uid IS NULL OR NOT public.is_conversation_member(p_conversation_id, v_uid) THEN
        RETURN 0;
    END IF;
    INSERT INTO public.message_reads (message_id, conversation_id, user_id, delivered_at)
    SELECT m.id, m.conversation_id, v_uid, now()
    FROM public.messages m
    WHERE m.conversation_id = p_conversation_id
      AND m.sender_id IS DISTINCT FROM v_uid
      AND NOT EXISTS (
          SELECT 1 FROM public.message_reads r
          WHERE r.message_id = m.id AND r.user_id = v_uid
      )
    ON CONFLICT (message_id, user_id) DO NOTHING;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN v_count;
END;
$$;

CREATE OR REPLACE FUNCTION public.mark_messages_read(p_conversation_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid uuid := auth.uid();
    v_count integer := 0;
BEGIN
    IF v_uid IS NULL OR NOT public.is_conversation_member(p_conversation_id, v_uid) THEN
        RETURN 0;
    END IF;

    INSERT INTO public.message_reads (message_id, conversation_id, user_id, delivered_at, read_at)
    SELECT m.id, m.conversation_id, v_uid, now(), now()
    FROM public.messages m
    WHERE m.conversation_id = p_conversation_id
      AND m.sender_id IS DISTINCT FROM v_uid
    ON CONFLICT (message_id, user_id)
    DO UPDATE SET read_at = COALESCE(public.message_reads.read_at, now());
    GET DIAGNOSTICS v_count = ROW_COUNT;

    UPDATE public.conversation_members
    SET unread_count = 0, last_read_at = now()
    WHERE conversation_id = p_conversation_id AND user_id = v_uid;

    RETURN v_count;
END;
$$;

-- 14. Privacy-Safe Username Search (never exposes private details or blocked accounts)
CREATE OR REPLACE FUNCTION public.search_users_public(p_query text)
RETURNS TABLE (
    id uuid,
    username text,
    full_name text,
    avatar_url text,
    bio text,
    is_online boolean,
    last_seen timestamptz,
    allow_friend_requests boolean,
    friendship_status text,
    friendship_id uuid,
    is_requester boolean
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT
        p.id,
        p.username,
        p.full_name,
        p.avatar_url,
        p.bio,
        CASE WHEN coalesce(s.show_online_status, true) THEN p.is_online ELSE false END AS is_online,
        CASE WHEN coalesce(s.show_last_seen, true) THEN p.last_seen ELSE NULL END AS last_seen,
        coalesce(s.allow_friend_requests, true) AS allow_friend_requests,
        f.status AS friendship_status,
        f.id AS friendship_id,
        (f.requester_id = auth.uid()) AS is_requester
    FROM public.profiles p
    LEFT JOIN public.user_settings s ON s.user_id = p.id
    LEFT JOIN public.friendships f
        ON (f.requester_id = auth.uid() AND f.addressee_id = p.id)
        OR (f.requester_id = p.id AND f.addressee_id = auth.uid())
    WHERE auth.uid() IS NOT NULL
      AND p.id <> auth.uid()
      AND char_length(trim(coalesce(p_query, ''))) >= 2
      AND (lower(p.username) LIKE '%' || lower(trim(p_query)) || '%'
           OR lower(p.full_name) LIKE '%' || lower(trim(p_query)) || '%')
      AND NOT public.is_blocked_between(auth.uid(), p.id)
    ORDER BY (lower(p.username) = lower(trim(p_query))) DESC, p.username ASC
    LIMIT 20;
$$;

-- 15. Delete Own Account Securely
CREATE OR REPLACE FUNCTION public.delete_my_account()
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
    v_uid uuid := auth.uid();
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required';
    END IF;
    -- Cleanly remove auth user (cascades profile, settings, memberships, owned groups)
    DELETE FROM auth.users WHERE id = v_uid;
    RETURN true;
END;
$$;

-- 16. Automatic Message Trigger: update conversation preview, unread counts, and notifications
CREATE OR REPLACE FUNCTION public.handle_new_message()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_conv public.conversations;
    v_sender_name text;
    v_group_name text;
    v_preview text;
    v_member record;
    v_notif_type text;
    v_title text;
    v_reply_sender uuid;
BEGIN
    SELECT * INTO v_conv FROM public.conversations WHERE id = NEW.conversation_id;
    SELECT full_name INTO v_sender_name FROM public.profiles WHERE id = NEW.sender_id;

    v_preview := CASE NEW.message_type
        WHEN 'image' THEN '📷 صورة'
        WHEN 'video' THEN '🎬 فيديو'
        WHEN 'voice' THEN '🎙️ رسالة صوتية'
        WHEN 'audio' THEN '🎵 ملف صوتي'
        WHEN 'file' THEN '📎 ملف مرفق'
        ELSE left(coalesce(NEW.content, ''), 120)
    END;

    UPDATE public.conversations
    SET last_message_at = NEW.created_at,
        last_message_preview = v_preview
    WHERE id = NEW.conversation_id;

    IF NEW.message_type = 'system' THEN
        RETURN NEW;
    END IF;

    UPDATE public.conversation_members
    SET unread_count = unread_count + 1
    WHERE conversation_id = NEW.conversation_id
      AND user_id IS DISTINCT FROM NEW.sender_id;

    IF v_conv.type = 'group' THEN
        SELECT name INTO v_group_name FROM public.groups WHERE id = v_conv.group_id;
    END IF;

    IF NEW.reply_to_id IS NOT NULL THEN
        SELECT sender_id INTO v_reply_sender FROM public.messages WHERE id = NEW.reply_to_id;
    END IF;

    FOR v_member IN
        SELECT cm.user_id, cm.muted_until, coalesce(us.notifications_enabled, true) AS notif_on
        FROM public.conversation_members cm
        LEFT JOIN public.user_settings us ON us.user_id = cm.user_id
        WHERE cm.conversation_id = NEW.conversation_id
          AND cm.user_id IS DISTINCT FROM NEW.sender_id
    LOOP
        IF v_member.notif_on AND (v_member.muted_until IS NULL OR v_member.muted_until < now()) THEN
            IF v_member.user_id = ANY(NEW.mentions) THEN
                v_notif_type := 'mention';
                v_title := coalesce(v_sender_name, 'مستخدم') || ' ذكرك في ' || coalesce(v_group_name, 'محادثة');
            ELSIF v_reply_sender IS NOT NULL AND v_member.user_id = v_reply_sender THEN
                v_notif_type := 'reply';
                v_title := coalesce(v_sender_name, 'مستخدم') || ' رد على رسالتك';
            ELSIF v_conv.type = 'direct' THEN
                v_notif_type := 'private_message';
                v_title := coalesce(v_sender_name, 'رسالة خاصة');
            ELSE
                v_notif_type := 'new_message';
                v_title := coalesce(v_group_name, 'مجموعة') || ' • ' || coalesce(v_sender_name, '');
            END IF;

            INSERT INTO public.notifications (user_id, actor_id, type, title, body, data, dedupe_key)
            VALUES (
                v_member.user_id,
                NEW.sender_id,
                v_notif_type,
                v_title,
                v_preview,
                jsonb_build_object('conversation_id', NEW.conversation_id, 'message_id', NEW.id, 'group_id', v_conv.group_id),
                'msg:' || NEW.id::text || ':' || v_member.user_id::text
            )
            ON CONFLICT (dedupe_key) DO NOTHING;
        END IF;
    END LOOP;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_after_message_insert ON public.messages;
CREATE TRIGGER trg_after_message_insert
    AFTER INSERT ON public.messages
    FOR EACH ROW EXECUTE FUNCTION public.handle_new_message();

-- 17. Friendship Notifications Trigger
CREATE OR REPLACE FUNCTION public.handle_friendship_notifications()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_actor_name text;
BEGIN
    IF TG_OP = 'INSERT' AND NEW.status = 'pending' THEN
        SELECT full_name INTO v_actor_name FROM public.profiles WHERE id = NEW.requester_id;
        INSERT INTO public.notifications (user_id, actor_id, type, title, body, data, dedupe_key)
        VALUES (
            NEW.addressee_id, NEW.requester_id, 'friend_request',
            'طلب صداقة جديد',
            coalesce(v_actor_name, 'مستخدم') || ' أرسل لك طلب صداقة',
            jsonb_build_object('friendship_id', NEW.id),
            'fr_req:' || NEW.id::text
        )
        ON CONFLICT (dedupe_key) DO NOTHING;
    ELSIF TG_OP = 'UPDATE' AND OLD.status = 'pending' AND NEW.status = 'accepted' THEN
        SELECT full_name INTO v_actor_name FROM public.profiles WHERE id = NEW.addressee_id;
        INSERT INTO public.notifications (user_id, actor_id, type, title, body, data, dedupe_key)
        VALUES (
            NEW.requester_id, NEW.addressee_id, 'friend_accepted',
            'تم قبول طلب الصداقة',
            coalesce(v_actor_name, 'صديقك') || ' قبل طلب صداقتك',
            jsonb_build_object('friendship_id', NEW.id),
            'fr_acc:' || NEW.id::text
        )
        ON CONFLICT (dedupe_key) DO NOTHING;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_friendship_notifications ON public.friendships;
CREATE TRIGGER trg_friendship_notifications
    AFTER INSERT OR UPDATE ON public.friendships
    FOR EACH ROW EXECUTE FUNCTION public.handle_friendship_notifications();

-- 18. Get My Blocked Users List (so blocker can view & unblock)
CREATE OR REPLACE FUNCTION public.get_my_blocked_users()
RETURNS TABLE (
    block_id uuid,
    blocked_id uuid,
    username text,
    full_name text,
    avatar_url text,
    created_at timestamptz
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT b.id, b.blocked_id, p.username, p.full_name, p.avatar_url, b.created_at
    FROM public.user_blocks b
    JOIN public.profiles p ON p.id = b.blocked_id
    WHERE b.blocker_id = auth.uid()
    ORDER BY b.created_at DESC;
$$;

-- Explicit RPC Execute Permissions (Principle of Least Privilege)
GRANT EXECUTE ON FUNCTION public.check_username_available(text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.resolve_login_email(text) TO anon, authenticated;

REVOKE ALL ON FUNCTION public.create_group_secure(text, text, text, text, integer, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_group_secure(text, text, text, text, integer, boolean) TO authenticated;

REVOKE ALL ON FUNCTION public.create_group_invite(uuid, integer, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_group_invite(uuid, integer, integer) TO authenticated;

REVOKE ALL ON FUNCTION public.revoke_group_invite(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.revoke_group_invite(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.preview_group_invite(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.preview_group_invite(text) TO authenticated;

REVOKE ALL ON FUNCTION public.join_group_by_invite(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.join_group_by_invite(text, text) TO authenticated;

REVOKE ALL ON FUNCTION public.review_join_request(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_join_request(uuid, text) TO authenticated;

REVOKE ALL ON FUNCTION public.manage_group_member(uuid, uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.manage_group_member(uuid, uuid, text, text) TO authenticated;

REVOKE ALL ON FUNCTION public.delete_group_secure(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_group_secure(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.get_or_create_dm(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_or_create_dm(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.mark_messages_delivered(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mark_messages_delivered(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.mark_messages_read(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mark_messages_read(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.search_users_public(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.search_users_public(text) TO authenticated;

REVOKE ALL ON FUNCTION public.delete_my_account() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_my_account() TO authenticated;

REVOKE ALL ON FUNCTION public.get_my_blocked_users() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_blocked_users() TO authenticated;
