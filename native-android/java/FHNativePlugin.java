package com.friendshub.app;

import android.Manifest;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.net.Uri;
import android.os.Build;
import android.os.PowerManager;
import android.provider.Settings;

import androidx.core.app.ActivityCompat;
import androidx.core.app.NotificationManagerCompat;

import com.getcapacitor.JSObject;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;

@CapacitorPlugin(name = "FHNative")
public class FHNativePlugin extends Plugin {

    private SharedPreferences prefs() {
        return getContext().getSharedPreferences(FHPushService.PREFS, Context.MODE_PRIVATE);
    }

    @Override
    public void load() {
        FHPushService.appInForeground = true;
        FHNotifier.ensureChannels(getContext());
    }

    @Override
    protected void handleOnResume() {
        FHPushService.appInForeground = true;
        FHNotifier.cancelAllMessages(getContext());
    }

    @Override
    protected void handleOnPause() {
        FHPushService.appInForeground = false;
        // next poll re-initialises the cursor so that notifications seen in-app are not repeated
        prefs().edit().putString("cursor", "").apply();
        FHPushService.startIfConfigured(getContext());
    }

    @PluginMethod
    public void start(PluginCall call) {
        String url = call.getString("url", "");
        String userId = call.getString("userId", "");
        if (url.isEmpty() || userId.isEmpty()) {
            call.reject("missing url/userId");
            return;
        }
        String previousUser = prefs().getString("userId", "");
        SharedPreferences.Editor e = prefs().edit()
                .putString("url", url)
                .putString("anonKey", call.getString("anonKey", ""))
                .putString("userId", userId)
                .putString("accessToken", call.getString("accessToken", ""))
                .putString("refreshToken", call.getString("refreshToken", ""))
                .putLong("expiresAt", call.getLong("expiresAt", 0L))
                .putBoolean("authBad", false);
        if (!previousUser.equals(userId)) e.putString("cursor", "");
        e.apply();
        FHPushService.startIfConfigured(getContext());
        call.resolve();
    }

    @PluginMethod
    public void stop(PluginCall call) {
        prefs().edit().clear().apply();
        getContext().stopService(new Intent(getContext(), FHPushService.class));
        FHNotifier.cancelAllMessages(getContext());
        call.resolve();
    }

    @PluginMethod
    public void getTokens(PluginCall call) {
        SharedPreferences sp = prefs();
        JSObject o = new JSObject();
        o.put("accessToken", sp.getString("accessToken", ""));
        o.put("refreshToken", sp.getString("refreshToken", ""));
        o.put("expiresAt", sp.getLong("expiresAt", 0L));
        o.put("userId", sp.getString("userId", ""));
        call.resolve(o);
    }

    @PluginMethod
    public void requestNotificationPermission(PluginCall call) {
        if (Build.VERSION.SDK_INT >= 33 && getActivity() != null
                && ActivityCompat.checkSelfPermission(getContext(), Manifest.permission.POST_NOTIFICATIONS)
                != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            ActivityCompat.requestPermissions(getActivity(), new String[]{Manifest.permission.POST_NOTIFICATIONS}, 9911);
        }
        JSObject o = new JSObject();
        o.put("granted", NotificationManagerCompat.from(getContext()).areNotificationsEnabled());
        call.resolve(o);
    }

    @PluginMethod
    public void openBatterySettings(PluginCall call) {
        try {
            PowerManager pm = (PowerManager) getContext().getSystemService(Context.POWER_SERVICE);
            Intent i;
            if (Build.VERSION.SDK_INT >= 23 && pm != null && !pm.isIgnoringBatteryOptimizations(getContext().getPackageName())) {
                i = new Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                        Uri.parse("package:" + getContext().getPackageName()));
            } else {
                i = new Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS);
            }
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            getContext().startActivity(i);
        } catch (Throwable t) {
            try {
                Intent i = new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.parse("package:" + getContext().getPackageName()));
                i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                getContext().startActivity(i);
            } catch (Throwable ignored) {
            }
        }
        call.resolve();
    }
}
