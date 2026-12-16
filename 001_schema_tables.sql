-- ============================================================================
-- FRIENDS HUB (ملتقى الأصدقاء) - Migration 001: Core Schema, Tables & Indexes
-- Target: Supabase PostgreSQL 15+
-- Run this file FIRST in Supabase SQL Editor.
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- 1. PROFILES
CREATE TABLE IF NOT EXISTS public.profiles (
    id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    username text NOT NULL UNIQUE CHECK (username ~ '^[a-z0-9_\.]{3,30}$'),
    full_name text NOT NULL CHECK (char_length(trim(full_name)) >= 2 AND char_length(full_name) <= 80),
    avatar_url text,
    bio text DEFAULT '' CHECK (char_length(bio) <= 280),
    status_text text DEFAULT 'متاح للتواصل' CHECK (char_length(status_text) <= 80),
    is_online boolean NOT NULL DEFAULT false,
    last_seen timestamptz NOT NULL DEFAULT now(),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_profiles_username ON public.profiles (lower(username));
CREATE INDEX IF NOT EXISTS idx_profiles_online ON public.profiles (is_online, last_seen DESC);

-- 2. USER SETTINGS
CREATE TABLE IF NOT EXISTS public.user_settings (
    user_id uuid PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
    show_online_status boolean NOT NULL DEFAULT true,
    show_last_seen boolean NOT NULL DEFAULT true,
    allow_friend_requests boolean NOT NULL DEFAULT true,
    show_groups_on_profile boolean NOT NULL DEFAULT true,
    notifications_enabled boolean NOT NULL DEFAULT true,
    sound_enabled boolean NOT NULL DEFAULT true,
    compress_images boolean NOT NULL DEFAULT true,
    max_upload_mb integer NOT NULL DEFAULT 20 CHECK (max_upload_mb BETWEEN 1 AND 50),
    updated_at timestamptz NOT NULL DEFAULT now()
);

-- 3. GROUPS
CREATE TABLE IF NOT EXISTS public.groups (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    group_number text NOT NULL UNIQUE,
    name text NOT NULL CHECK (char_length(trim(name)) >= 2 AND char_length(name) <= 80),
    description text DEFAULT '' CHECK (char_length(description) <= 500),
    avatar_url text,
    owner_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    group_type text NOT NULL DEFAULT 'private' CHECK (group_type IN ('private', 'approval', 'code')),
    is_private boolean NOT NULL DEFAULT true,
    show_member_count_on_preview boolean NOT NULL DEFAULT true,
    max_members integer NOT NULL DEFAULT 100 CHECK (max_members BETWEEN 2 AND 1000),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_groups_owner ON public.groups (owner_id);
CREATE INDEX IF NOT EXISTS idx_groups_number ON public.groups (upper(group_number));

-- 4. CONVERSATIONS
CREATE TABLE IF NOT EXISTS public.conversations (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    type text NOT NULL CHECK (type IN ('group', 'direct')),
    group_id uuid UNIQUE REFERENCES public.groups(id) ON DELETE CASCADE,
    dm_key text UNIQUE,
    last_message_at timestamptz NOT NULL DEFAULT now(),
    last_message_preview text DEFAULT '',
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT chk_conversation_type_consistency CHECK (
        (type = 'group' AND group_id IS NOT NULL AND dm_key IS NULL)
        OR (type = 'direct' AND group_id IS NULL AND dm_key IS NOT NULL)
    )
);

CREATE INDEX IF NOT EXISTS idx_conversations_last_msg ON public.conversations (last_message_at DESC);

-- 5. GROUP MEMBERS
CREATE TABLE IF NOT EXISTS public.group_members (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    group_id uuid NOT NULL REFERENCES public.groups(id) ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    role text NOT NULL DEFAULT 'member' CHECK (role IN ('owner', 'admin', 'moderator', 'member')),
    added_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    joined_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (group_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_group_members_user ON public.group_members (user_id);
CREATE INDEX IF NOT EXISTS idx_group_members_group ON public.group_members (group_id, role);

-- 6. GROUP INVITES
CREATE TABLE IF NOT EXISTS public.group_invites (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    group_id uuid NOT NULL REFERENCES public.groups(id) ON DELETE CASCADE,
    code text NOT NULL UNIQUE CHECK (char_length(code) >= 8),
    created_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    expires_at timestamptz,
    max_uses integer CHECK (max_uses IS NULL OR max_uses > 0),
    use_count integer NOT NULL DEFAULT 0 CHECK (use_count >= 0),
    is_revoked boolean NOT NULL DEFAULT false,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_group_invites_code ON public.group_invites (upper(code));
CREATE INDEX IF NOT EXISTS idx_group_invites_group ON public.group_invites (group_id, is_revoked);

-- 7. GROUP JOIN REQUESTS
CREATE TABLE IF NOT EXISTS public.group_join_requests (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    group_id uuid NOT NULL REFERENCES public.groups(id) ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    invite_id uuid REFERENCES public.group_invites(id) ON DELETE SET NULL,
    message text DEFAULT '' CHECK (char_length(message) <= 250),
    status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected')),
    reviewed_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    reviewed_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_unique_pending_join_request
    ON public.group_join_requests (group_id, user_id)
    WHERE status = 'pending';

CREATE INDEX IF NOT EXISTS idx_join_requests_group ON public.group_join_requests (group_id, status);

-- 8. CONVERSATION MEMBERS
CREATE TABLE IF NOT EXISTS public.conversation_members (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    conversation_id uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    muted_until timestamptz,
    unread_count integer NOT NULL DEFAULT 0 CHECK (unread_count >= 0),
    last_read_at timestamptz NOT NULL DEFAULT now(),
    joined_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (conversation_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_conv_members_user ON public.conversation_members (user_id, conversation_id);

-- 9. MESSAGES
CREATE TABLE IF NOT EXISTS public.messages (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    conversation_id uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
    sender_id uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    message_type text NOT NULL DEFAULT 'text' CHECK (message_type IN ('text', 'image', 'video', 'audio', 'voice', 'file', 'system')),
    content text DEFAULT '' CHECK (char_length(content) <= 4000),
    reply_to_id uuid REFERENCES public.messages(id) ON DELETE SET NULL,
    forwarded_from_id uuid REFERENCES public.messages(id) ON DELETE SET NULL,
    is_edited boolean NOT NULL DEFAULT false,
    edited_at timestamptz,
    is_deleted boolean NOT NULL DEFAULT false,
    deleted_at timestamptz,
    is_pinned boolean NOT NULL DEFAULT false,
    pinned_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    pinned_at timestamptz,
    mentions uuid[] NOT NULL DEFAULT '{}',
    metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_messages_conv_created ON public.messages (conversation_id, created_at ASC);
CREATE INDEX IF NOT EXISTS idx_messages_pinned ON public.messages (conversation_id) WHERE is_pinned = true;

-- 10. MESSAGE ATTACHMENTS
CREATE TABLE IF NOT EXISTS public.message_attachments (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    message_id uuid NOT NULL REFERENCES public.messages(id) ON DELETE CASCADE,
    conversation_id uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
    uploader_id uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    storage_bucket text NOT NULL DEFAULT 'chat-attachments',
    storage_path text NOT NULL,
    file_name text NOT NULL CHECK (char_length(file_name) <= 255),
    mime_type text NOT NULL,
    file_size bigint NOT NULL CHECK (file_size > 0 AND file_size <= 52428800),
    duration_seconds numeric(10,2),
    thumbnail_path text,
    width integer,
    height integer,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_attachments_message ON public.message_attachments (message_id);
CREATE INDEX IF NOT EXISTS idx_attachments_conv ON public.message_attachments (conversation_id);

-- 11. MESSAGE READS (Real delivery and read receipts)
CREATE TABLE IF NOT EXISTS public.message_reads (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    message_id uuid NOT NULL REFERENCES public.messages(id) ON DELETE CASCADE,
    conversation_id uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    delivered_at timestamptz NOT NULL DEFAULT now(),
    read_at timestamptz,
    UNIQUE (message_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_message_reads_msg ON public.message_reads (message_id);
CREATE INDEX IF NOT EXISTS idx_message_reads_conv_user ON public.message_reads (conversation_id, user_id);

-- 12. FRIENDSHIPS
CREATE TABLE IF NOT EXISTS public.friendships (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    requester_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    addressee_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'accepted', 'rejected')),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CHECK (requester_id <> addressee_id),
    UNIQUE (requester_id, addressee_id)
);

CREATE INDEX IF NOT EXISTS idx_friendships_requester ON public.friendships (requester_id, status);
CREATE INDEX IF NOT EXISTS idx_friendships_addressee ON public.friendships (addressee_id, status);

-- 13. USER BLOCKS
CREATE TABLE IF NOT EXISTS public.user_blocks (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    blocker_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    blocked_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    reason text DEFAULT '' CHECK (char_length(reason) <= 200),
    created_at timestamptz NOT NULL DEFAULT now(),
    CHECK (blocker_id <> blocked_id),
    UNIQUE (blocker_id, blocked_id)
);

CREATE INDEX IF NOT EXISTS idx_user_blocks_blocker ON public.user_blocks (blocker_id);
CREATE INDEX IF NOT EXISTS idx_user_blocks_blocked ON public.user_blocks (blocked_id);

-- 14. USER REPORTS
CREATE TABLE IF NOT EXISTS public.user_reports (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    reporter_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    reported_user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    message_id uuid REFERENCES public.messages(id) ON DELETE SET NULL,
    reason text NOT NULL CHECK (char_length(trim(reason)) >= 3 AND char_length(reason) <= 120),
    details text DEFAULT '' CHECK (char_length(details) <= 1000),
    status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'reviewed', 'closed')),
    created_at timestamptz NOT NULL DEFAULT now(),
    CHECK (reporter_id <> reported_user_id)
);

-- 15. NOTIFICATIONS
CREATE TABLE IF NOT EXISTS public.notifications (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    actor_id uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    type text NOT NULL CHECK (type IN (
        'new_message', 'private_message', 'friend_request', 'friend_accepted',
        'group_invite', 'join_request', 'join_approved', 'removed_from_group',
        'mention', 'reply', 'incoming_call'
    )),
    title text NOT NULL,
    body text NOT NULL,
    data jsonb NOT NULL DEFAULT '{}'::jsonb,
    dedupe_key text UNIQUE,
    is_read boolean NOT NULL DEFAULT false,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_notifications_user ON public.notifications (user_id, is_read, created_at DESC);

-- 16. PUSH TOKENS (Ready for optional FCM integration)
CREATE TABLE IF NOT EXISTS public.push_tokens (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    token text NOT NULL,
    platform text NOT NULL DEFAULT 'android' CHECK (platform IN ('android', 'ios', 'web')),
    updated_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (user_id, token)
);

-- Generic updated_at trigger function
CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_profiles_updated_at ON public.profiles;
CREATE TRIGGER trg_profiles_updated_at
    BEFORE UPDATE ON public.profiles
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_user_settings_updated_at ON public.user_settings;
CREATE TRIGGER trg_user_settings_updated_at
    BEFORE UPDATE ON public.user_settings
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_groups_updated_at ON public.groups;
CREATE TRIGGER trg_groups_updated_at
    BEFORE UPDATE ON public.groups
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_friendships_updated_at ON public.friendships;
CREATE TRIGGER trg_friendships_updated_at
    BEFORE UPDATE ON public.friendships
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- Auto-create profile & user_settings when a new user signs up via Supabase Auth
CREATE OR REPLACE FUNCTION public.handle_new_auth_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    raw_uname text;
    clean_uname text;
    raw_name text;
BEGIN
    raw_uname := lower(coalesce(NEW.raw_user_meta_data->>'username', split_part(NEW.email, '@', 1)));
    clean_uname := regexp_replace(raw_uname, '[^a-z0-9_\.]', '', 'g');
    IF char_length(clean_uname) < 3 THEN
        clean_uname := 'user_' || substr(replace(NEW.id::text, '-', ''), 1, 8);
    END IF;
    clean_uname := left(clean_uname, 24);
    IF EXISTS (SELECT 1 FROM public.profiles WHERE username = clean_uname) THEN
        clean_uname := left(clean_uname, 18) || '_' || substr(replace(NEW.id::text, '-', ''), 1, 5);
    END IF;

    raw_name := trim(coalesce(NEW.raw_user_meta_data->>'full_name', clean_uname));
    IF char_length(raw_name) < 2 THEN
        raw_name := clean_uname;
    END IF;

    INSERT INTO public.profiles (id, username, full_name, avatar_url)
    VALUES (
        NEW.id,
        clean_uname,
        left(raw_name, 80),
        NULLIF(NEW.raw_user_meta_data->>'avatar_url', '')
    )
    ON CONFLICT (id) DO NOTHING;

    INSERT INTO public.user_settings (user_id)
    VALUES (NEW.id)
    ON CONFLICT (user_id) DO NOTHING;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
    AFTER INSERT ON auth.users
    FOR EACH ROW EXECUTE FUNCTION public.handle_new_auth_user();
