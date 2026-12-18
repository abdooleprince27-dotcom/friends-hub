package com.friendshub.app;

import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;
import android.util.Log;

import androidx.core.content.ContextCompat;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;

/**
 * Foreground service that keeps checking Supabase for new notifications while the app is
 * in the background or closed, and shows them as system notifications WITH sound.
 */
public class FHPushService extends Service {
    static final String TAG = "FHPushService";
    static final String PREFS = "fh_native_prefs";
    static final int SERVICE_NOTIF_ID = 1001;
    static final long POLL_MS = 6000;

    /** Set by FHNativePlugin lifecycle callbacks. While true the WebView plays sounds itself. */
    static volatile boolean appInForeground = false;

    private volatile boolean running = false;
    private Thread worker;

    static boolean isConfigured(Context c) {
        SharedPreferences sp = c.getSharedPreferences(PREFS, MODE_PRIVATE);
        return !sp.getString("url", "").isEmpty() && !sp.getString("userId", "").isEmpty();
    }

    static void startIfConfigured(Context c) {
        if (!isConfigured(c)) return;
        try {
            ContextCompat.startForegroundService(c, new Intent(c, FHPushService.class));
        } catch (Throwable t) {
            Log.w(TAG, "cannot start service now: " + t);
        }
    }

    @Override
    public void onCreate() {
        super.onCreate();
        FHNotifier.ensureChannels(this);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(SERVICE_NOTIF_ID, FHNotifier.buildServiceNotification(this),
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC);
            } else {
                startForeground(SERVICE_NOTIF_ID, FHNotifier.buildServiceNotification(this));
            }
        } catch (Throwable t) {
            Log.w(TAG, "startForeground failed: " + t);
        }
        if (worker == null || !worker.isAlive()) {
            running = true;
            worker = new Thread(this::loop, "fh-push-loop");
            worker.setDaemon(true);
            worker.start();
        }
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        running = false;
        if (worker != null) worker.interrupt();
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    private void loop() {
        while (running) {
            try {
                if (!isConfigured(this)) {
                    stopSelf();
                    return;
                }
                pollOnce();
            } catch (InterruptedException ie) {
                return;
            } catch (Throwable t) {
                Log.w(TAG, "poll error: " + t);
            }
            try {
                Thread.sleep(POLL_MS);
            } catch (InterruptedException e) {
                return;
            }
        }
    }

    private void pollOnce() throws Exception {
        SharedPreferences sp = getSharedPreferences(PREFS, MODE_PRIVATE);
        if (appInForeground) return;                       // WebView handles sound + toast
        if (sp.getBoolean("authBad", false)) return;       // user must open the app & sign in again

        String url = sp.getString("url", "");
        String uid = sp.getString("userId", "");
        long exp = sp.getLong("expiresAt", 0);
        if (exp > 0 && exp - 45 < System.currentTimeMillis() / 1000) {
            if (!refreshToken(sp)) return;
        }

        String cursor = sp.getString("cursor", "");
        if (cursor.isEmpty()) {
            // First poll after the app went to background: start from the latest existing notification
            JSONArray latest = get(sp, url + "/rest/v1/notifications?select=created_at&user_id=eq." + uid
                    + "&order=created_at.desc&limit=1");
            if (latest == null) return;
            String c = latest.length() > 0 ? latest.getJSONObject(0).getString("created_at") : "1970-01-01T00:00:00+00:00";
            sp.edit().putString("cursor", c).apply();
            return;
        }

        JSONArray rows = get(sp, url + "/rest/v1/notifications?select=id,type,title,body,created_at&user_id=eq." + uid
                + "&is_read=eq.false&created_at=gt." + URLEncoder.encode(cursor, "UTF-8")
                + "&order=created_at.asc&limit=30");
        if (rows == null || rows.length() == 0) return;

        String newCursor = cursor;
        for (int i = 0; i < rows.length(); i++) {
            JSONObject n = rows.getJSONObject(i);
            if (appInForeground) break;
            FHNotifier.show(this, n.optString("id"), n.optString("type"), n.optString("title"), n.optString("body"));
            newCursor = n.optString("created_at", newCursor);
        }
        sp.edit().putString("cursor", newCursor).apply();
    }

    /** GET JSON array from Supabase REST. Returns null on failure (and handles 401 by refreshing). */
    private JSONArray get(SharedPreferences sp, String url) throws Exception {
        HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
        c.setConnectTimeout(10000);
        c.setReadTimeout(15000);
        c.setRequestProperty("apikey", sp.getString("anonKey", ""));
        c.setRequestProperty("Authorization", "Bearer " + sp.getString("accessToken", ""));
        c.setRequestProperty("Accept", "application/json");
        int code = c.getResponseCode();
        if (code == 401) {
            c.disconnect();
            refreshToken(sp);
            return null;
        }
        if (code < 200 || code >= 300) {
            c.disconnect();
            return null;
        }
        String body = read(c.getInputStream());
        c.disconnect();
        return new JSONArray(body);
    }

    private boolean refreshToken(SharedPreferences sp) {
        try {
            String url = sp.getString("url", "") + "/auth/v1/token?grant_type=refresh_token";
            HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
            c.setRequestMethod("POST");
            c.setDoOutput(true);
            c.setConnectTimeout(10000);
            c.setReadTimeout(15000);
            c.setRequestProperty("apikey", sp.getString("anonKey", ""));
            c.setRequestProperty("Content-Type", "application/json");
            JSONObject req = new JSONObject();
            req.put("refresh_token", sp.getString("refreshToken", ""));
            try (OutputStream os = c.getOutputStream()) {
                os.write(req.toString().getBytes(StandardCharsets.UTF_8));
            }
            int code = c.getResponseCode();
            if (code >= 200 && code < 300) {
                JSONObject r = new JSONObject(read(c.getInputStream()));
                long exp = r.optLong("expires_at", System.currentTimeMillis() / 1000 + r.optLong("expires_in", 3600));
                sp.edit()
                        .putString("accessToken", r.getString("access_token"))
                        .putString("refreshToken", r.getString("refresh_token"))
                        .putLong("expiresAt", exp)
                        .apply();
                c.disconnect();
                return true;
            }
            if (code == 400 || code == 401 || code == 403) {
                sp.edit().putBoolean("authBad", true).apply();
            }
            c.disconnect();
        } catch (Throwable t) {
            Log.w(TAG, "refresh failed: " + t);
        }
        return false;
    }

    private static String read(InputStream in) throws Exception {
        BufferedReader br = new BufferedReader(new InputStreamReader(in, StandardCharsets.UTF_8));
        StringBuilder sb = new StringBuilder();
        String line;
        while ((line = br.readLine()) != null) sb.append(line);
        br.close();
        return sb.toString();
    }
}
