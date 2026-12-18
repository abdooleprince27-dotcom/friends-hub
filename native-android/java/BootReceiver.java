package com.friendshub.app;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/** Restarts the notification service after phone reboot / app update. */
public class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        FHPushService.appInForeground = false;
        FHPushService.startIfConfigured(context);
    }
}
