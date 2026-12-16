-- ============================================================================
-- FRIENDS HUB (ملتقى الأصدقاء) - Migration 004: Storage Buckets, Storage RLS & Realtime
-- Run this file FOURTH (last) in Supabase SQL Editor.
-- ============================================================================

-- 1. Create Storage Buckets
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
    'avatars',
    'avatars',
    true,
    5242880, -- 5 MB
    ARRAY['image/jpeg', 'image/png', 'image/webp', 'image/gif']
)
ON CONFLICT (id) DO UPDATE SET
    public = EXCLUDED.public,
    file_size_limit = EXCLUDED.file_size_limit,
    allowed_mime_types = EXCLUDED.allowed_mime_types;

-- Private bucket for chat attachments (images, videos, voice notes, audio, PDF, Office, ZIP)
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
    'chat-attachments',
    'chat-attachments',
    false, -- STRICTLY PRIVATE: Requires signed URL + RLS membership check
    26214400, -- 25 MB
    ARRAY[
        'image/jpeg', 'image/png', 'image/webp', 'image/gif',
        'video/mp4', 'video/webm', 'video/quicktime', 'video/3gpp',
        'audio/webm', 'audio/ogg', 'audio/mpeg', 'audio/mp4', 'audio/wav', 'audio/aac',
        'application/pdf',
        'application/msword',
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        'application/vnd.ms-excel',
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'application/vnd.ms-powerpoint',
        'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        'application/zip', 'application/x-zip-compressed',
        'text/plain', 'text/csv'
    ]
)
ON CONFLICT (id) DO UPDATE SET
    public = EXCLUDED.public,
    file_size_limit = EXCLUDED.file_size_limit,
    allowed_mime_types = EXCLUDED.allowed_mime_types;

-- 2. Storage RLS Policies for 'avatars'
DROP POLICY IF EXISTS "avatars_public_read" ON storage.objects;
CREATE POLICY "avatars_public_read" ON storage.objects
    FOR SELECT TO public
    USING (bucket_id = 'avatars');

DROP POLICY IF EXISTS "avatars_auth_upload_own" ON storage.objects;
CREATE POLICY "avatars_auth_upload_own" ON storage.objects
    FOR INSERT TO authenticated
    WITH CHECK (
        bucket_id = 'avatars'
        AND (
            (storage.foldername(name))[1] = auth.uid()::text
            OR (
                (storage.foldername(name))[1] = 'groups'
                AND public.is_group_admin(((storage.foldername(name))[2])::uuid, auth.uid())
            )
        )
    );

DROP POLICY IF EXISTS "avatars_auth_update_own" ON storage.objects;
CREATE POLICY "avatars_auth_update_own" ON storage.objects
    FOR UPDATE TO authenticated
    USING (
        bucket_id = 'avatars'
        AND (
            (storage.foldername(name))[1] = auth.uid()::text
            OR (
                (storage.foldername(name))[1] = 'groups'
                AND public.is_group_admin(((storage.foldername(name))[2])::uuid, auth.uid())
            )
        )
    );

DROP POLICY IF EXISTS "avatars_auth_delete_own" ON storage.objects;
CREATE POLICY "avatars_auth_delete_own" ON storage.objects
    FOR DELETE TO authenticated
    USING (bucket_id = 'avatars' AND (storage.foldername(name))[1] = auth.uid()::text);

-- 3. Storage RLS Policies for PRIVATE 'chat-attachments'
-- Path format: <conversation_id>/<uploader_user_id>/<filename>
DROP POLICY IF EXISTS "chat_attachments_member_read" ON storage.objects;
CREATE POLICY "chat_attachments_member_read" ON storage.objects
    FOR SELECT TO authenticated
    USING (
        bucket_id = 'chat-attachments'
        AND public.is_conversation_member(((storage.foldername(name))[1])::uuid, auth.uid())
    );

DROP POLICY IF EXISTS "chat_attachments_member_upload" ON storage.objects;
CREATE POLICY "chat_attachments_member_upload" ON storage.objects
    FOR INSERT TO authenticated
    WITH CHECK (
        bucket_id = 'chat-attachments'
        AND (storage.foldername(name))[2] = auth.uid()::text
        AND public.is_conversation_member(((storage.foldername(name))[1])::uuid, auth.uid())
    );

DROP POLICY IF EXISTS "chat_attachments_owner_delete" ON storage.objects;
CREATE POLICY "chat_attachments_owner_delete" ON storage.objects
    FOR DELETE TO authenticated
    USING (
        bucket_id = 'chat-attachments'
        AND (storage.foldername(name))[2] = auth.uid()::text
    );

-- 4. Enable Supabase Realtime on Core Tables
DO $$
DECLARE
    tbl text;
    tables text[] := ARRAY[
        'messages',
        'message_attachments',
        'message_reads',
        'conversations',
        'conversation_members',
        'group_members',
        'group_join_requests',
        'friendships',
        'notifications',
        'profiles'
    ];
BEGIN
    FOREACH tbl IN ARRAY tables LOOP
        IF NOT EXISTS (
            SELECT 1 FROM pg_publication_tables
            WHERE pubname = 'supabase_realtime'
              AND schemaname = 'public'
              AND tablename = tbl
        ) THEN
            EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', tbl);
        END IF;
    END LOOP;
END $$;
