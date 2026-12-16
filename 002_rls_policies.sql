-- ============================================================================
-- FRIENDS HUB (ملتقى الأصدقاء) - Migration 002: Security Helpers & Strict RLS
-- Run this file SECOND in Supabase SQL Editor.
-- ============================================================================

-- SECURITY DEFINER helper functions prevent infinite RLS recursion
CREATE OR REPLACE FUNCTION public.is_group_member(p_group_id uuid, p_user_id uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.group_members
        WHERE group_id = p_group_id AND user_id = p_user_id
    );
$$;

CREATE OR REPLACE FUNCTION public.get_group_role(p_group_id uuid, p_user_id uuid DEFAULT auth.uid())
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT role FROM public.group_members
    WHERE group_id = p_group_id AND user_id = p_user_id
    LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.is_group_admin(p_group_id uuid, p_user_id uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.group_members
        WHERE group_id = p_group_id AND user_id = p_user_id AND role IN ('owner', 'admin')
    );
$$;

CREATE OR REPLACE FUNCTION public.is_group_staff(p_group_id uuid, p_user_id uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.group_members
        WHERE group_id = p_group_id AND user_id = p_user_id AND role IN ('owner', 'admin', 'moderator')
    );
$$;

CREATE OR REPLACE FUNCTION public.is_conversation_member(p_conversation_id uuid, p_user_id uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.conversation_members
        WHERE conversation_id = p_conversation_id AND user_id = p_user_id
    );
$$;

CREATE OR REPLACE FUNCTION public.is_blocked_between(p_user_a uuid, p_user_b uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.user_blocks
        WHERE (blocker_id = p_user_a AND blocked_id = p_user_b)
           OR (blocker_id = p_user_b AND blocked_id = p_user_a)
    );
$$;

CREATE OR REPLACE FUNCTION public.shares_relationship_with(p_other_user_id uuid, p_user_id uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT p_other_user_id = p_user_id
    OR EXISTS (
        SELECT 1 FROM public.friendships f
        WHERE (f.requester_id = p_user_id AND f.addressee_id = p_other_user_id)
           OR (f.requester_id = p_other_user_id AND f.addressee_id = p_user_id)
    )
    OR EXISTS (
        SELECT 1 FROM public.group_members gm1
        JOIN public.group_members gm2 ON gm1.group_id = gm2.group_id
        WHERE gm1.user_id = p_user_id AND gm2.user_id = p_other_user_id
    )
    OR EXISTS (
        SELECT 1 FROM public.conversation_members cm1
        JOIN public.conversation_members cm2 ON cm1.conversation_id = cm2.conversation_id
        WHERE cm1.user_id = p_user_id AND cm2.user_id = p_other_user_id
    )
    OR EXISTS (
        SELECT 1 FROM public.group_join_requests gjr
        WHERE gjr.user_id = p_other_user_id
          AND gjr.status = 'pending'
          AND public.is_group_staff(gjr.group_id, p_user_id)
    );
$$;

-- Enable RLS on ALL tables
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.groups ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.conversations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.group_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.group_invites ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.group_join_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.conversation_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.message_attachments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.message_reads ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.friendships ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_blocks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_reports ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.push_tokens ENABLE ROW LEVEL SECURITY;

-- 1. PROFILES policies
DROP POLICY IF EXISTS "profiles_select_related" ON public.profiles;
CREATE POLICY "profiles_select_related" ON public.profiles
    FOR SELECT TO authenticated
    USING (
        (id = auth.uid() OR public.shares_relationship_with(id, auth.uid()))
        AND NOT public.is_blocked_between(auth.uid(), id)
    );

DROP POLICY IF EXISTS "profiles_insert_own" ON public.profiles;
CREATE POLICY "profiles_insert_own" ON public.profiles
    FOR INSERT TO authenticated
    WITH CHECK (id = auth.uid());

DROP POLICY IF EXISTS "profiles_update_own" ON public.profiles;
CREATE POLICY "profiles_update_own" ON public.profiles
    FOR UPDATE TO authenticated
    USING (id = auth.uid())
    WITH CHECK (id = auth.uid());

-- 2. USER SETTINGS policies
DROP POLICY IF EXISTS "user_settings_own_all" ON public.user_settings;
CREATE POLICY "user_settings_own_all" ON public.user_settings
    FOR ALL TO authenticated
    USING (user_id = auth.uid())
    WITH CHECK (user_id = auth.uid());

-- 3. GROUPS policies (strictly private: only members can read group rows directly)
DROP POLICY IF EXISTS "groups_select_members" ON public.groups;
CREATE POLICY "groups_select_members" ON public.groups
    FOR SELECT TO authenticated
    USING (public.is_group_member(id, auth.uid()));

DROP POLICY IF EXISTS "groups_insert_owner" ON public.groups;
CREATE POLICY "groups_insert_owner" ON public.groups
    FOR INSERT TO authenticated
    WITH CHECK (owner_id = auth.uid());

DROP POLICY IF EXISTS "groups_update_admins" ON public.groups;
CREATE POLICY "groups_update_admins" ON public.groups
    FOR UPDATE TO authenticated
    USING (public.is_group_admin(id, auth.uid()))
    WITH CHECK (public.is_group_admin(id, auth.uid()));

DROP POLICY IF EXISTS "groups_delete_owner" ON public.groups;
CREATE POLICY "groups_delete_owner" ON public.groups
    FOR DELETE TO authenticated
    USING (owner_id = auth.uid());

-- 4. GROUP MEMBERS policies (role changes go through server RPC or strict owner/admin policy)
DROP POLICY IF EXISTS "group_members_select_members" ON public.group_members;
CREATE POLICY "group_members_select_members" ON public.group_members
    FOR SELECT TO authenticated
    USING (public.is_group_member(group_id, auth.uid()));

DROP POLICY IF EXISTS "group_members_delete_self_or_admin" ON public.group_members;
CREATE POLICY "group_members_delete_self_or_admin" ON public.group_members
    FOR DELETE TO authenticated
    USING (
        (user_id = auth.uid() AND role <> 'owner')
        OR (public.is_group_admin(group_id, auth.uid()) AND role <> 'owner')
    );

-- 5. GROUP INVITES policies (only group staff can view/create/revoke invites; joining uses RPC)
DROP POLICY IF EXISTS "group_invites_select_staff" ON public.group_invites;
CREATE POLICY "group_invites_select_staff" ON public.group_invites
    FOR SELECT TO authenticated
    USING (public.is_group_staff(group_id, auth.uid()));

DROP POLICY IF EXISTS "group_invites_insert_staff" ON public.group_invites;
CREATE POLICY "group_invites_insert_staff" ON public.group_invites
    FOR INSERT TO authenticated
    WITH CHECK (public.is_group_staff(group_id, auth.uid()) AND created_by = auth.uid());

DROP POLICY IF EXISTS "group_invites_update_staff" ON public.group_invites;
CREATE POLICY "group_invites_update_staff" ON public.group_invites
    FOR UPDATE TO authenticated
    USING (public.is_group_staff(group_id, auth.uid()))
    WITH CHECK (public.is_group_staff(group_id, auth.uid()));

-- 6. GROUP JOIN REQUESTS policies
DROP POLICY IF EXISTS "join_requests_select_own_or_staff" ON public.group_join_requests;
CREATE POLICY "join_requests_select_own_or_staff" ON public.group_join_requests
    FOR SELECT TO authenticated
    USING (user_id = auth.uid() OR public.is_group_staff(group_id, auth.uid()));

DROP POLICY IF EXISTS "join_requests_delete_own" ON public.group_join_requests;
CREATE POLICY "join_requests_delete_own" ON public.group_join_requests
    FOR DELETE TO authenticated
    USING (user_id = auth.uid() AND status = 'pending');

-- 7. CONVERSATIONS policies
DROP POLICY IF EXISTS "conversations_select_members" ON public.conversations;
CREATE POLICY "conversations_select_members" ON public.conversations
    FOR SELECT TO authenticated
    USING (public.is_conversation_member(id, auth.uid()));

-- 8. CONVERSATION MEMBERS policies
DROP POLICY IF EXISTS "conv_members_select_members" ON public.conversation_members;
CREATE POLICY "conv_members_select_members" ON public.conversation_members
    FOR SELECT TO authenticated
    USING (public.is_conversation_member(conversation_id, auth.uid()));

DROP POLICY IF EXISTS "conv_members_update_own" ON public.conversation_members;
CREATE POLICY "conv_members_update_own" ON public.conversation_members
    FOR UPDATE TO authenticated
    USING (user_id = auth.uid())
    WITH CHECK (user_id = auth.uid());

-- 9. MESSAGES policies (strict membership + edit/delete/pin permissions)
DROP POLICY IF EXISTS "messages_select_members" ON public.messages;
CREATE POLICY "messages_select_members" ON public.messages
    FOR SELECT TO authenticated
    USING (public.is_conversation_member(conversation_id, auth.uid()));

DROP POLICY IF EXISTS "messages_insert_members" ON public.messages;
CREATE POLICY "messages_insert_members" ON public.messages
    FOR INSERT TO authenticated
    WITH CHECK (
        sender_id = auth.uid()
        AND message_type <> 'system'
        AND public.is_conversation_member(conversation_id, auth.uid())
    );

DROP POLICY IF EXISTS "messages_update_sender_or_staff" ON public.messages;
CREATE POLICY "messages_update_sender_or_staff" ON public.messages
    FOR UPDATE TO authenticated
    USING (
        public.is_conversation_member(conversation_id, auth.uid())
        AND (
            sender_id = auth.uid()
            OR EXISTS (
                SELECT 1 FROM public.conversations c
                WHERE c.id = conversation_id
                  AND c.type = 'group'
                  AND public.is_group_staff(c.group_id, auth.uid())
            )
            OR EXISTS (
                SELECT 1 FROM public.conversations c
                WHERE c.id = conversation_id
                  AND c.type = 'direct'
                  AND public.is_conversation_member(c.id, auth.uid())
            )
        )
    )
    WITH CHECK (public.is_conversation_member(conversation_id, auth.uid()));

DROP POLICY IF EXISTS "messages_delete_sender_or_staff" ON public.messages;
CREATE POLICY "messages_delete_sender_or_staff" ON public.messages
    FOR DELETE TO authenticated
    USING (
        sender_id = auth.uid()
        OR EXISTS (
            SELECT 1 FROM public.conversations c
            WHERE c.id = conversation_id
              AND c.type = 'group'
              AND public.is_group_staff(c.group_id, auth.uid())
        )
    );

-- 10. MESSAGE ATTACHMENTS policies
DROP POLICY IF EXISTS "attachments_select_members" ON public.message_attachments;
CREATE POLICY "attachments_select_members" ON public.message_attachments
    FOR SELECT TO authenticated
    USING (public.is_conversation_member(conversation_id, auth.uid()));

DROP POLICY IF EXISTS "attachments_insert_members" ON public.message_attachments;
CREATE POLICY "attachments_insert_members" ON public.message_attachments
    FOR INSERT TO authenticated
    WITH CHECK (
        uploader_id = auth.uid()
        AND public.is_conversation_member(conversation_id, auth.uid())
    );

DROP POLICY IF EXISTS "attachments_delete_owner_or_staff" ON public.message_attachments;
CREATE POLICY "attachments_delete_owner_or_staff" ON public.message_attachments
    FOR DELETE TO authenticated
    USING (
        uploader_id = auth.uid()
        OR EXISTS (
            SELECT 1 FROM public.conversations c
            WHERE c.id = conversation_id
              AND c.type = 'group'
              AND public.is_group_staff(c.group_id, auth.uid())
        )
    );

-- 11. MESSAGE READS policies
DROP POLICY IF EXISTS "message_reads_select_members" ON public.message_reads;
CREATE POLICY "message_reads_select_members" ON public.message_reads
    FOR SELECT TO authenticated
    USING (public.is_conversation_member(conversation_id, auth.uid()));

DROP POLICY IF EXISTS "message_reads_insert_own" ON public.message_reads;
CREATE POLICY "message_reads_insert_own" ON public.message_reads
    FOR INSERT TO authenticated
    WITH CHECK (
        user_id = auth.uid()
        AND public.is_conversation_member(conversation_id, auth.uid())
    );

DROP POLICY IF EXISTS "message_reads_update_own" ON public.message_reads;
CREATE POLICY "message_reads_update_own" ON public.message_reads
    FOR UPDATE TO authenticated
    USING (user_id = auth.uid())
    WITH CHECK (user_id = auth.uid());

-- 12. FRIENDSHIPS policies
DROP POLICY IF EXISTS "friendships_select_involved" ON public.friendships;
CREATE POLICY "friendships_select_involved" ON public.friendships
    FOR SELECT TO authenticated
    USING (requester_id = auth.uid() OR addressee_id = auth.uid());

DROP POLICY IF EXISTS "friendships_insert_requester" ON public.friendships;
CREATE POLICY "friendships_insert_requester" ON public.friendships
    FOR INSERT TO authenticated
    WITH CHECK (
        requester_id = auth.uid()
        AND status = 'pending'
        AND NOT public.is_blocked_between(requester_id, addressee_id)
    );

DROP POLICY IF EXISTS "friendships_update_addressee" ON public.friendships;
CREATE POLICY "friendships_update_addressee" ON public.friendships
    FOR UPDATE TO authenticated
    USING (addressee_id = auth.uid())
    WITH CHECK (addressee_id = auth.uid() AND status IN ('accepted', 'rejected'));

DROP POLICY IF EXISTS "friendships_delete_involved" ON public.friendships;
CREATE POLICY "friendships_delete_involved" ON public.friendships
    FOR DELETE TO authenticated
    USING (requester_id = auth.uid() OR addressee_id = auth.uid());

-- 13. USER BLOCKS policies
DROP POLICY IF EXISTS "user_blocks_own" ON public.user_blocks;
CREATE POLICY "user_blocks_own" ON public.user_blocks
    FOR ALL TO authenticated
    USING (blocker_id = auth.uid())
    WITH CHECK (blocker_id = auth.uid());

-- 14. USER REPORTS policies
DROP POLICY IF EXISTS "user_reports_insert_own" ON public.user_reports;
CREATE POLICY "user_reports_insert_own" ON public.user_reports
    FOR INSERT TO authenticated
    WITH CHECK (reporter_id = auth.uid());

DROP POLICY IF EXISTS "user_reports_select_own" ON public.user_reports;
CREATE POLICY "user_reports_select_own" ON public.user_reports
    FOR SELECT TO authenticated
    USING (reporter_id = auth.uid());

-- 15. NOTIFICATIONS policies
DROP POLICY IF EXISTS "notifications_select_own" ON public.notifications;
CREATE POLICY "notifications_select_own" ON public.notifications
    FOR SELECT TO authenticated
    USING (user_id = auth.uid());

DROP POLICY IF EXISTS "notifications_update_own" ON public.notifications;
CREATE POLICY "notifications_update_own" ON public.notifications
    FOR UPDATE TO authenticated
    USING (user_id = auth.uid())
    WITH CHECK (user_id = auth.uid());

DROP POLICY IF EXISTS "notifications_delete_own" ON public.notifications;
CREATE POLICY "notifications_delete_own" ON public.notifications
    FOR DELETE TO authenticated
    USING (user_id = auth.uid());

-- 16. PUSH TOKENS policies
DROP POLICY IF EXISTS "push_tokens_own" ON public.push_tokens;
CREATE POLICY "push_tokens_own" ON public.push_tokens
    FOR ALL TO authenticated
    USING (user_id = auth.uid())
    WITH CHECK (user_id = auth.uid());
