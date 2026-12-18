package com.friendshub.app;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.media.AudioAttributes;
import android.net.Uri;
import android.os.Build;
import android.service.notification.StatusBarNotification;

import androidx.core.app.NotificationCompat;
import androidx.core.app.NotificationManagerCompat;

/** Creates notification channels (with custom sounds from res/raw) and shows notifications. */
public class FHNotifier {
    static final String CH_SERVICE = "fh_service_v1";
    static final String CH_MESSAGES = "fh_messages_v2";
    static final String CH_MENTIONS = "fh_mentions_v2";
    static final String CH_FRIENDS = "fh_friends_v2";
    static final String CH_GROUPS = "fh_groups_v2";
    static final String CH_CALLS = "fh_calls_v2";
    static final String CH_GENERAL = "fh_general_v2";

    static Uri soundUri(Context c, String rawName) {
        return Uri.parse("android.resource://" + c.getPackageName() + "/raw/" + rawName);
    }

    static void ensureChannels(Context c) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return;
        NotificationManager nm = (NotificationManager) c.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm == null) return;

        NotificationChannel svc = new NotificationChannel(CH_SERVICE, "خدمة الإشعارات في الخلفية", NotificationManager.IMPORTANCE_MIN);
        svc.setDescription("تُبقي FRIENDS HUB متصلاً لاستقبال الإشعارات حتى عند إغلاق التطبيق");
        svc.setShowBadge(false);
        svc.setSound(null, null);
        nm.createNotificationChannel(svc);

        make(c, nm, CH_MESSAGES, "الرسائل", "fh_message", false);
        make(c, nm, CH_MENTIONS, "الإشارات والردود", "fh_mention", false);
        make(c, nm, CH_FRIENDS, "طلبات الصداقة", "fh_friend", false);
        make(c, nm, CH_GROUPS, "المجموعات والدعوات", "fh_group", false);
        make(c, nm, CH_CALLS, "المكالمات", "fh_call", true);
        make(c, nm, CH_GENERAL, "إشعارات عامة", "fh_general", false);
    }

    private static void make(Context c, NotificationManager nm, String id, String name, String raw, boolean call) {
        NotificationChannel ch = new NotificationChannel(id, name, NotificationManager.IMPORTANCE_HIGH);
        AudioAttributes attrs = new AudioAttributes.Builder()
                .setUsage(call ? AudioAttributes.USAGE_NOTIFICATION_RINGTONE : AudioAttributes.USAGE_NOTIFICATION)
                .setContentType(call ? AudioAttributes.CONTENT_TYPE_MUSIC : AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build();
        ch.setSound(soundUri(c, raw), attrs);
        ch.enableVibration(true);
        ch.setVibrationPattern(call ? new long[]{0, 600, 400, 600, 400, 600} : new long[]{0, 250, 150, 250});
        ch.enableLights(true);
        ch.setLightColor(0xFF1E90FF);
        ch.setLockscreenVisibility(Notification.VISIBILITY_PRIVATE);
        nm.createNotificationChannel(ch);
    }

    static String channelFor(String type) {
        if (type == null) return CH_GENERAL;
        switch (type) {
            case "new_message":
            case "private_message":
                return CH_MESSAGES;
            case "mention":
            case "reply":
                return CH_MENTIONS;
            case "friend_request":
            case "friend_accepted":
                return CH_FRIENDS;
            case "group_invite":
            case "join_request":
            case "join_approved":
                return CH_GROUPS;
            case "incoming_call":
                return CH_CALLS;
            default:
                return CH_GENERAL;
        }
    }

    static String soundFor(String channel) {
        switch (channel) {
            case CH_MESSAGES: return "fh_message";
            case CH_MENTIONS: return "fh_mention";
            case CH_FRIENDS: return "fh_friend";
            case CH_GROUPS: return "fh_group";
            case CH_CALLS: return "fh_call";
            default: return "fh_general";
        }
    }

    private static PendingIntent contentIntent(Context c) {
        Intent i = c.getPackageManager().getLaunchIntentForPackage(c.getPackageName());
        if (i == null) i = new Intent();
        i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        return PendingIntent.getActivity(c, 0, i, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    }

    static int smallIcon(Context c) {
        int id = c.getResources().getIdentifier("ic_stat_fh", "drawable", c.getPackageName());
        return id != 0 ? id : android.R.drawable.stat_notify_chat;
    }

    static Notification buildServiceNotification(Context c) {
        return new NotificationCompat.Builder(c, CH_SERVICE)
                .setSmallIcon(smallIcon(c))
                .setContentTitle("FRIENDS HUB")
                .setContentText("متصل — جاهز لاستقبال الإشعارات")
                .setOngoing(true)
                .setPriority(NotificationCompat.PRIORITY_MIN)
                .setSilent(true)
                .setContentIntent(contentIntent(c))
                .build();
    }

    static void show(Context c, String notifId, String type, String title, String body) {
        ensureChannels(c);
        String channel = channelFor(type);
        NotificationCompat.Builder b = new NotificationCompat.Builder(c, channel)
                .setSmallIcon(smallIcon(c))
                .setColor(0xFF1E90FF)
                .setContentTitle(title == null || title.isEmpty() ? "FRIENDS HUB" : title)
                .setContentText(body == null ? "" : body)
                .setStyle(new NotificationCompat.BigTextStyle().bigText(body == null ? "" : body))
                .setAutoCancel(true)
                .setCategory("incoming_call".equals(type) ? NotificationCompat.CATEGORY_CALL : NotificationCompat.CATEGORY_MESSAGE)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .setContentIntent(contentIntent(c));

        // Pre-Oreo devices have no channels: set sound/vibration directly on the notification.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            b.setSound(soundUri(c, soundFor(channel)));
            b.setVibrate(new long[]{0, 250, 150, 250});
            b.setLights(0xFF1E90FF, 500, 1500);
        }
        try {
            Bitmap large = BitmapFactory.decodeResource(c.getResources(),
                    c.getResources().getIdentifier("ic_launcher", "mipmap", c.getPackageName()));
            if (large != null) b.setLargeIcon(large);
        } catch (Throwable ignored) {
        }

        int nid = 2000 + (Math.abs((notifId == null ? String.valueOf(System.nanoTime()) : notifId).hashCode()) % 900000);
        try {
            NotificationManagerCompat.from(c).notify(nid, b.build());
        } catch (SecurityException ignored) {
            // POST_NOTIFICATIONS not granted
        }
    }

    /** Remove message notifications once the user opens the app (keeps the service notification). */
    static void cancelAllMessages(Context c) {
        try {
            NotificationManager nm = (NotificationManager) c.getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm == null) return;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                for (StatusBarNotification n : nm.getActiveNotifications()) {
                    if (n.getId() != FHPushService.SERVICE_NOTIF_ID) nm.cancel(n.getId());
                }
            }
        } catch (Throwable ignored) {
        }
    }
}
